import Foundation

/// Discovery is passive. Only a click on a specific client may change its user config.
struct MCPClient: Identifiable {
    enum Format {
        case common, stdio, code, opencode, copilot, codex(String, home: URL), manual(String)
        var section: String {
            switch self {
            case .code: "servers"
            case .opencode: "mcp"
            default: "mcpServers"
            }
        }
        func value(_ path: String) -> Object {
            var value: Object = ["command": path, "args": ["--mcp"]]
            switch self {
            case .code, .stdio: value["type"] = "stdio"
            case .copilot: value["type"] = "local"; value["tools"] = ["*"]
            case .opencode: return ["type":"local","command":[path,"--mcp"],"enabled":true]
            default: break
            }
            return value
        }
    }

    let name: String
    let file: URL
    let format: Format
    let command: String
    private(set) var installed = false
    private(set) var problem: String?
    var id: String { name }
    static var executable: String { Bundle.main.executableURL?.path ?? CommandLine.arguments[0] }

    static func snippet(_ path: String = executable) throws -> String {
        let config = ["mcpServers":["trackcrate":Format.common.value(path)]]
        let data = try JSONSerialization.data(withJSONObject:config, options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
        return String(decoding:data, as:UTF8.self)
    }

    static func discover(tools: Tools, in directory: URL = home,
                         apps: [String] = ["/Applications",home.path + "/Applications"],
                         command: String = executable, codexHome: String? = nil) -> [MCPClient] {
        let agents = tools.detectAgents(appFolders:apps).filter { !$0.brokenLink }
        func found(_ id: String) -> Bool { agents.contains { $0.id == id } }
        func app(_ name: String) -> Bool {
            apps.contains { fm.fileExists(atPath:$0 + "/" + name + ".app/Contents/Info.plist") }
        }
        func path(_ possible: [String]) -> String {
            possible.first { fm.fileExists(atPath:directory.appendingPathComponent($0).path) } ?? possible[0]
        }
        var clients = [MCPClient]()
        func add(_ name: String, _ relative: String, _ format: Format = .common) {
            let file = relative.hasPrefix("/") ? URL(fileURLWithPath:relative) : directory.appendingPathComponent(relative)
            var client = MCPClient(name:name, file:file, format:format, command:command)
            do { client.installed = try client.inspect() }
            catch { client.problem = (error as? Failure)?.message ?? MCPConfig.invalid.message }
            clients.append(client)
        }
        if let cli = tools.find("codex") {
            let custom = codexHome ?? (directory == home ? ProcessInfo.processInfo.environment["CODEX_HOME"] : nil)
            let folder = custom.flatMap { $0.hasPrefix("/") ? $0 : nil } ?? ".codex"
            add("Codex", folder + "/config.toml", .codex(cli, home:directory))
        } else if app("Codex") { add("Codex", "", .manual(L("请安装 Codex CLI 后重新检测"))) }
        if tools.find("claude") != nil { add("Claude Code", ".claude.json", .stdio) }
        if app("Claude") { add("Claude Desktop", "Library/Application Support/Claude/claude_desktop_config.json") }
        if app("Visual Studio Code") || tools.find("code") != nil { add("VS Code", "Library/Application Support/Code/User/mcp.json", .code) }
        if app("Visual Studio Code - Insiders") || tools.find("code-insiders") != nil {
            add("VS Code Insiders", "Library/Application Support/Code - Insiders/User/mcp.json", .code)
        }
        if app("Antigravity") || app("Antigravity IDE") || found("agy") {
            add("Antigravity",path([".gemini/config/mcp_config.json",".gemini/antigravity/mcp_config.json"]))
        }
        if found("cursor-agent") || app("Grok Build") {
            add(app("Grok Build") ? "Grok Build / Cursor" : "Cursor", ".cursor/mcp.json")
        }
        if found("gemini") { add("Gemini CLI", ".gemini/settings.json") }
        if found("opencode") { add("OpenCode", path([".config/opencode/opencode.jsonc",".config/opencode/opencode.json"]), .opencode) }
        if found("copilot") { add("GitHub Copilot CLI", ".copilot/mcp-config.json", .copilot) }
        if found("kiro-cli") { add("Kiro", ".kiro/settings/mcp.json") }
        if found("kimi") { add("Kimi Code", ".kimi/mcp.json") }
        if found("qwen") { add("Qwen Code", ".qwen/settings.json") }
        if found("codebuddy") {
            add("CodeBuddy Code",path([".codebuddy/.mcp.json",".codebuddy/mcp.json",".codebuddy.json"]))
        }
        if found("workbuddy") { add("WorkBuddy", "", .manual(L("请在客户端的连接器设置中导入本地配置"))) }
        if found("dsh") { add("DeepSeek Harness", "", .manual(L("请在客户端的 MCP 设置中添加本地命令"))) }
        if found("grokbot") { add("Grok Bot", "", .manual(L("命令运行在云端，无法直接访问这台 Mac"))) }
        return clients
    }

    private func read() throws -> Data? {
        guard (try? fm.destinationOfSymbolicLink(atPath:file.path)) == nil else { throw MCPConfig.invalid }
        guard fm.fileExists(atPath:file.path) else { return nil }
        let values = try file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? Int.max) <= 16 * 1024 * 1024 else { throw MCPConfig.invalid }
        return try Data(contentsOf:file)
    }

    private func config(_ data: Data?) throws -> MCPConfig {
        try MCPConfig(data:data ?? Data(),section:format.section,entry:format.value(command))
    }

    private func inspect() throws -> Bool {
        if case .manual(let reason) = format { throw Failure(reason) }
        let data = try read()
        guard case .codex = format else { return try config(data).installed() }
        // Match the small table written by 'codex mcp add'. Ambiguous or
        // customized tables are never removed, even if the command matches.
        let lines = String(decoding:data ?? Data(),as:UTF8.self).components(separatedBy:.newlines)
            .map(Self.tomlLine).filter { !$0.isEmpty }
        guard let start = lines.firstIndex(of:"[mcp_servers.trackcrate]") else {
            if lines.contains(where:{ $0.contains("mcp_servers") && $0.contains("trackcrate") }) { throw MCPConfig.conflict }
            return false
        }
        let table = lines.dropFirst(start+1).prefix { !$0.hasPrefix("[") }
        guard table.count == 2, !lines.contains(where:{ $0.hasPrefix("[mcp_servers.trackcrate.") }) else { throw MCPConfig.conflict }
        var fields = [String:String]()
        for line in table {
            let pair = line.split(separator:"=",maxSplits:1).map { $0.trimmingCharacters(in:.whitespaces) }
            guard pair.count == 2 else { throw MCPConfig.conflict }
            fields[pair[0]] = pair[1]
        }
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        guard let program = fields["command"], let args = fields["args"],
              (try? decoder.decode([String].self, from:Data(args.utf8))) == ["--mcp"],
              program == "'\(command)'" || (try? JSONDecoder().decode(String.self,from:Data(program.utf8))) == command
        else { throw MCPConfig.conflict }
        return true
    }

    /// An inline TOML comment begins only outside a quoted command path.
    private static func tomlLine(_ line: String) -> String {
        var quote: Character?, escaped = false
        let text = line.prefix { c in
            if escaped { escaped = false }
            else if c == "\\" && quote == "\"" { escaped = true }
            else if let current = quote {
                if current == c { quote = nil }
            } else if c == "'" || c == "\"" { quote = c }
            else if c == "#" { return false }
            return true
        }
        return text.trimmingCharacters(in:.whitespaces)
    }

    func apply(install: Bool, tools: Tools) throws {
        guard problem == nil else { throw MCPConfig.invalid }
        if case .codex(let executable, let userHome) = format {
            guard try inspect() != install else { return }
            try changeCodex(executable, home:userHome, install:install, tools:tools)
            return
        }
        if case .manual = format { throw MCPConfig.invalid }
        let original = try read()
        let document = try config(original)
        guard try document.installed() != install else { return }
        let data = try document.changed(install:install)
        let directory = file.deletingLastPathComponent()
        try fm.createDirectory(at:directory, withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        // Keep other clients' private settings private, including during replacement.
        let temp = directory.appendingPathComponent(".trackcrate-" + UUID().uuidString)
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw MCPConfig.invalid }
        defer { try? fm.removeItem(at:temp) }
        let writer = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        try writer.write(contentsOf:data)
        try writer.close()
        guard try read() == original else { throw Failure(L("配置已被其他程序更改，请重新检测。")) }
        if original == nil {
            guard link(temp.path,file.path) == 0 else { throw MCPConfig.invalid }
        } else if rename(temp.path,file.path) != 0 { throw MCPConfig.invalid }
    }

    /// Codex owns its TOML parser. No login or model invocation is involved.
    private func changeCodex(_ cli: String, home: URL, install: Bool, tools: Tools) throws {
        let folder = file.deletingLastPathComponent()
        if install {
            try fm.createDirectory(at:folder, withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        }
        let original = try read()
        let env = ["CODEX_HOME":folder.path, "HOME":home.path,
                   "PATH":tools.dirs.joined(separator:":"), "LANG":"en_US.UTF-8"]
        let engine = Engine(tools:tools, backend:"", root:folder, report:{ _ in })
        func run(_ args: [String]) throws -> String {
            try engine.run("codex",["mcp"]+args,timeout:10,executable:cli,environment:env)
        }
        // Confirm the effective name is free too (including inline TOML and
        // managed entries). Don't forward CLI output containing other settings.
        let existing: String?
        do { existing = try run(["get","trackcrate","--json"]) }
        catch let error as Failure where error.message.contains("No MCP server named 'trackcrate' found") { existing = nil }
        catch { throw MCPConfig.invalid }
        if install {
            guard existing == nil else { throw MCPConfig.conflict }
        } else {
            guard let existing, let config = try? engine.parse(existing)["transport"] as? Object,
                  config["command"] as? String == command, config["args"] as? [String] == ["--mcp"],
                  try inspect() else { throw MCPConfig.conflict }
        }
        guard try read() == original else { throw Failure(L("配置已被其他程序更改，请重新检测。")) }
        do { _ = try run(install ? ["add","trackcrate","--",command,"--mcp"] : ["remove","trackcrate"]) }
        catch { throw Failure(L("Codex 配置失败，请确认 CLI 支持 codex mcp 命令。")) }
        guard try inspect() == install else { throw MCPConfig.invalid }
    }
}
