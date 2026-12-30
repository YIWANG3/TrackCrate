import Foundation

extension Engine {
    // bilibili-cli (jackwener) installs the "bili" executable. Keep its HOME
    // private, even if the user also uses the CLI with a personal account.
    private func biliCommand(_ args: [String], input: String = "", timeout: Double, in directory: URL? = nil) throws -> Any {
        guard let path = tools.find("bili") else { throw SiteFailure(reason: .setup) }
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        var env = ["HOME": work.path, "TMPDIR": work.path, "PATH": tools.dirs.joined(separator: ":"),
                   "LANG": "en_US.UTF-8", "PYTHONNOUSERSITE": "1", "PYTHONDONTWRITEBYTECODE": "1", "NO_COLOR": "1"]
        for key in ["HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "https_proxy", "http_proxy", "no_proxy"] {
            env[key] = ProcessInfo.processInfo.environment[key]
        }
        // Use the interpreter beside the real CLI, including pipx/uv symlinks.
        // -I prevents imports from the user's music folder and user packages.
        let bin = URL(fileURLWithPath: path).resolvingSymlinksInPath().deletingLastPathComponent()
        guard let interpreter = ["python", "python3"].map({ bin.appendingPathComponent($0) }).first(where: { fm.isExecutableFile(atPath: $0.path) }),
              let script = Bundle.main.url(forResource: "bili_media", withExtension: "py") else {
            throw SiteFailure(reason: .setup)
        }
        let text = try run("bili", ["-I", "-B", script.path] + args, input: input, timeout: timeout,
                           executable: interpreter.path, environment: env, partial: true, in: directory ?? work,
                           trackDownload: args.first == "audio")
        guard let reply = try? parse(text), let ok = reply["ok"] as? Bool else { throw SiteFailure(reason: .invalid) }
        guard ok, let data = reply["data"], !(data is NSNull) else {
            let error = reply["error"] as? Object ?? [:]
            if error["code"] as? String == "need_setup" { throw SiteFailure(reason: .setup) }
            if error["code"] as? String == "multipart" { throw AudioSourceIssue.multipart }
            let message = [error["code"], error["message"]].compactMap { $0 as? String }.joined(separator: " ")
            var failure = SiteFailure.parse(message) ?? SiteFailure(reason: .invalid)
            if let delay = (error["retry_after_seconds"] as? NSNumber)?.doubleValue { failure.retryAfter = delay }
            throw failure
        }
        return data
    }

    func searchBilibili(_ query: String) throws -> [Song] {
        let response = try biliCommand(["search", query], timeout: 18)
        guard let rows = response as? [Object] else { throw SiteFailure(reason: .invalid) }
        var seen = Set<String>()
        return rows.compactMap { row in
            guard let id = row["bvid"] as? String, Video(.bilibili, id) != nil, let title = row["title"] as? String,
                  !title.isEmpty, seen.insert(id).inserted else { return nil }
            let picture = (row["pic"] as? String).map { ($0.hasPrefix("//") ? "https:" : "") + $0 + "@336w_190h_1c.jpg" }
            return Song(id: id, title: Self.plain(title), channel: Self.plain(row["author"] as? String ?? ""),
                        duration: (row["duration_seconds"] as? NSNumber)?.doubleValue ?? Self.seconds(row["duration"] as? String ?? ""),
                        site: .bilibili, picture: picture.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil })
        }
    }

    enum BiliAction: String { case info, audio, streams, frames, comments, subtitles }

    func bili(_ action: BiliAction, _ id: String, page: Int = 1, part: Int? = nil, in folder: URL? = nil) throws -> Object {
        try cancellation.check()
        guard let video = Video(.bilibili, id, part: part) else { throw Failure(L("BV 号或分 P 无效")) }
        let cached = session.biliInfo(id)
        if action == .info, let cached { return cached }
        let reuse = action == .audio || action == .streams || action == .frames
        let input = try (reuse ? cached : nil).map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) } ?? ""
        return try session.perform(.bilibili) {
            let args = [action.rawValue, id, String(page)] + (part.map { [String($0)] } ?? [])
            let output = try biliCommand(args, input: input,
                                         timeout: action == .audio || action == .frames ? 600 : 18, in: folder)
            guard let info = output as? Object, info["bvid"] as? String == id else { throw SiteFailure(reason: .invalid) }
            if part != nil, info["id"] as? String != video.key { throw SiteFailure(reason: .invalid) }
            if let details = action == .info ? info : info["info"] as? Object, details["bvid"] as? String == id {
                session.rememberBili(id, details)
            }
            return info
        }
    }
}
