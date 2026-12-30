import Foundation

/// All input to the app is checked against the very same schemas advertised to clients.
enum MCPTool: String, CaseIterable {
    case searchMusic = "search_music", searchLibrary = "search_library", getTrack = "get_track"
    case download, status = "download_status", cancel = "cancel_download"
    case save = "save_track", update = "update_track", remove = "remove_track"
    case lists = "list_playlists", playlist = "get_playlist", create = "create_playlist"
    case rename = "rename_playlist", delete = "delete_playlist"
    case add = "add_to_playlist", take = "remove_from_playlist", move = "move_in_playlist"

    var writes: Bool {
        switch self {
        case .searchMusic, .searchLibrary, .getTrack, .status, .lists, .playlist: false
        default: true
        }
    }
    var destructive: Bool { self == .remove || self == .delete }
    var title: String {
        switch self {
        case .searchMusic: L("在线搜索歌曲")
        case .searchLibrary: L("搜索当前曲库")
        case .getTrack: L("查询曲目")
        case .download: L("加入下载队列")
        case .status: L("查看下载队列")
        case .cancel: L("取消下载")
        case .save: L("收藏曲目")
        case .update: L("编辑曲目")
        case .remove: L("从曲库移除曲目（保留文件）")
        case .lists: L("列出歌单")
        case .playlist: L("查看歌单")
        case .create: L("创建歌单")
        case .rename: L("重命名歌单")
        case .delete: L("删除歌单（保留曲目）")
        case .add: L("向歌单添加曲目")
        case .take: L("从歌单移除曲目")
        case .move: L("调整歌单顺序")
        }
    }

    private struct Spec {
        let description: String
        let required: [String]
        let optional: [String]
        init(_ detail: String, _ required: [String] = [], _ optional: [String] = []) {
            self.description = detail
            self.required = required
            self.optional = optional
        }
    }
    private var spec: Spec {
        let page = ["offset", "limit"]
        switch self {
        case .searchMusic: return Spec(L("按歌名或歌手搜索 YouTube、B 站，返回候选链接，不调用 AI。"), ["query"], ["site","limit"])
        case .searchLibrary: return Spec(L("按关键词搜索当前曲库，留空列出全部。"), [], ["query"] + page)
        case .getTrack: return Spec(L("查询曲目资料、所属歌单和下载状态。"), ["track_id"])
        case .download: return Spec(L("仅下载有权保存的内容。提供一个候选视频 url 或已有音源的 track_id，二选一。返回任务 ID，随后调用 download_status。"), [], ["url","track_id"])
        case .status: return Spec(L("查询任务进度和结果，省略 job_id 时列出 App、浏览器与 MCP 的最近任务。"), [], ["job_id"] + page)
        case .cancel: return Spec(L("取消指定任务，保留已完成的文件。"), ["job_id"])
        case .save: return Spec(L("收藏一首歌，可选视频链接，不下载。"), ["title"], ["artist","album","url"])
        case .update: return Spec(L("更新指定字段，未提供的字段不变。"), ["track_id"], ["title","artist","album","note"])
        case .remove: return Spec(L("移除曲库记录及其歌单引用，不删除本地文件。"), ["track_id"])
        case .lists: return Spec(L("列出歌单及曲目数量。"), [], page)
        case .playlist: return Spec(L("按顺序列出歌单中的曲目。"), ["playlist_id"], page)
        case .create: return Spec(L("创建歌单，可指定初始曲目。"), ["name"], ["track_ids"])
        case .rename: return Spec(L("修改歌单名称。"), ["playlist_id","name"])
        case .delete: return Spec(L("删除歌单，保留全部曲目。"), ["playlist_id"])
        case .add: return Spec(L("按给定顺序追加已有曲目，自动去重。"), ["playlist_id","track_ids"])
        case .take: return Spec(L("移除歌单里的曲目，保留曲库记录。"), ["playlist_id","track_ids"])
        case .move: return Spec(L("把曲目移至 before_id 前方，省略则移至末尾。"), ["playlist_id","track_ids"], ["before_id"])
        }
    }

    private func schema(_ key: String) -> Object {
        switch key {
        case "site": return ["type":"string", "enum":["youtube","bilibili","all"]]
        case "limit": return ["type":"integer","minimum":1,"maximum":self == .searchMusic ? 20 : 100]
        case "offset": return ["type":"integer","minimum":0,"maximum":10_000_000]
        case "track_ids": return ["type":"array","items":["type":"string","format":"uuid"],"minItems":1,"maxItems":100,"uniqueItems":true]
        case "url": return ["type":"string","format":"uri","maxLength":2048,"description":L("YouTube、B 站、抖音或 TikTok 的完整视频链接")]
        case "track_id","job_id","playlist_id","before_id": return ["type":"string","format":"uuid"]
        default:
            let empty = key == "artist" || key == "album" || key == "note" || key == "query" && self == .searchLibrary
            return ["type":"string","minLength":empty ? 0 : 1,"maxLength":key == "note" ? 4000 : key == "name" ? 80 : 300]
        }
    }
    var definition: Object {
        let fields = spec.required + spec.optional
        let properties = Dictionary(uniqueKeysWithValues: fields.map { ($0,schema($0)) })
        let input: Object = ["type":"object", "properties":properties, "required":spec.required, "additionalProperties":false]
        let annotations: Object = ["title":title, "readOnlyHint":!writes,
                                   "destructiveHint":destructive || self == .update || self == .take || self == .cancel || self == .rename || self == .move,
                                   "openWorldHint":self == .searchMusic || self == .download]
        return ["name":rawValue,"description":spec.description,"inputSchema":input,"annotations":annotations]
    }

    func validate(_ args: Object) throws {
        let bad = Failure(L("参数不符合 \(rawValue) 的要求，请检查必填字段和格式。"))
        guard spec.required.allSatisfy({ args[$0] != nil }) else { throw bad }
        for (key, value) in args {
            guard (spec.required + spec.optional).contains(key) else { throw bad }
            let rule = schema(key)
            switch rule["type"] as? String {
            case "integer":
                guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), let v = value as? Int,
                      v >= rule["minimum"] as! Int, v <= rule["maximum"] as! Int else { throw bad }
            case "array":
                guard let strings = value as? [String], !strings.isEmpty, strings.count <= 100,
                      Set(strings.compactMap(UUID.init(uuidString:))).count == strings.count else { throw bad }
            default:
                guard let text = value as? String, !text.utf8.contains(0),
                      text.count <= (rule["maxLength"] as? Int ?? 64),
                      text.trimmingCharacters(in: .whitespacesAndNewlines).count >= (rule["minLength"] as? Int ?? 1) else { throw bad }
                if let values = rule["enum"] as? [String], !values.contains(text) { throw bad }
                if rule["format"] as? String == "uuid", UUID(uuidString: text) == nil { throw bad }
                if key == "url" {
                    guard let url = URL(string: text), url.user == nil, url.password == nil, url.port == nil,
                          Video(url) != nil else { throw Failure(L("只接受支持平台的完整视频链接。")) }
                }
            }
        }
        if self == .download && args.count != 1 { throw bad }
        if self == .update && args.count < 2 { throw bad }
    }
}

enum MCPProtocol {
    static let modern = "2026-07-28"
    static let versions = [modern,"2025-11-25","2025-06-18","2025-03-26","2024-11-05"]
    static let serverInfo = ["name":"TrackCrate","version":Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0"]
    static let capabilities: Object = ["tools":["listChanged":false]]
    static let instructions = L("查询和管理 Mac 当前打开的 TrackCrate 曲库。先查找再用返回的 ID 或链接操作。下载只提交任务，使用 download_status 检查结果。")

    static func error(_ id: Any?, _ code: Int, _ message: String, data: Object? = nil) -> Object {
        var detail: Object = ["code":code,"message":message]
        detail["data"] = data
        return ["jsonrpc":"2.0","id":id ?? NSNull(),"error":detail]
    }

    static func reply(_ id: Any, _ body: Object) -> Object {
        var result = body
        result["_meta"] = ["io.modelcontextprotocol/serverInfo":serverInfo]
        return ["jsonrpc":"2.0","id":id,"result":result]
    }

    static func failedTool(_ id: Any, _ message: String) -> Object {
        reply(id, ["content":[["type":"text","text":message]],"isError":true])
    }

    /// JSON booleans bridge to NSNumber and can otherwise cancel IDs 0 and 1.
    static func requestKey(_ id: Any?) -> String? {
        if let string = id as? String { return "s" + string }
        guard let number = id as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let integer = id as? Int else { return nil }
        return "i" + String(integer)
    }

    static func answer(_ frame: Object, call: (MCPTool, Object) throws -> Object) -> Object? {
        let requestID = frame["id"]
        guard frame["jsonrpc"] as? String == "2.0", let method = frame["method"] as? String else {
            return error(nil, -32600, "Invalid request")
        }
        guard let id = requestID else { return nil }
        guard requestKey(id) != nil else {
            return error(nil, -32600, "Invalid request ID")
        }
        guard frame["params"] == nil || frame["params"] is Object else { return error(id,-32602,"Invalid params") }
        let params = frame["params"] as? Object ?? [:]
        if let meta = params["_meta"] as? Object, let version = meta["io.modelcontextprotocol/protocolVersion"] as? String,
           !versions.contains(version) {
            return error(id,-32022,"Unsupported protocol version", data:["requested":version,"supported":versions])
        }
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            let version = versions.dropFirst().contains(requested) ? requested : versions[1]
            return reply(id, ["protocolVersion":version, "serverInfo":serverInfo, "capabilities":capabilities, "instructions":instructions])
        case "server/discover":
            return reply(id, ["supportedVersions":[modern],"capabilities":capabilities,"instructions":instructions])
        case "ping": return reply(id, [:])
        case "tools/list": return reply(id, ["tools":MCPTool.allCases.map(\.definition)])
        case "tools/call":
            guard let raw = params["name"] as? String, let tool = MCPTool(rawValue: raw),
                  params["arguments"] == nil || params["arguments"] is Object else { return error(id,-32602,"Invalid tool or arguments") }
            let args = params["arguments"] as? Object ?? [:]
            do { try tool.validate(args) } catch { return self.error(id,-32602,error.localizedDescription) }
            do {
                let object = try call(tool, args)
                let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys,.withoutEscapingSlashes])
                return reply(id, ["content":[["type":"text","text":String(decoding: data, as: UTF8.self)]],
                                  "structuredContent":object,"isError":false])
            } catch {
                return failedTool(id, (error as? Failure)?.message ?? L("调用未完成。"))
            }
        default: return error(id,-32601,"Method not found")
        }
    }
}
