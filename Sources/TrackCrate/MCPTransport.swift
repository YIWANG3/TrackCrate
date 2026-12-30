import Foundation
import Darwin

/// Separate sockets share the same peer checks, never the same handlers.
/// Both peers must be the same uid AND TrackCrate executable.
enum LocalChannel {
    static let mcp = directory.appendingPathComponent("mcp.sock").path
    static let browser = directory.appendingPathComponent("browser.sock").path
    private static let directory: URL = {
        var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &bytes, bytes.count)
        let root = n > 0 && n <= bytes.count ? String(cString: bytes) : fm.temporaryDirectory.path
        return URL(fileURLWithPath: root).appendingPathComponent("local.yiwang.trackcrate")
    }()
    static let unavailable = Failure(L("无法连接 TrackCrate。请在当前版本的设置中开启 MCP 服务。"))
    static let maxRequest = 256 * 1024
    static let maxReply = 4 * 1024 * 1024

    static func socket() throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw unavailable }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    static func address(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) throws {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let count = path.utf8.count + 1
        guard count <= MemoryLayout.size(ofValue: addr.sun_path) else { throw unavailable }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: Array(path.utf8) + [0]) }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let length = socklen_t(addr.sun_len)
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, length) }
        }
        guard result == 0 else { throw unavailable }
    }

    private static func executable(_ pid: pid_t) -> String? {
        var bytes = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return nil }
        return String(cString: bytes)
    }

    static func check(_ fd: Int32, timeout: Int) throws {
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var uid = uid_t(), gid = gid_t(), pid = pid_t()
        var length = socklen_t(MemoryLayout<pid_t>.size)
        var one: Int32 = 1
        var deadline = timeval(tv_sec: timeout, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid(),
              getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0,
              let peer = executable(pid), peer == executable(getpid()),
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &deadline, size) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &deadline, size) == 0 else { throw unavailable }
    }

    static func write(_ object: Object, to fd: Int32) throws {
        var data = try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        data.append(10)
        try data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: sent), bytes.count - sent)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw unavailable }
                sent += n
            }
        }
    }

    static func read(_ fd: Int32, limit: Int) throws -> Object {
        var data = Data(), block = [UInt8](repeating: 0, count: 16384)
        while data.count <= limit {
            let count = Darwin.read(fd, &block, block.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0, data.count + count <= limit else { throw unavailable }
            data.append(contentsOf: block.prefix(count))
            if data.last == 10 {
                guard let frame = try JSONSerialization.jsonObject(with: data) as? Object else { throw unavailable }
                return frame
            }
        }
        throw unavailable
    }
}

/// Each connection carries one operation. The app owns accepted downloads
/// even after their clients have exited. Disconnect cancels pending RPCs.
final class LocalListener {
    typealias Handler = @MainActor (Object, JobCancellation) async throws -> Object
    private let source: DispatchSourceRead
    private let path: String
    private let lock: Int32
    private var closed = false

    init(path: String, handler: @escaping Handler) throws {
        let directory = URL(fileURLWithPath:path).deletingLastPathComponent().path
        var info = stat()
        guard mkdir(directory, 0o700) == 0 || errno == EEXIST,
              lstat(directory,&info) == 0, info.st_uid == geteuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o077 == 0 else { throw LocalChannel.unavailable }
        let lock = open(path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw LocalChannel.unavailable }
        var ready = false
        defer { if !ready { Darwin.close(lock) } }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw LocalChannel.unavailable }
        let fd = try LocalChannel.socket()
        defer { if !ready { Darwin.close(fd) } }
        if lstat(path,&info) == 0 {
            guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid(), unlink(path) == 0 else { throw LocalChannel.unavailable }
        }
        try LocalChannel.address(path) { Darwin.bind(fd, $0, $1) }
        guard chmod(path,0o600) == 0, listen(fd, 16) == 0, fcntl(fd,F_SETFL,O_NONBLOCK) != -1 else { throw LocalChannel.unavailable }
        self.path = path
        self.lock = lock
        let queue = DispatchQueue(label:"TrackCrate.local.listener")
        let source = DispatchSource.makeReadSource(fileDescriptor:fd, queue:queue)
        self.source = source
        let slots = DispatchSemaphore(value: 12)
        source.setEventHandler {
            let connection = accept(fd, nil, nil)
            guard connection >= 0 else { return }
            guard slots.wait(timeout: .now()) == .success else { Darwin.close(connection); return }
            DispatchQueue.global(qos:.userInitiated).async {
                Self.receive(connection, handler: handler) { slots.signal() }
            }
        }
        source.setCancelHandler { Darwin.close(fd) }
        ready = true
        source.resume()
    }

    func close() {
        guard !closed else { return }
        closed = true
        source.cancel()
        unlink(path)
        Darwin.close(lock)
    }

    deinit { close() }

    static func receive(_ fd: Int32, handler: @escaping Handler, finished: @escaping () -> Void) {
        do {
            _ = fcntl(fd, F_SETFL, 0)
            try LocalChannel.check(fd, timeout: 4)
            let frame = try LocalChannel.read(fd, limit: LocalChannel.maxRequest)
            let token = JobCancellation()
            let watch = DispatchSource.makeReadSource(fileDescriptor:fd, queue: .global())
            watch.setEventHandler { token.cancel(); watch.cancel() }
            let exchange = DispatchGroup()
            exchange.enter()
            watch.setCancelHandler { exchange.notify(queue:.global()) { Darwin.close(fd); finished() } }
            watch.resume()
            Task {
                defer { exchange.leave(); watch.cancel() }
                let response: Object
                do {
                    let value = try await handler(frame,token)
                    response = ["value":value]
                } catch {
                    response = ["failure": (error as? Failure)?.message ?? L("操作未完成，请在 TrackCrate 中检查。")]
                }
                if (try? token.check()) != nil { try? LocalChannel.write(response,to:fd) }
            }
        } catch {
            Darwin.close(fd)
            finished()
        }
    }
}

/// The front-end can cancel a pending call without touching any other client's connection.
final class LocalRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var descriptor: Int32 = -1

    func cancel() {
        lock.withLock {
            cancelled = true
            if descriptor >= 0 { Darwin.shutdown(descriptor, SHUT_RDWR) }
        }
    }

    private func connect(_ path: String) throws -> Int32 {
        let fd = try LocalChannel.socket()
        do {
            try LocalChannel.address(path) { Darwin.connect(fd,$0,$1) }
            try LocalChannel.check(fd, timeout: 120)
            return fd
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    private static let launchLock = NSLock()
    private static var lastLaunch = Date.distantPast
    private static func launch(browser: Bool) throws {
        try launchLock.withLock {
            guard Bundle.main.bundleURL.pathExtension == "app",
                  browser ? BrowserRegistration().installed : UserDefaults.standard.bool(forKey:"mcpEnabled") else {
                throw LocalChannel.unavailable
            }
            if Date().timeIntervalSince(lastLaunch) < 8 { return }
            let open = Process()
            open.executableURL = URL(fileURLWithPath:"/usr/bin/open")
            open.arguments = ["-g", Bundle.main.bundleURL.path] + (browser ? ["--args", "--browser-background"] : [])
            open.standardInput = FileHandle.nullDevice
            open.standardOutput = FileHandle.nullDevice
            open.standardError = FileHandle.nullDevice
            try open.run()
            lastLaunch = Date()
        }
    }

    func invoke(_ tool: MCPTool, _ args: Object, path: String = LocalChannel.mcp) throws -> Object {
        try request(["name":tool.rawValue,"arguments":args], path:path, launch:path == LocalChannel.mcp)
    }

    func request(_ frame: Object, path: String, launch: Bool = false) throws -> Object {
        var socket = try? connect(path)
        if socket == nil && launch {
            try Self.launch(browser:path == LocalChannel.browser)
            for _ in 0..<80 {
                if lock.withLock({ cancelled }) { throw CancellationError() }
                Thread.sleep(forTimeInterval:0.1)
                socket = try? connect(path)
                if socket != nil { break }
            }
        }
        guard let fd = socket else { throw LocalChannel.unavailable }
        return try exchange(frame, on: fd)
    }

    func exchange(_ frame: Object, on fd: Int32) throws -> Object {
        defer { lock.withLock { descriptor = -1 }; Darwin.close(fd) }
        try lock.withLock {
            if cancelled { throw CancellationError() }
            descriptor = fd
        }
        try LocalChannel.write(frame, to:fd)
        let response = try LocalChannel.read(fd, limit:LocalChannel.maxReply)
        if let value = response["value"] as? Object { return value }
        throw Failure(response["failure"] as? String ?? L("请求没有完成。"))
    }
}
/// Stdio uses newline-delimited JSON. stdout is reserved for protocol frames.
/// Slow searches must never block a status query or cancellation notification.
final class MCPStdio: @unchecked Sendable {
    private let lock = NSLock()
    private let writing = NSLock()
    private var calls = [String:LocalRelay]()
    private let running = DispatchGroup()
    private let endpoint: String

    init(endpoint: String = LocalChannel.mcp) { self.endpoint = endpoint }

    private func output(_ value: Object?) {
        guard let value else { return }
        writing.withLock { try? LocalChannel.write(value,to:STDOUT_FILENO) }
    }

    private func handle(_ frame: Object) {
        if frame["jsonrpc"] as? String == "2.0", frame["method"] as? String == "notifications/cancelled", frame["id"] == nil,
           let params = frame["params"] as? Object, let key = MCPProtocol.requestKey(params["requestId"]) {
            lock.withLock { calls.removeValue(forKey:key) }?.cancel()
            return
        }
        guard frame["method"] as? String == "tools/call", let key = MCPProtocol.requestKey(frame["id"]) else {
            output(MCPProtocol.answer(frame) { _,_ in throw LocalChannel.unavailable })
            return
        }
        let relay = LocalRelay()
        guard lock.withLock({
            guard calls.count < 12, calls[key] == nil else { return false }
            calls[key] = relay
            return true
        }) else { output(MCPProtocol.error(frame["id"],-32600,"Duplicate ID or too many pending requests")); return }
        DispatchQueue.global(qos:.userInitiated).async(group:running) {
            let response = MCPProtocol.answer(frame) { try relay.invoke($0,$1,path:self.endpoint) }
            if self.lock.withLock({
                guard self.calls[key] === relay else { return false }
                self.calls[key] = nil
                return true
            }) { self.output(response) }
        }
    }

    func run() {
        signal(SIGPIPE,SIG_IGN)
        var data = Data(), overflow = false, block = [UInt8](repeating:0,count:16384)
        while true {
            let n = Darwin.read(STDIN_FILENO,&block,block.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { break }
            for byte in block.prefix(n) {
                if byte != 10 {
                    if data.count < LocalChannel.maxRequest { data.append(byte) } else { overflow = true }
                    continue
                }
                if overflow { output(MCPProtocol.error(nil,-32600,"Request too large")) }
                else if !data.isEmpty {
                    do {
                        if let frame = try JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed) as? Object { handle(frame) }
                        else { output(MCPProtocol.error(nil,-32600,"Invalid request")) }
                    } catch { output(MCPProtocol.error(nil,-32700,"Parse error")) }
                }
                overflow = false
                data.removeAll(keepingCapacity:true)
            }
        }
        if running.wait(timeout: .now() + 1) == .timedOut {
            let pending = lock.withLock { Array(calls.values) }
            for call in pending { call.cancel() }
        }
    }
}
