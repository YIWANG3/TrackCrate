import AppKit
import Darwin

@main enum BrowserTests {
    /// Read and write actual Native Messaging frames, including the interim acknowledgement.
    static func click(_ request: Object, service: BrowserService, endpoint: String?,
                      origin: String = BrowserRegistration.origin) async throws -> [String] {
        let data = try JSONSerialization.data(withJSONObject: request)
        return try await Task.detached {
            let input = Pipe(), output = Pipe()
            var count = UInt32(data.count)
            try input.fileHandleForWriting.write(contentsOf: withUnsafeBytes(of: &count) { Data($0) } + data)
            try input.fileHandleForWriting.close()
            BrowserHost.run(origin: origin, input: input.fileHandleForReading, output: output.fileHandleForWriting) { frame, _ in
                if let endpoint { return try LocalRelay().request(frame, path: endpoint) }
                // Sandboxed runners can test the same peer checks and wire format without bind(2).
                var pair = [Int32](repeating: -1, count: 2)
                precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
                let server = pair[0], client = pair[1]
                DispatchQueue.global().async {
                    LocalListener.receive(server, handler: { body, _ in service.receive(body) }, finished: {})
                }
                try LocalChannel.check(client, timeout: 5)
                return try LocalRelay().exchange(frame, on: client)
            }
            try output.fileHandleForWriting.close()
            var states = [String]()
            let reader = output.fileHandleForReading
            while let size = try reader.read(upToCount: 4), !size.isEmpty {
                let n = size.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
                let reply = try JSONSerialization.jsonObject(with: reader.read(upToCount: Int(n))!) as! Object
                precondition(Set(reply.keys).isSubset(of: ["state", "message"]))
                states.append(reply["state"] as! String)
            }
            return states
        }.value
    }

    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let dir = URL(fileURLWithPath: "/private/tmp/TrackCrate-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let registration = BrowserRegistration(support: dir, resources: Bundle.main.executableURL!
            .deletingLastPathComponent().appendingPathComponent("TrackCrate-Chrome"))
        let library = TrackCollection(at: dir.appendingPathComponent("test.tccatalog"), folder: dir.appendingPathComponent("Audio"))
        let model = Downloader(settings: AppSettings(), collection: library, player: Player(silent: true), douyinFile: { _ in
            URL(string: "https://test.invalid/media")!
        })
        let path = dir.appendingPathComponent("test.sock").path
        let service = BrowserService(model, registration: registration, endpoint: path)
        service.restore()
        precondition(!service.enabled && !registration.installed)
        let inMemory = ProcessInfo.processInfo.environment["TRACKCRATE_TEST_SOCKETPAIR"] == "1"
        if inMemory {
            try registration.install()
            print("Testing with socketpair instead of a named listener")
        } else {
            service.setEnabled(true)
            precondition(service.enabled, service.issue)
            service.shutdown()
            service.restore()
            precondition(service.enabled)
        }
        defer { service.shutdown() }
        precondition(registration.installed && !model.mcp.enabled)
        let config = try JSONSerialization.jsonObject(with: Data(contentsOf: registration.manifest)) as! Object
        precondition(config["allowed_origins"] as? [String] == [BrowserRegistration.origin])
        precondition(config["path"] as? String == Bundle.main.executableURL?.path)
        precondition(fm.fileExists(atPath: registration.folder.appendingPathComponent("background.js").path))
        for locale in ["zh_CN", "en"] {
            precondition(fm.fileExists(atPath: registration.folder.appendingPathComponent("_locales/\(locale)/messages.json").path))
        }
        let endpoint = inMemory ? nil : path
        let targets = [Video(.youtube, "vid0001___0")!, Video(.bilibili, "BV1gb4y127eg")!,
                       Video(.tiktok, "7369787872284511493")!, Video(.douyin, "7540627736889691431")!]
        func frame(_ video: Video) -> Object { ["site": video.site.rawValue, "id": video.id] }
        let spoof = try await click(frame(targets[0]), service: service, endpoint: endpoint, origin: "chrome-extension://other/")
        precondition(spoof.isEmpty)
        for invalid: Object in [["site": "youtube", "id": "vid0001___0", "path": "/tmp"],
                               ["site": "douyin", "id": "7540627736889691431\n"], ["url": "file:///foo"],
                               ["name": "search_library", "arguments": Object()], ["watch": UUID().uuidString],
                               ["site": "tiktok", "id": String(repeating: "0", count: 1024)]] {
            let result = try await click(invalid, service: service, endpoint: endpoint)
            precondition(result == ["invalid"])
        }
        precondition(model.downloads.isEmpty)
        print("PASS: extension export, host registration, restricted origin, message size, fields and video IDs")

        let real = Tools()
        model.tools.dirs = []
        let missing = try await click(frame(targets[0]), service: service, endpoint: endpoint)
        precondition(missing == ["error"] && model.downloads.isEmpty, "\(missing)")
        if real.missing.isEmpty {
            let fixture = dir.appendingPathComponent("fixture.mp4")
            let engine = Engine(tools: real, backend: "", root: dir, report: { _ in })
            _ = try engine.run("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "color=s=64x36:d=1",
                                          "-f", "lavfi", "-i", "anullsrc=d=1", "-shortest", fixture.path])
            func tool(_ name: String, _ script: String) throws {
                let url = dir.appendingPathComponent(name)
                try Data(("#!/bin/sh\nset -e\n" + script).utf8).write(to: url)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
            try tool("yt-dlp", """
            for last; do :; done
            case "$last" in
            *youtube.com*) id=vid0001___0;;
            *tiktok.com*) id=7369787872284511493;;
            *) exit 1;;
            esac
            cp '\(fixture.path)' source.mp4
            echo "{\\"id\\":\\"$id\\",\\"title\\":\\"Offline $id\\"}"
            """)
            try tool("bili", "exit 1")
            try tool("python", """
            if [ "$5" = BV1iR4y127wd ]; then echo '{"ok":false,"error":{"code":"multipart"}}'; exit 1; fi
            [ "$4" = audio ] && [ "$5" = BV1gb4y127eg ] || exit 1
            cp '\(fixture.path)' source.m4a
            echo '{"ok":true,"data":{"bvid":"BV1gb4y127eg","id":"BV1gb4y127eg","title":"Offline Bili"}}'
            """)
            try tool("curl", """
            for last; do :; done
            case "$last" in
            *get_iframe_by_video*) echo '{"data":{"video_title":"Offline Douyin"},"err_no":0}';;
            https://test.invalid/media) cp '\(fixture.path)' source.mp4;;
            *) exit 1;;
            esac
            """)
            model.tools.dirs = [dir.path] + real.dirs
            model.note = "Keep this draft"
            for video in targets {
                let result = try await click(frame(video), service: service, endpoint: endpoint)
                precondition(result == ["running", "completed"], "\(video) \(result) \(model.failures)")
                let file = library.download(of: video.link)!
                let streams = try engine.run("ffprobe", ["-v", "error", "-show_entries", "stream=codec_type", "-of", "csv=p=0", file.path])
                precondition(streams.trimmingCharacters(in: .whitespacesAndNewlines) == "audio")
                precondition(fm.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent("track.json").path))
                let again = try await click(frame(video), service: service, endpoint: endpoint)
                precondition(again == ["existing"])
            }
            precondition(model.note == "Keep this draft" && model.downloads.count == 4 && library.items.count == 4)
            precondition(model.downloads.allSatisfy { $0.source == .browser && $0.tracks.count == 1 })
            let empty = dir.appendingPathComponent("Empty [vid0003___0].mp4")
            _ = try engine.run("ffmpeg", ["-v", "error", "-i", fixture.path, "-an", "-c:v", "copy", empty.path])
            for (video, reason) in [(Video(.youtube, "vid0003___0")!, "noAudio"), (Video(.bilibili, "BV1iR4y127wd")!, "multipart")] {
                let result = try await click(frame(video), service: service, endpoint: endpoint)
                precondition(result == ["running", reason] && library.items.count == 4, "\(result) \(model.failures)")
            }
            print("PASS: missing audio and multipart Bilibili videos never create a catalog item")
            model.testing = true
            let next = frame(Video(.youtube, "vid0002___0")!)
            let a = service.receive(next), b = service.receive(next)
            precondition(a["state"] as? String == "queued" && a["watch"] as? String == b["watch"] as? String)
            precondition(model.pendingDownloads.count == 1)
            try model.cancelDownload(model.pendingDownloads[0].id)
            model.testing = false
            print("PASS: all four browser routes, FFmpeg audio-only files, metadata, catalog, queue deduplication and cancellation")
        } else { print("Skipped media checks: install FFmpeg and ffprobe") }
        service.setEnabled(false)
        precondition(!registration.installed && !service.enabled)
        try Data("{}".utf8).write(to: registration.manifest)
        do { try registration.install(); preconditionFailure("overwrote foreign host") } catch {}
        try registration.uninstall()
        precondition(fm.fileExists(atPath: registration.manifest.path))
        print("PASS: native host removal and conflict protection")
    }
}
