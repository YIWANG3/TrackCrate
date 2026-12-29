import Foundation
import Darwin

/// One native messaging port per click. Chrome frames use a native-endian
/// UInt32 byte length. The app owns the download even if the tab goes away.
enum BrowserHost {
    static func video(_ frame: Object) -> Video? {
        guard frame.count == 2, let name = frame["site"] as? String, let site = Site(rawValue: name),
              let id = frame["id"] as? String, id.utf8.count <= 21,
              id.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { return nil }
        return Video(site, id)
    }

    private static func read(_ count: Int, from input: FileHandle) throws -> Data {
        var data = Data()
        while data.count < count {
            guard let chunk = try input.read(upToCount: count - data.count), !chunk.isEmpty else {
                throw Failure("Incomplete frame")
            }
            data += chunk
        }
        return data
    }

    private static func send(_ value: Object, to output: FileHandle) throws {
        let payload = try JSONSerialization.data(withJSONObject: value)
        var size = UInt32(payload.count)
        var message = withUnsafeBytes(of: &size) { Data($0) }
        message += payload
        try output.write(contentsOf: message)
    }

    static func run(origin: String) {
        signal(SIGPIPE, SIG_IGN)
        let relay = LocalRelay()
        run(origin: origin, input: .standardInput, output: .standardOutput) { frame, launch in
            try relay.request(frame, path: LocalChannel.browser, launch: launch)
        }
    }

    static func run(origin: String, input: FileHandle, output: FileHandle, exchange: (Object, Bool) throws -> Object) {
        guard origin == BrowserRegistration.origin else { return }
        guard let length = try? read(4, from: input).withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self) }),
              (1...1024).contains(length),
              let frame = try? JSONSerialization.jsonObject(with: read(Int(length), from: input)) as? Object,
              video(frame) != nil else {
            try? send(["state": "invalid"], to: output)
            return
        }
        var last: String?
        do {
            var result = try exchange(frame, true)
            while let state = result["state"] as? String {
                let job = result.removeValue(forKey: "watch") as? String
                if last != state { try send(result, to: output); last = state }
                guard let job else { return }
                Thread.sleep(forTimeInterval: 0.75)
                result = try exchange(["watch": job], false)
            }
        } catch {
            try? send(["state": last == nil ? "offline" : "unknown"], to: output)
        }
    }
}
