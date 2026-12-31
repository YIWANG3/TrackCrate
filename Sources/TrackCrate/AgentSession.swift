import Foundation
import Darwin

/// A single ACP v1 turn with text and maybe a picture. No terminal, client filesystem, authentication
/// flow, external MCP server, or shared conversation is exposed to the agent.
final class AgentSession {
    private let provider: Subscription
    private let cancellation: JobCancellation
    private let deadline: DispatchTime
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private var pending = Data()
    private var lengthPrefixed = false
    private var bytesRead = 0
    private var serial = 0
    private var sessionID = ""
    private var reply = ""
    private var prompting = false
    private var pinnedModel: String?
    private var stopped: Failure { Failure(L("Agent 会话已中断或协议不兼容。请检查客户端版本，或使用手动交接。")) }

    init(_ provider: Subscription, cancellation: JobCancellation, timeout: Double) {
        self.provider = provider
        self.cancellation = cancellation
        deadline = .now() + timeout
    }

    /// The Copilot SDK exposes the *active* login type via length-prefixed
    /// JSON-RPC. ACP's advertised authentication choices alone cannot prove it.
    func copilotLogin(_ path: String, _ environment: [String:String], _ directory: URL) throws -> String {
        lengthPrefixed = true
        return try withProcess(path, ["--headless", "--no-auto-update", "--stdio"], environment, directory) {
            _ = try call("connect", [:])
            let login = try call("auth.getStatus", [:])
            guard login["isAuthenticated"] as? Bool == true, let type = login["authType"] as? String,
                  ["user", "account"].contains(type) else { throw provider.unavailable }
            return L("GitHub Copilot 登录")
        }
    }

    private func withProcess(_ path: String, _ args: [String], _ environment: [String:String],
                             _ directory: URL, exchange: () throws -> String) throws -> String {
        try cancellation.check()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        let fd = input.fileHandleForWriting.fileDescriptor
        guard fcntl(fd, F_SETNOSIGPIPE, 1) != -1, fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { throw stopped }
        do { try process.run() } catch { throw stopped }
        defer {
            try? input.fileHandleForWriting.close()
            if done.wait(timeout: .now() + .milliseconds(180)) == .timedOut, process.isRunning {
                process.terminate()
                if done.wait(timeout: .now() + .milliseconds(500)) == .timedOut, process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                    process.waitUntilExit()
                }
            }
            try? output.fileHandleForReading.close()
        }

        return try exchange()
    }

    func run(_ path: String, _ args: [String], _ environment: [String:String], _ directory: URL,
             account: String, prompt: String?, picture: Data? = nil) throws -> String {
        try withProcess(path, args, environment, directory) {
            try converse(directory, account: account, prompt: prompt, picture: picture)
        }
    }

    private func converse(_ directory: URL, account: String, prompt: String?, picture: Data?) throws -> String {
        let hello = try call("initialize", [
            "protocolVersion": 1, "clientInfo": ["name":"TrackCrate", "version":"1"],
            "clientCapabilities": ["fs": ["readTextFile":false, "writeTextFile":false], "terminal":false] as Object
        ])
        guard hello["protocolVersion"] as? Int == 1, let capabilities = hello["agentCapabilities"] as? Object else { throw stopped }
        if picture != nil, (capabilities["promptCapabilities"] as? Object)?["image"] as? Bool != true {
            throw Failure(L("\(provider.name) 看不了图片。请换一个 Agent，或移除图片后输入线索。"))
        }
        let auth = capabilities["auth"] as? Object
        if auth?["status"] is Object {
            let state = try call("auth/status", [:])["state"] as? String
            guard state == "authenticated" || (provider == .dsh && state == "not_required") else { throw provider.unavailable }
        }
        let session = try call("session/new", ["cwd": directory.path, "mcpServers": []])
        guard let id = session["sessionId"] as? String, !id.isEmpty else { throw stopped }
        sessionID = id
        defer {
            if (capabilities["sessionCapabilities"] as? Object)?["close"] is Object {
                try? send(["jsonrpc":"2.0", "id":serial + 1, "method":"session/close", "params":["sessionId":id]])
            }
        }
        let identity = try selectAccount(in: session, account: account)
        guard let prompt else { return identity }
        if let path = process.environment?["HOME"] { try provider.checkConfiguration(in: URL(fileURLWithPath: path)) }
        prompting = true
        var content: [Object] = [["type":"text", "text":prompt]]
        if let picture { content.insert(["type":"image", "mimeType":"image/jpeg", "data":picture.base64EncodedString()], at: 0) }
        let finish = try call("session/prompt", ["sessionId": id, "prompt": content])
        guard finish["stopReason"] as? String == "end_turn", !reply.isEmpty else { throw stopped }
        return reply
    }

    /// DSH's shipped ACP profile defaults to a metered provider. Only a model
    /// explicitly offered on the account route is eligible, even for a dry run.
    private func selectAccount(in session: Object, account: String) throws -> String {
        switch provider {
        case .agy, .kiro, .copilot:
            guard !account.isEmpty else { throw provider.unavailable }
            return account
        case .gemini: return L("Google 登录")
        case .opencode, .dsh: break
        default: throw provider.unavailable
        }
        guard let model = modelOption(session), let current = model["currentValue"] as? String,
              let options = model["options"] as? [Object] else { throw provider.unavailable }
        let choices = options.flatMap { ($0["options"] as? [Object]) ?? [$0] }
            .compactMap { $0["value"] as? String }.filter { value in
                if provider == .opencode {
                    return ["openai", "github-copilot"].contains(account) && value.hasPrefix(account + "/")
                        && value.count > account.count + 1
                }
                guard let pair = try? JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String] else { return false }
                return pair.count == 2 && pair[0] == "deepseek-account" && !pair[1].isEmpty
            }
        guard let selected = choices.contains(current) ? current : choices.first else { throw provider.unavailable }
        if selected != current {
            let response = try call("session/set_config_option", ["sessionId":sessionID, "configId":"model", "value":selected])
            guard modelOption(response)?["currentValue"] as? String == selected else { throw provider.unavailable }
        }
        pinnedModel = selected
        if provider == .dsh { return L("DeepSeek 账号") }
        return account == "openai" ? "ChatGPT OAuth" : "Copilot OAuth"
    }

    private func modelOption(_ state: Object) -> Object? {
        let options = (state["configOptions"] as? [Object] ?? []).filter { $0["id"] as? String == "model" }
        return options.count == 1 ? options.first : nil
    }

    private func call(_ method: String, _ params: Object) throws -> Object {
        serial += 1
        try send(["jsonrpc":"2.0", "id":serial, "method":method, "params":params])
        while true {
            let frame = try receive()
            guard frame["jsonrpc"] as? String == "2.0" else { throw stopped }
            if let incoming = frame["method"] as? String {
                if let id = frame["id"] {
                    if incoming == "session/request_permission" {
                        try send(["jsonrpc":"2.0", "id":id, "result":["outcome":["outcome":"cancelled"]]])
                    } else {
                        try send(["jsonrpc":"2.0", "id":id, "error":["code":-32601, "message":"Unsupported"] as Object])
                    }
                    throw Failure(L("Agent 请求额外权限，已拒绝并停止本次任务。"))
                }
                if incoming == "session/update", let params = frame["params"] as? Object,
                   params["sessionId"] as? String == sessionID, let update = params["update"] as? Object {
                    try consume(update)
                }
                continue
            }
            guard frame["id"] as? Int == serial else { throw stopped }
            if let error = frame["error"] as? Object {
                if !prompting { throw provider.unavailable }
                throw Subscription.requestError(error["message"] as? String ?? "")
            }
            guard let result = frame["result"] as? Object else { throw stopped }
            return result
        }
    }

    private func consume(_ update: Object) throws {
        switch update["sessionUpdate"] as? String {
        case "tool_call", "tool_call_update":
            throw Failure(L("本次只允许返回文字，已停止工具请求。"))
        case "config_option_update":
            if let pinnedModel, modelOption(update)?["currentValue"] as? String != pinnedModel { throw provider.unavailable }
        case "agent_message_chunk":
            guard prompting, let content = update["content"] as? Object,
                  content["type"] as? String == "text", let text = content["text"] as? String else { return }
            reply += text
        default: break // Never collect reasoning, echoes, logs or usage notifications.
        }
    }

    private func checkDeadline() throws {
        try cancellation.check()
        if DispatchTime.now() >= deadline { throw Subscription.requestError("超时") }
    }

    private func ready(_ fd: Int32, _ events: Int32) throws {
        var descriptor = pollfd(fd: fd, events: Int16(events), revents: 0)
        while true {
            try checkDeadline()
            let count = Darwin.poll(&descriptor, 1, 75)
            if count < 0 && errno == EINTR { continue }
            if count == 0 { continue }
            guard count > 0 && descriptor.revents & descriptor.events != 0 else { throw stopped }
            return
        }
    }

    private func send(_ frame: Object) throws {
        var data = try JSONSerialization.data(withJSONObject: frame)
        if lengthPrefixed {
            data = Data("Content-Length: \(data.count)\r\n\r\n".utf8) + data
        } else { data.append(10) }
        let fd = input.fileHandleForWriting.fileDescriptor
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                try ready(fd, POLLOUT)
                let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if n < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard n > 0 else { throw stopped }
                offset += n
            }
        }
    }

    private func receive() throws -> Object {
        let fd = output.fileHandleForReading.fileDescriptor
        while true {
            try checkDeadline()
            if lengthPrefixed {
                if let header = pending.range(of: Data("\r\n\r\n".utf8)) {
                    let lines = String(decoding: pending[..<header.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                    guard let length = lines.first(where: { $0.lowercased().hasPrefix("content-length:") }),
                          let size = Int(length.dropFirst("Content-Length:".count).trimmingCharacters(in: .whitespaces)),
                          (1...1_048_576).contains(size) else { throw stopped }
                    let body = pending[header.upperBound...]
                    if body.count >= size {
                        guard let frame = try? JSONSerialization.jsonObject(with: body.prefix(size)) as? Object else { throw stopped }
                        pending.removeSubrange(..<(header.upperBound + size))
                        return frame
                    }
                } else if pending.count > 8192 { throw stopped }
            } else if let end = pending.firstIndex(of: 10) {
                let line = pending[..<end]
                pending.removeSubrange(...end)
                if line.isEmpty { continue }
                guard let frame = try? JSONSerialization.jsonObject(with: line) as? Object else { throw stopped }
                return frame
            }
            try ready(fd, POLLIN)
            var block = [UInt8](repeating: 0, count: 16384)
            let size = Darwin.read(fd, &block, block.count)
            if size < 0 && errno == EINTR { continue }
            bytesRead += size
            guard size > 0, bytesRead <= 8 * 1024 * 1024 else { throw stopped }
            pending.append(contentsOf: block.prefix(size))
        }
    }
}
