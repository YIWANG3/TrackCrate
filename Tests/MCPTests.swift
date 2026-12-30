import AppKit

/// The real listener/stdio processes use only a scratch catalog, preferences
/// domain and private socket. Client configuration tests never touch user files.
@MainActor func checkMCP(settings: AppSettings) throws {
    let id = UUID().uuidString
    let dir = URL(fileURLWithPath:"/private/tmp/TrackCrate-\(id)")
    try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    let defaults = UserDefaults(suiteName:id)!
    defer { defaults.removePersistentDomain(forName:id); try? fm.removeItem(at:dir) }
    try checkMCPClients(dir)

    let library = TrackCollection(at:dir.appendingPathComponent("test.tccatalog"), folder:dir.appendingPathComponent("Music"))
    let model = Downloader(settings:settings, collection:library, player:Player(silent:true))
    let endpoint = dir.appendingPathComponent("ipc/service.sock").path
    var prompts = [String]()
    var allow = false
    let service = MCPService(model, defaults:defaults, endpoint:endpoint) { title,_ in
        prompts.append(title)
        return allow
    }
    defer { service.shutdown() }
    var finished = false, failure: Error?
    Task { @MainActor in
        defer { finished = true }
        func rejected(_ tool: MCPTool, _ args: Object) async {
            do { _ = try await service.execute(tool,args); preconditionFailure("Should refuse " + tool.rawValue) }
            catch { }
        }
        do {
            service.restore()
            precondition(!service.enabled && service.access == .ask)
            await rejected(.searchLibrary,[:])
            service.setEnabled(true)
            precondition(service.enabled, service.issue)
            let other = MCPService(model,defaults:defaults,endpoint:endpoint)
            other.setEnabled(true)
            precondition(!other.enabled && !other.issue.isEmpty)
            await rejected(.save,["title":"Won't save"])
            service.access = .read
            await rejected(.download,["url":youtube+"vid0001___0"])
            await rejected(.save,["title":"Don't save"])
            precondition(prompts.count == 1 && library.items.isEmpty)
            allow = true
            service.access = .ask
            let first = try await service.execute(.save,["title":"First","artist":"Artist","url":youtube+"vid0001___0"])
            let a = first["track_id"] as! String
            precondition(prompts.count == 2)
            service.access = .direct
            let second = try await service.execute(.save,["title":"Second"])
            let b = second["track_id"] as! String
            let edited = try await service.execute(.update,["track_id":a,"artist":"New","album":"Album","note":"draft"])
            precondition(edited["artist"] as? String == "New")
            let page = try await service.execute(.searchLibrary,["limit":1])
            precondition(page["total"] as? Int == 2 && page["next_offset"] as? Int == 1)
            let result = try await service.execute(.searchLibrary,["query":"New"])
            precondition(result["total"] as? Int == 1)
            let created = try await service.execute(.create,["name":"Original","track_ids":[a]])
            let list = created["playlist_id"] as! String
            _ = try await service.execute(.rename,["playlist_id":list,"name":"Renamed"])
            _ = try await service.execute(.add,["playlist_id":list,"track_ids":[a,b]])
            _ = try await service.execute(.move,["playlist_id":list,"track_ids":[b],"before_id":a])
            let playlist = try await service.execute(.playlist,["playlist_id":list])
            precondition((playlist["items"] as? [Object])?.compactMap { $0["track_id"] as? String } == [b,a])
            let details = try await service.execute(.getTrack,["track_id":a])
            precondition(details["note"] as? String == "draft" && details["tags"] as? [String] == [] && (details["playlists"] as? [Object])?.count == 1)
            let reopened = TrackCollection(at:library.file.url, folder:library.folder)
            precondition(reopened.playlists.first?.name == "Renamed" && reopened.items.count == 2)
            _ = try await service.execute(.take,["playlist_id":list,"track_ids":[a]])
            await rejected(.add,["playlist_id":list,"track_ids":[a,UUID().uuidString]])
            precondition(library.playlists.first?.songs.count == 1 && prompts.count == 2)
            allow = false
            await rejected(.remove,["track_id":a])
            await rejected(.delete,["playlist_id":list])
            precondition(prompts.count == 4 && library.items.count == 2 && library.playlists.count == 1)
            let local = try await Task.detached { try LocalRelay().invoke(.lists,[:],path:endpoint) }.value
            precondition(local["total"] as? Int == 1)
            try await checkMCPStdio(endpoint:endpoint, folder:dir)
            allow = true
            _ = try await service.execute(.delete,["playlist_id":list])
            let removed = try await service.execute(.remove,["track_id":b])
            precondition(removed["files_deleted"] as? Bool == false && library.items.count == 1 && library.playlists.isEmpty)
            service.shutdown()
            service.restore()
            precondition(service.enabled)
            service.setEnabled(false)
            service.restore()
            precondition(!service.enabled && !fm.fileExists(atPath:endpoint))
            await rejected(.getTrack,["track_id":a])
            if ProcessInfo.processInfo.environment["TRACKCRATE_TEST_MODAL"] == "1" {
                let prompting = MCPService(model, defaults:defaults, endpoint:endpoint)
                prompting.access = .ask
                prompting.setEnabled(true)
                defer { prompting.setEnabled(false) }
                let relay = LocalRelay()
                let cancel = Timer(timeInterval:0.05,repeats:false) { _ in relay.cancel() }
                let fallback = Timer(timeInterval:3,repeats:false) { _ in
                    MainActor.assumeIsolated { NSApp.abortModal() }
                }
                RunLoop.main.add(cancel,forMode:.modalPanel)
                RunLoop.main.add(fallback,forMode:.modalPanel)
                defer { cancel.invalidate(); fallback.invalidate() }
                let before = library.items
                let result = await Task.detached {
                    try? relay.invoke(.save,["title":"Disconnected MCP test"],path:endpoint)
                }.value
                precondition(result == nil && !cancel.isValid && fallback.isValid)
                precondition(NSApp.modalWindow == nil && before == library.items)
                print("PASS: disconnect dismissed only the pending MCP approval without saving")
            }
            print("PASS: MCP consent, restricted deletes, library, ordered playlists, persisted edits and service lifecycle")
        } catch { failure = error }
    }
    let deadline = Date().addingTimeInterval(25)
    while !finished && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
    precondition(finished,"MCP did not finish")
    if let failure { throw failure }
}

private func checkMCPStdio(endpoint: String, folder: URL) async throws {
    let input = #"""
    {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"fixture","version":"1"},"capabilities":{}}}
    {"jsonrpc":"2.0","method":"notifications/initialized"}
    {"jsonrpc":"2.0","id":2,"method":"tools/list"}
    {"jsonrpc":"2.0","id":"search","method":"tools/call","params":{"name":"search_library","arguments":{"query":"First"}}}
    {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"download","arguments":{"url":"file:///tmp/not-a-song"}}}
    {"jsonrpc":"2.0","id":5,"method":"server/discover"}
    {"jsonrpc":"2.0","id":6,"method":"ping"}
    {"jsonrpc":"2.0","id":0,"method":"tools/call","params":{"name":"list_playlists","arguments":{}}}
    {"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":false}}
    {"jsonrpc":"2.0","id":true,"method":"tools/call","params":{"name":"list_playlists","arguments":{}}}
    {"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"search_library","arguments":{"limit":true}}}
    {"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"save_track","arguments":{"title":"ignored","path":"/tmp"}}}
    {"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"shell","arguments":{}}}
    {"jsonrpc":"2.0","id":"bad","method":"tools/call","params":{"name":"get_track","arguments":{"track_id":"00000000-0000-4000-8000-000000000001"}}}
    """# + "\n"
    let engine = Engine(tools:Tools(),backend:"",root:folder,report:{ _ in })
    let response = try engine.run("stdio",["--mcp-fixture",endpoint],input:input,timeout:8,
                                  executable:Bundle.main.executableURL!.path)
    var replies = [String:Object]()
    for line in response.split(separator:"\n") {
        let obj = try JSONSerialization.jsonObject(with:Data(line.utf8)) as! Object
        let id = obj["id"] is NSNull ? "<null>" : String(describing:obj["id"]!)
        precondition(replies[id] == nil && obj["jsonrpc"] as? String == "2.0")
        replies[id] = obj
    }
    func result(_ key: String) -> Object { replies[key]?["result"] as? Object ?? [:] }
    precondition((result("0")["structuredContent"] as? Object)?["total"] as? Int == 1)
    precondition((replies["<null>"]?["error"] as? Object)?["code"] as? Int == -32600)
    precondition(replies.count == 12 && result("1")["protocolVersion"] as? String == "2025-11-25")
    let tools = result("2")["tools"] as! [Object]
    precondition(Set(tools.compactMap { $0["name"] as? String }) == Set(MCPTool.allCases.map(\.rawValue)))
    precondition((result("search")["structuredContent"] as? Object)?["total"] as? Int == 1)
    precondition(result("bad")["isError"] as? Bool == true)
    precondition((result("5")["supportedVersions"] as? [String])?.contains(MCPProtocol.modern) == true)
    for id in ["4","7","8","9"] { precondition((replies[id]?["error"] as? Object)?["code"] as? Int == -32602) }
    precondition(((replies["7"]?["error"] as? Object)?["message"] as? String)?.contains("参数不符合") == true)
    print("PASS: separate MCP stdio process, handshake, tool discovery, validation, IPC and errors")
}
private func checkMCPClients(_ dir: URL) throws {
    var tools = Tools()
    let bin = dir.appendingPathComponent("bin")
    let apps = dir.appendingPathComponent("Applications")
    let command = dir.appendingPathComponent("中文 App/TrackCrate").path
    try fm.createDirectory(at:bin,withIntermediateDirectories:true)
    tools.dirs = [bin.path]
    for name in ["claude","code","code-insiders","agy","opencode","gemini","cursor-agent","copilot","kiro-cli","qwen","kimi","codebuddy"] {
        try fm.createSymbolicLink(atPath:bin.appendingPathComponent(name).path,withDestinationPath:"/usr/bin/true")
    }
    let plist = apps.appendingPathComponent("Claude.app/Contents/Info.plist")
    try fm.createDirectory(at:plist.deletingLastPathComponent(),withIntermediateDirectories:true)
    try Data().write(to:plist)
    func clients() -> [MCPClient] { MCPClient.discover(tools:tools,in:dir,apps:[apps.path],command:command) }
    let initial = clients()
    precondition(initial.count == 13 && initial.allSatisfy { !$0.installed && $0.problem == nil && !fm.fileExists(atPath:$0.file.path) })
    for client in initial {
        try client.apply(install:true,tools:tools)
        let json = try JSONSerialization.jsonObject(with:Data(contentsOf:client.file)) as! Object
        let group = json[client.format.section] as! Object
        precondition(NSDictionary(dictionary:client.format.value(command)).isEqual(group["trackcrate"]))
    }
    let installed = clients()
    precondition(installed.allSatisfy(\.installed))
    for client in installed { try client.apply(install:false,tools:tools) }
    precondition(clients().allSatisfy { !$0.installed && $0.problem == nil })
    let client = initial.first { $0.name == "VS Code" }!
    let preserved = #"""
    // custom user configuration
    {"inputs":[{"id":"example","text":"/* } */ \"servers\""}], "servers" /* keep */ : {
      "other": {"command":"other","args":["https://example.org","]"],}, // retain
    }, "option":false}
    """#
    try Data(preserved.utf8).write(to:client.file)
    try client.apply(install:true,tools:tools)
    try client.apply(install:true,tools:tools)
    try client.apply(install:false,tools:tools)
    let restored = try String(contentsOf:client.file,encoding:.utf8)
    precondition(restored.contains("/* keep */") && restored.contains("// retain") && restored.contains("https://example.org"))
    for bad in [#"{"servers":{"trackcrate":{"command":"different"}}}"#, #"{"servers":[]}"#, "{truncated", #"{"servers":{},"servers":{}}"#] {
        let data = Data(bad.utf8)
        try data.write(to:client.file)
        do { try client.apply(install:true,tools:tools); preconditionFailure("overwrote conflicting config") } catch { }
        let untouched = try Data(contentsOf:client.file)
        precondition(untouched == data)
    }
    let agy = initial.first { $0.name == "Antigravity" }!
    try Data().write(to:agy.file)
    try agy.apply(install:true,tools:tools)
    let after = clients()
    precondition(after.first(where:{ $0.id == agy.id })?.installed == true)
    print("PASS: MCP client discovery, 13 JSON configurations, JSONC comments, blank files and conflict protection")

    // Optional integration with an installed Codex CLI, always in a disposable CODEX_HOME.
    if ProcessInfo.processInfo.environment["TRACKCRATE_TEST_CODEX"] == "1", let codex = Tools().find("codex") {
        try fm.createSymbolicLink(atPath:bin.appendingPathComponent("codex").path,withDestinationPath:codex)
        tools.dirs += ["/usr/bin","/bin"]
        let custom = dir.appendingPathComponent(".config/isolated/codex")
        func detect() -> MCPClient {
            MCPClient.discover(tools:tools,in:dir,apps:[],command:command,codexHome:custom.path).first { $0.name == "Codex" }!
        }
        let firstRun = detect()
        precondition(!fm.fileExists(atPath:custom.path))
        try firstRun.apply(install:true,tools:tools)
        precondition(detect().installed)
        try detect().apply(install:false,tools:tools)
        let alternate = """
        [mcp_servers.trackcrate] # User note
        command = '\(command)'
        args = [ '--mcp' ] # keep
        """
        try Data(alternate.utf8).write(to:firstRun.file)
        precondition(detect().installed)
        try detect().apply(install:false,tools:tools)
        let client = clients().first { $0.name == "Codex" }!
        try fm.createDirectory(at:client.file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data("# keep this\n[mcp_servers.other]\ncommand = \"other\"\n".utf8).write(to:client.file)
        try client.apply(install:true,tools:tools)
        let configured = clients().first { $0.name == "Codex" }!
        precondition(configured.installed)
        try configured.apply(install:false,tools:tools)
        let after = try String(contentsOf:client.file,encoding:.utf8)
        precondition(!after.contains("trackcrate") && after.contains("[mcp_servers.other]") && after.contains("# keep this"))
        print("PASS: Codex CLI added and removed a single entry in an isolated config")
    }
}
