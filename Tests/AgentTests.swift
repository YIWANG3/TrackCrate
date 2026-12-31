import Foundation

private let oauth = #"[{"id":"openai","connections":[{"type":"credential","method":"oauth"}]}]"#
private let quota = #"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[{"name":"Pro","buckets":[{"window":"weekly","remaining_fraction":0.75}]}]}}}"#

/// Run the test binary as a fake agent. It has no network or account dependencies.
func agentFixture() throws {
    let args = CommandLine.arguments
    let folder = URL(fileURLWithPath: args[2]), mode = args[3]
    func mark(_ action: String) throws {
        try Data().write(to: folder.appendingPathComponent(mode + "-" + action))
    }
    if args.contains("--headless") {
        for method in ["connect", "auth.getStatus"] {
            var header = Data()
            let stdin = FileHandle.standardInput
            while !header.suffix(4).elementsEqual("\r\n\r\n".utf8) {
                let byte = stdin.readData(ofLength: 1)
                guard !byte.isEmpty else { return }
                header.append(byte)
            }
            let count = Int(String(decoding: header.dropFirst(16).dropLast(4), as: UTF8.self))!
            let frame = try JSONSerialization.jsonObject(with: stdin.readData(ofLength: count)) as! Object
            precondition(frame["method"] as? String == method)
            let info: Object = ["isAuthenticated":true, "authType":mode == "copilot" ? "user" : "api-key"]
            let response: Object = ["id":frame["id"]!, "jsonrpc":"2.0", "result":info]
            let data = try JSONSerialization.data(withJSONObject: response)
            try FileHandle.standardOutput.write(contentsOf: Data("Content-Length: \(data.count)\r\n\r\n".utf8) + data)
        }
        return
    }
    if args.suffix(4) == ["auth", "list", "--format", "json"] {
        print(mode == "apikey" ? oauth.replacingOccurrences(of: "oauth", with: "key") : oauth)
        return
    }
    func emit(_ message: Object) throws {
        var frame = message
        frame["jsonrpc"] = "2.0"
        let data = try JSONSerialization.data(withJSONObject: frame)
        try FileHandle.standardOutput.write(contentsOf: data + Data([10]))
    }
    func update(_ kind: String, _ text: String, id: String = "ours") throws {
        let content = ["type":"text", "text":text]
        let body: Object = ["sessionUpdate":kind, "content":content]
        try emit(["method":"session/update", "params":["sessionId":id, "update":body] as Object])
    }
    func models(_ value: String) -> Object {
        let choices = mode == "noaccount" ? [] : [["value":mode == "open" ? "openai/gpt" : #"["deepseek-account","flash"]"#]]
        let model: Object = ["id":"model", "type":"select", "currentValue":value, "options":[["options":choices]]]
        return ["sessionId":"ours", "configOptions":[model]]
    }
    while let row = readLine() {
        let frame = try JSONSerialization.jsonObject(with: Data(row.utf8)) as! Object
        if frame["id"] as? String == "permission" {
            let result = frame["result"] as? Object
            if (result?["outcome"] as? Object)?["outcome"] as? String == "cancelled" { try mark("denied") }
            return
        }
        let id = frame["id"] as! Int, params = frame["params"] as! Object
        var result: Object = [:]
        switch frame["method"] as? String {
        case "initialize":
            try mark("init")
            if mode == "timeout" { Thread.sleep(forTimeInterval: 8); return }
            if mode == "eof" { return }
            var capabilities: Object = [:]
            if mode == "loggedOut" || mode == "copilot" { capabilities["auth"] = ["status":Object()] }
            if mode == "agy" { capabilities["promptCapabilities"] = ["image":true] }
            result = ["protocolVersion":1, "agentCapabilities":capabilities]
        case "auth/status": result = ["state":mode == "loggedOut" ? "unauthenticated" : "authenticated"]
        case "session/new":
            precondition((params["mcpServers"] as? [Object])?.isEmpty == true)
            precondition(URL(fileURLWithPath: params["cwd"] as! String).resolvingSymlinksInPath().path == URL(fileURLWithPath: fm.currentDirectoryPath).resolvingSymlinksInPath().path)
            result = models("metered/other")
        case "session/set_config_option":
            let target = params["value"] as! String
            precondition(target == (mode == "open" ? "openai/gpt" : #"["deepseek-account","flash"]"#))
            result = models(mode == "changed" ? "metered/other" : target)
            try mark("set")
        case "session/prompt":
            precondition(params["sessionId"] as? String == "ours")
            try mark("prompt")
            let content = params["prompt"] as! [Object]
            precondition(content.last?["type"] as? String == "text")
            if content.count == 2, content[0]["type"] as? String == "image", content[0]["mimeType"] as? String == "image/jpeg",
               content[0]["data"] as? String == "AQID" { try mark("picture") }
            if mode == "permission" {
                try emit(["method":"session/request_permission", "params":[:], "id":"permission"])
                continue
            }
            if mode == "quota" {
                try emit(["id":id, "error":["message":"quota exceeded SECRET"]])
                continue
            }
            if mode == "tool" { try update("tool_call", "") }
            try update("agent_message_chunk", "junk", id: "other")
            try update("agent_thought_chunk", "ignore")
            try update("agent_message_chunk", "{\"answer\":")
            try update("agent_message_chunk", "42}")
            result = ["stopReason":mode == "partial" ? "max_tokens" : "end_turn"]
        default: return
        }
        try emit(["id":id, "result":result])
    }
}

func checkAgents() throws {
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
    try fm.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temp) }
    let file = { (name: String) in temp.appendingPathComponent(name) }
    let exists = { (name: String) in fm.fileExists(atPath: file(name).path) }
    let runner = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    func fixture(_ name: String, _ mode: String) throws {
        let body = "#!/bin/sh\nexec '\(runner.path)' --agent-fixture '\(temp.path)' '\(mode)' \"$@\"\n"
        try Data(body.utf8).write(to: file(name))
        try fm.setAttributes([.posixPermissions:0o755], ofItemAtPath: file(name).path)
    }
    var tools = Tools()
    tools.dirs = [temp.path]
    try fixture("opencode2", "open")
    try fixture("cbc", "blocked")
    try fm.createSymbolicLink(at: file("agy"), withDestinationURL: file("removed"))
    try fm.createSymbolicLink(at: file("dsh"), withDestinationURL: file("opencode2"))
    try fm.createDirectory(at: file("codex"), withIntermediateDirectories: true)
    try fm.createDirectory(at: file("Grok Bot.app/Contents"), withIntermediateDirectories: true)
    try Data().write(to: file("Grok Bot.app/Contents/Info.plist"))
    let agents = tools.detectAgents(appFolders: [temp.path])
    precondition(Set(agents.filter(\.automatic).map(\.id)) == ["opencode","dsh"])
    precondition(Set(agents.map(\.id)) == ["dsh","opencode","codebuddy","agy","grokbot"])
    precondition(agents.first { $0.id == "agy" }?.brokenLink == true && !exists("open-init"))
    precondition(Set(AgentClient.catalog.map(\.id)).count == AgentClient.catalog.count)
    precondition(Subscription.allCases.allSatisfy { AgentClient.named($0.rawValue)?.subscription == $0 })
    try fm.removeItem(at: file("dsh"))
    print("PASS: passive discovery, aliases, symlinks, app-only clients and invalid executables")

    for (client, key) in [(Subscription.dsh,"DEEPSEEK_API_KEY"), (.agy,"GEMINI_API_KEY"), (.copilot,"COPILOT_PROVIDER_API_KEY"), (.opencode,"OPENCODE_AUTH_CONTENT")] {
        FinderTests.refuses { _ = try client.environment([key:"test"], path: "/bin") }
    }
    let google = try Subscription.agy.verify(quota)
    precondition(!google.isEmpty)
    FinderTests.refuses { _ = try Subscription.agy.verify(quota.replacingOccurrences(of:"0.75", with:"0")) }
    for bad in ["[]", "{}", oauth.replacingOccurrences(of:"oauth", with:"key"),
                oauth.replacingOccurrences(of:"openai", with:"thirdparty"),
                oauth.replacingOccurrences(of:"\"method\"", with:"\"status\":{},\"method\""),
                "[" + String(oauth.dropFirst().dropLast()) + "," + String(oauth.dropFirst())] {
        FinderTests.refuses { _ = try Subscription.opencode.verify(bad) }
    }
    let kiro = try Subscription.kiro.verify(#"{"accountType":"BuilderId"}"#)
    precondition(!kiro.isEmpty)
    let nullKiro = try Subscription.kiro.verify(#"{"accountType":"BuilderId","apiKeySource":null,"error":null}"#)
    let nullOpenCode = try Subscription.opencode.verify(oauth.replacingOccurrences(of:"\"method\"",with:"\"status\":null,\"method\""))
    precondition(nullKiro == kiro && nullOpenCode == "openai")
    FinderTests.refuses { _ = try Subscription.kiro.verify(#"{"accountType":"BuilderId","apiKeySource":"env","error":null}"#) }
    FinderTests.refuses { _ = try Subscription.kiro.verify(#"{"accountType":null,"apiKeySource":null}"#) }
    FinderTests.refuses { _ = try Subscription.opencode.verify(oauth.replacingOccurrences(of:"\"oauth\"",with:"null")) }
    FinderTests.refuses { _ = try Subscription.kiro.verify(#"{"accountType":"ApiKey"}"#) }
    FinderTests.refuses { _ = try Subscription.gemini.environment(["GOOGLE_CLOUD_PROJECT":"test"], path: "/bin") }
    FinderTests.refuses { _ = try Subscription.kiro.environment(["KIRO_API_KEY":"test"], path: "/bin") }
    try fm.createDirectory(at: file(".copilot"), withIntermediateDirectories: true)
    try Data().write(to: file(".copilot/providers.json"))
    FinderTests.refuses { try Subscription.copilot.checkConfiguration(in: temp) }
    try fm.createDirectory(at: file(".gemini/antigravity-cli"), withIntermediateDirectories: true)
    try Data(#"{"security":{"auth":{"selectedType":"gemini-api-key"}}}"#.utf8).write(to: file(".gemini/settings.json"))
    FinderTests.refuses { try Subscription.gemini.checkConfiguration(in: temp) }
    try Data(#"{"gcp":{}}"#.utf8).write(to: file(".gemini/antigravity-cli/settings.json"))
    FinderTests.refuses { try Subscription.agy.checkConfiguration(in: temp) }
    let agySettings = file(".gemini/antigravity-cli/settings.json")
    try Data(#"{"gcp":null,"customModelsConfig":null,"modelProvider":null}"#.utf8).write(to:agySettings)
    try Subscription.agy.checkConfiguration(in:temp)
    try Data(#"{"gcp":null,"modelProvider":"api"}"#.utf8).write(to:agySettings)
    FinderTests.refuses { try Subscription.agy.checkConfiguration(in: temp) }
    let geminiSettings = file(".gemini/settings.json")
    try Data(#"{"security":{"auth":{"selectedType":"oauth-personal","enforcedType":null,"useExternal":null}}}"#.utf8).write(to:geminiSettings)
    if !fm.fileExists(atPath:"/Library/Application Support/GeminiCli/settings.json") {
        try Subscription.gemini.checkConfiguration(in:temp)
    }
    try Data(#"{"security":{"auth":{"selectedType":null,"enforcedType":null}}}"#.utf8).write(to:geminiSettings)
    FinderTests.refuses { try Subscription.gemini.checkConfiguration(in: temp) }
    print("PASS: optional null fields preserve valid account routes without admitting keys or missing identity")

    for key in ["OPENAI_API_KEY","OPENAI_BASE_URL","GITHUB_TOKEN","GH_TOKEN","COPILOT_GITHUB_TOKEN","DEEPSEEK_API_KEY","DEEPSEEK_BASE_URL",
                "OPENCODE_API_KEY","OPENCODE_CONFIG","OPENCODE_CONFIG_CONTENT","OPENCODE_AUTH_CONTENT","OPENCODE_CONFIG_DIR","OPENCODE_SERVER_URL",
                "XDG_CONFIG_HOME","XDG_DATA_HOME","DSH_HOME","DSH_API_KEY","DSH_CONFIG"] { unsetenv(key) }
    func engine(_ id: String) -> Engine {
        Engine(tools: tools, backend: id, root: temp, report: { _ in })
    }
    let cwd = file("cwd")
    try fm.createDirectory(at: cwd, withIntermediateDirectories: true)
    for mode in ["copilot","copilot-key"] {
        try fixture("copilot", mode)
        let session = AgentSession(.copilot, cancellation: JobCancellation(), timeout: 5)
        let login = try? session.copilotLogin(file("copilot").path, [:], cwd)
        precondition((login != nil) == (mode == "copilot"))
    }
    for provider in [Subscription.agy, .copilot, .gemini, .kiro] {
        let id = provider.rawValue
        try fixture(id, id)
        let session = AgentSession(provider, cancellation: JobCancellation(), timeout: 5)
        let answer = try session.run(file(id).path, provider.acpArguments!, [:], cwd, account:"validated", prompt:"test")
        precondition(answer == #"{"answer":42}"#)
    }
    func look(_ provider: Subscription) throws -> String {
        try AgentSession(provider, cancellation: JobCancellation(), timeout: 5)
            .run(file(provider.rawValue).path, provider.acpArguments!, [:], cwd, account:"validated", prompt:"test", picture:Data([1, 2, 3]))
    }
    precondition(!exists("agy-picture"))
    let looked = try look(.agy)
    precondition(looked == #"{"answer":42}"# && exists("agy-picture"))
    try fixture("kiro-cli", "blind")
    do { _ = try look(.kiro); preconditionFailure("It can't look at pictures") }
    catch { precondition(error.localizedDescription.contains("看不了图片"), error.localizedDescription) }
    precondition(exists("blind-init") && !exists("blind-prompt"))
    print("PASS: Copilot SDK framing, rejection of key login, Google, Kiro and Copilot text turns")

    var manual = engine("manual/codebuddy")
    var carried: Data?
    manual.config.handoff = { name, text, picture in
        precondition(name.contains("CodeBuddy") && text.contains("example"))
        carried = picture
        return #"{"ok":true}"#
    }
    _ = try manual.ask("example", [:], picture: Data([1, 2, 3]))
    precondition(carried == Data([1, 2, 3]))
    let handed = try manual.ask("example", [:])
    precondition(carried == nil)
    precondition(handed["ok"] as? Bool == true && !exists("blocked-init"))
    FinderTests.refuses { _ = try manual.ask("x", [:], web: true) }
    FinderTests.refuses { _ = try engine("codebuddy").ask("x", [:]) }
    precondition(!exists("blocked-init"))
    var deep = engine("dsh")
    try fixture("dsh","success")
    FinderTests.refuses { _ = try engine("dsh").ask("", [:], web: true) }
    precondition(!exists("success-init"))
    let checked = try deep.subscriptionStatus()
    precondition(checked.contains("DeepSeek") && exists("success-set") && !exists("success-prompt"))
    let answer = try deep.ask("", [:])
    precondition(answer["answer"] as? Int == 42 && exists("success-prompt"))
    let opened = try engine("opencode").ask("", [:])
    precondition(opened["answer"] as? Int == 42 && exists("open-set"))
    try fixture("opencode2", "apikey")
    FinderTests.refuses { _ = try engine("opencode").ask("", [:]) }
    precondition(!exists("apikey-init"))
    for mode in ["noaccount","changed","loggedOut","permission","tool","partial","eof","quota"] {
        try fixture("dsh",mode)
        do { _ = try deep.ask("", [:]); preconditionFailure(mode) }
        catch {
            precondition(!error.localizedDescription.contains("SECRET"))
            if mode == "quota" { precondition(error.localizedDescription.contains("额度")) }
        }
        if ["noaccount","changed","loggedOut"].contains(mode) { precondition(!exists(mode + "-prompt")) }
    }
    precondition(exists("permission-denied"))
    try fixture("dsh","timeout")
    deep.config.cliTimeout = 0.25
    let start = Date()
    FinderTests.refuses { _ = try deep.ask("", [:]) }
    deep.config.cliTimeout = 10
    let stop = deep.cancellation
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) { stop.cancel() }
    do { _ = try deep.ask("", [:]); preconditionFailure("cancel") } catch is CancellationError {}
    precondition(Date().timeIntervalSince(start) < 5)
    print("PASS: manual handoff, account-only ACP, preflight, routing, privacy, permission denial, timeout and cancellation")
}
