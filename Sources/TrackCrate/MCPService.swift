import AppKit
import Combine

/// There is one service on the App's main actor. Only this process owns the
/// open catalog, download state, consent prompts and persisted MCP switches.
@MainActor final class MCPService: ObservableObject {
    enum Access: String, CaseIterable {
        case ask = "写入前询问", read = "只读", direct = "允许直接写入"
    }

    private unowned let app: Downloader
    private var library: TrackCollection { app.collection }
    private var listener: LocalListener?
    private let defaults: UserDefaults
    private let endpoint: String
    private var pendingApproval: JobCancellation?
    private var epoch = UUID()
    private var searches = [UUID:JobCancellation]()
    private let confirm: ((String,String) -> Bool)?

    @Published private(set) var enabled = false
    @Published var access: Access { didSet { defaults.set(access.rawValue, forKey: "mcpAccess") } }
    @Published var issue = ""

    init(_ app: Downloader, defaults: UserDefaults = .standard, endpoint: String = LocalChannel.mcp,
         confirm: ((String,String) -> Bool)? = nil) {
        self.app = app
        self.defaults = defaults
        self.endpoint = endpoint
        self.access = defaults.string(forKey: "mcpAccess").flatMap(Access.init) ?? .ask
        self.confirm = confirm
    }

    private func requestApproval(_ title: String, _ detail: String, stop: JobCancellation) -> Bool {
        if let confirm { return confirm(title,detail) }
        let alert = NSAlert()
        alert.messageText = L("允许 MCP \(title)？")
        alert.informativeText = detail
        alert.addButton(withTitle: L("拒绝"))
        alert.addButton(withTitle: L("本次允许"))
        // NSAlert runs its own modal event loop. A client disconnect, timeout
        // or service shutdown must dismiss only this alert, even in that loop.
        let timer = Timer(timeInterval:0.1,repeats:true) { _ in
            guard (try? stop.check()) == nil else { return }
            MainActor.assumeIsolated {
                if NSApp.modalWindow === alert.window { NSApp.abortModal() }
            }
        }
        RunLoop.main.add(timer, forMode:.modalPanel)
        defer { timer.invalidate() }
        NSApp.activate(ignoringOtherApps:true)
        return inFront(alert.runModal) == .alertSecondButtonReturn
    }

    func restore() {
        if defaults.bool(forKey: "mcpEnabled") { setEnabled(true) }
    }

    func shutdown() {
        listener?.close()
        listener = nil
        epoch = UUID()
        enabled = false
        pendingApproval?.cancel()
        for stop in searches.values { stop.cancel() }
    }

    func setEnabled(_ on: Bool) {
        issue = ""
        if !on {
            defaults.set(false, forKey: "mcpEnabled")
            shutdown()
            return
        }
        guard !enabled else { return }
        do {
            let generation = epoch
            listener = try LocalListener(path: endpoint) { [weak self] frame, stop in
                guard let self, self.epoch == generation else { throw Failure(L("MCP 服务已关闭。")) }
                guard let name = frame["name"] as? String, let tool = MCPTool(rawValue:name),
                      let args = frame["arguments"] as? Object else { throw LocalChannel.unavailable }
                return try await self.execute(tool, args, stop: stop)
            }
            enabled = true
            defaults.set(true, forKey: "mcpEnabled")
        } catch { issue = L("MCP 服务启动失败，请确认没有另一个 TrackCrate 正在提供服务。") }
    }

    private func authorize(_ tool: MCPTool, _ args: Object, stop: JobCancellation) throws {
        guard enabled else { throw Failure(L("请在 TrackCrate 设置中开启 MCP。")) }
        try stop.check()
        guard tool.writes else { return }
        guard access != .read else { throw Failure(L("MCP 处于只读模式。")) }
        // A direct grant never includes deleting a song or an entire playlist.
        if access == .ask || tool.destructive {
            guard pendingApproval == nil else { throw Failure(L("正在等待另一项操作的确认。")) }
            let before = epoch, catalog = library.file
            pendingApproval = stop
            defer { pendingApproval = nil }
            var lines = [L("当前曲库 · ") + library.file.name]
            if let id = (args["playlist_id"] as? String).flatMap(UUID.init(uuidString:)),
               let list = library.playlists.first(where: { $0.id == id }) { lines.append(L("歌单 · ") + list.name) }
            if let id = (args["track_id"] as? String).flatMap(UUID.init(uuidString:)),
               let track = library.song(id) { lines.append(L("曲目 · ") + track.title) }
            if let id = (args["job_id"] as? String).flatMap(UUID.init(uuidString:)),
               let batch = app.downloads.first(where: { $0.id == id }) { lines.append(batch.title) }
            if let ids = args["track_ids"] as? [String] {
                let titles = ids.prefix(4).compactMap { library.song(UUID(uuidString: $0))?.title }
                lines.append(L("\(ids.count) 首 · ") + titles.joined(separator:"、") + (ids.count > 4 ? "…" : ""))
            }
            for key in ["name","title","artist","album","url","note"] {
                if let text = args[key] as? String { lines.append(key + " · " + String(text.prefix(180))) }
            }
            if tool == .download { lines.append(L("请确认你有权保存所选内容。")) }
            guard requestApproval(tool.title, lines.joined(separator:"\n"), stop:stop), enabled, epoch == before,
                  catalog == library.file, access != .read else { throw Failure(L("未获授权，操作已停止。")) }
        }
        try stop.check()
    }

    func execute(_ tool: MCPTool, _ args: Object, stop: JobCancellation = JobCancellation()) async throws -> Object {
        try tool.validate(args)
        try authorize(tool, args, stop: stop)
        if tool.writes && tool != .cancel {
            guard library.problem == nil else { throw Failure(L("无法写入当前曲库，请在 App 内检查。")) }
            try library.saveDrafts()
        }
        func string(_ k: String) -> String { (args[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func id(_ k: String) -> UUID? { UUID(uuidString: string(k)) }
        func track() throws -> Favorite {
            guard let song = library.song(id("track_id")) else { throw Failure(L("当前曲库里没有这首歌。")) }
            return song
        }
        func list(_ key: UUID?) throws -> Playlist {
            guard let value = library.playlists.first(where: { $0.id == key }) else { throw Failure(L("当前曲库里没有这个歌单。")) }
            return value
        }
        let ids = (args["track_ids"] as? [String] ?? []).compactMap(UUID.init(uuidString:))
        guard ids.allSatisfy({ library.song($0) != nil }) else { throw Failure(L("部分曲目已不在当前曲库。")) }
        let url = (args["url"] as? String).flatMap(URL.init(string:)).flatMap(Video.init)?.link
        let offset = args["offset"] as? Int ?? 0, limit = args["limit"] as? Int ?? 30
        func page<T>(_ rows: [T], _ render: (T) -> Object) -> Object {
            let slice = rows.dropFirst(offset).prefix(limit)
            var result: Object = ["items":slice.map(render),"total":rows.count,"offset":offset]
            if offset + slice.count < rows.count { result["next_offset"] = offset + slice.count }
            return result
        }

        switch tool {
        case .searchMusic:
            let sites: Set<Site> = Site(rawValue: string("site")).map { [$0] } ?? [.youtube,.bilibili]
            guard searches.count < 4 else { throw Failure(L("已有多项搜索，请稍后再试。")) }
            let request = UUID()
            searches[request] = stop
            defer { searches[request] = nil }
            let result = try await app.searchMusic(string("query"), sites: sites, limit: min(limit,20), stop: stop)
            try stop.check()
            let items = result.songs.map { song -> Object in
                var item: Object = ["title":String(song.title.prefix(500)),"channel":String(song.channel.prefix(300)),
                                    "site":song.site.rawValue,"url":song.video.link.absoluteString]
                item["duration_seconds"] = song.duration
                return item
            }
            let unavailable = sites.filter { site in result.missed.contains(where: { $0.hasPrefix(site.name) }) }.map(\.rawValue)
            if items.isEmpty && unavailable.count == sites.count { throw Failure(L("所选平台未响应，请在 App 中检查依赖或稍后再试。")) }
            return ["items":items,"unavailable_sites":unavailable]
        case .searchLibrary:
            return page(library.search(string("query")), summary)
        case .getTrack:
            let song = try track()
            var result = summary(song)
            result["note"] = song.note
            result["tags"] = song.tags.map(\.name)
            result["playlists"] = library.playlists.filter { $0.songs.contains(song.id) }.map(playlist)
            return result
        case .save:
            let song = Favorite(title: string("title"), artist: string("artist"), album: string("album"), recording: url)
            let saved = try library.add([song])
            return ["track_id":saved.uuidString]
        case .update:
            var song = try track()
            if args["title"] != nil { song.title = string("title") }
            if args["artist"] != nil { song.artist = string("artist") }
            if args["album"] != nil { song.album = string("album") }
            if let note = args["note"] as? String { song.note = note }
            try library.edit(song)
            return summary(song)
        case .remove:
            let song = try track()
            guard !app.pendingDownloads.contains(where: { batch in
                batch.jobs.contains { $0.item == song.id || song.hasRecording($0.video.link) }
            }) else { throw Failure(L("此曲目正在下载，请先取消任务。")) }
            try library.remove(song.id)
            return ["removed":song.id.uuidString,"files_deleted":false]
        case .download:
            let job = try app.enqueueExternal(url: url, track: id("track_id"))
            return try batch(job)
        case .status:
            if let key = id("job_id") { return try batch(key) }
            return page(app.downloads.reversed().filter { $0.catalog == library.file.url }, download)
        case .cancel:
            guard let key = id("job_id") else { throw Failure(L("缺少任务 ID")) }
            _ = try batch(key)
            try app.cancelDownload(key)
            return try batch(key)
        case .lists: return page(library.playlists, playlist)
        case .create:
            let key = try library.makePlaylist(string("name"), songs: ids)
            return playlist(try list(key))
        case .playlist, .rename, .delete, .add, .take, .move:
            let value = try list(id("playlist_id"))
            switch tool {
            case .playlist:
                var result = page(value.songs.compactMap(library.song), summary)
                result["playlist"] = playlist(value)
                return result
            case .rename: try library.rename(value.id, to: string("name"))
            case .delete:
                try library.removePlaylist(value.id)
                return ["removed":value.id.uuidString]
            case .add: try library.put(ids, in: value.id)
            case .take, .move:
                let before = id("before_id")
                guard Set(value.songs).isSuperset(of: ids), before.map(value.songs.contains) ?? true else {
                    throw Failure(L("歌单中找不到指定的曲目。"))
                }
                if tool == .take { try library.take(Set(ids), from: value.id) }
                else { try library.move(Set(ids), before: before, in: value.id) }
            default: break
            }
            return playlist(try list(value.id))
        }
    }

    private func summary(_ item: Favorite) -> Object {
        var result: Object = ["track_id":item.id.uuidString,"title":item.title,"artist":item.artist,"album":item.album,
                              "downloaded":library.audio(item) != nil,"can_download":app.isDirect(item)]
        result["url"] = item.recording.flatMap(Video.init)?.link.absoluteString
        return result
    }
    private func playlist(_ list: Playlist) -> Object {
        ["playlist_id":list.id.uuidString,"name":list.name,"count":list.songs.count]
    }
    private func batch(_ key: UUID) throws -> Object {
        guard let value = app.downloads.first(where: { $0.id == key && $0.catalog == library.file.url }) else {
            throw Failure(L("找不到该任务，可能已从最近记录移除。"))
        }
        return download(value)
    }
    private func download(_ batch: Downloader.Batch) -> Object {
        let running = batch.state == .running
        return ["job_id":batch.id.uuidString,"source":batch.source.rawValue,
                "state":running && app.stopping ? "cancelling" : batch.state.rawValue,
                "total":batch.jobs.count,"completed":batch.completed,"failed":batch.failed,
                "title":batch.title,"track_ids":batch.tracks.map(\.uuidString)]
    }
}
