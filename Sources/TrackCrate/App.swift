import SwiftUI
import AppKit

let labels = ["codex": "Codex", "claude": "Claude Code"]

struct Entry: Identifiable {
    let id = UUID()
    let text: String
    let file: URL?
    let failed: Bool
}

@MainActor final class Downloader: ObservableObject {
    let settings: AppSettings
    let collection: TrackCollection
    @Published var tools = Tools()
    @Published var backend = UserDefaults.standard.string(forKey: "provider") ?? "" {
        didSet {
            if backend != oldValue { check = ""; checkError = "" }
            UserDefaults.standard.set(backend, forKey: "provider")
        }
    }
    @Published var note = "" {
        didSet { if oldValue != note && !working { playlist = []; selected = []; status = ""; entries = [] } }
    }
    @Published var playlist: [String] = [] {
        didSet { if playlist.isEmpty { playlistInfo = nil } }
    }
    private var playlistInfo: TrackList?
    @Published var selected = Set<Int>()
    var isPlaylist: Bool {
        Bili.id(note.trimmingCharacters(in: .whitespacesAndNewlines)) != nil || Bili.timedRows(note).count >= 3
    }
    var action: String {
        if !playlist.isEmpty { return "下载所选 (\(selected.count))" }
        return isPlaylist ? "识别曲目" : "下载"
    }
    @Published var status = ""
    @Published var working = false
    @Published var choices: [Song] = []
    @Published var entries: [Entry] = []
    @Published var check = ""
    @Published var testing = false
    @Published var checkError = ""
    @Published var current = 0
    @Published var total = 0
    @Published var candidateTitle = ""
    /// Why the current job's candidates were not checked by the agent. Empty when they were.
    @Published var matchProblem = ""
    @Published var stopAfterCurrent = false

    private var job: Task<Void, Never>?
    private var cancellation: JobCancellation?

    func stop() {
        guard working else { return }
        cancellation?.cancel()
        job?.cancel()
        stopAfterCurrent = true
        if !choices.isEmpty { select(nil) }
        status = "正在取消当前任务…"
    }

    private enum Selection { case download(Song), bookmark, skip }
    private var pending: CheckedContinuation<Selection, Never>?
    private var candidateOrigin: Discovery?
    @Published var collectionError = ""

    init(settings: AppSettings, collection: TrackCollection? = nil) {
        self.settings = settings
        self.collection = collection ?? TrackCollection()
        refresh()
    }

    func refresh() {
        tools = Tools()
        if backend.isEmpty && UserDefaults.standard.object(forKey: "provider") == nil {
            backend = tools.backends.first ?? ""
        } else if !tools.backends.contains(backend) { backend = "" }
        check = ""
        checkError = ""
    }

    func select(_ song: Song?) {
        finishChoice(song.map(Selection.download) ?? .skip)
    }

    private func finishChoice(_ decision: Selection) {
        choices = []
        candidateOrigin = nil
        pending?.resume(returning: decision)
        pending = nil
    }

    func bookmarkChoice(_ song: Song) {
        guard choices.contains(where: { $0.id == song.id }), Engine.valid(song.id) else { return }
        let track = Favorite(title: song.title, artist: song.channel, recording: URL(string: youtube + song.id),
                             sources: candidateOrigin.map { [$0] } ?? [])
        do {
            let id = try collection.add([track])
            collection.select(id)
            finishChoice(.bookmark)
        } catch { collectionError = error.localizedDescription }
    }

    func bookmarkInput() -> UUID? {
        guard !working else { return nil }
        let tracks: [Favorite]
        if !playlist.isEmpty {
            let origin = Discovery.from(note)
            tracks = selected.sorted().filter(playlist.indices.contains).map { Favorite.cue(playlist[$0], from: origin) }
        } else {
            let rows = Bili.timedRows(note)
            if rows.count >= 3 {
                let origin = Discovery.from(note)
                tracks = rows.map { Favorite.cue($0, from: origin) }
            } else {
                let lines = note.components(separatedBy: .newlines).compactMap(Discovery.from)
                tracks = lines.map(Favorite.bookmark)
            }
        }
        do {
            let id = try collection.add(tracks)
            collection.select(id)
            return id
        } catch {
            collectionError = error.localizedDescription
            return nil
        }
    }

    func reveal() {
        let dir = settings.archiveURL
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        } catch {
            status = error.localizedDescription
        }
    }

    func test() {
        guard !testing, !working, !backend.isEmpty else { return }
        checkError = ""
        let engine = Engine(
            tools: tools,
            backend: backend,
            root: settings.archiveURL,
            config: settings.engineConfig,
            report: { _ in }
        )
        testing = true
        check = "检查中…"
        Task {
            do {
                let result = try await Task.detached { try engine.subscriptionStatus() }.value
                if backend == engine.backend { check = result }
            } catch {
                if backend == engine.backend {
                    check = "检查失败"
                    checkError = error.localizedDescription
                }
            }
            testing = false
        }
    }

    func submit(frames: Bool = false, original: Bool = false) {
        let input = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working && !testing && !input.isEmpty else { return }
        let maxBatch = settings.maxBatchSize
        if !original && !frames && !playlist.isEmpty {
            guard !selected.isEmpty, selected.count <= maxBatch, selected.allSatisfy(playlist.indices.contains) else {
                status = "请选择 1 到 \(maxBatch) 首曲目"
                return
            }
        }
        let alwaysConfirm = settings.alwaysConfirmMatch
        let autoClear = settings.autoClearInput
        var config = settings.engineConfig
        let review = LegacyReview()
        config.review = { name, payload in review.confirm(provider: name, payload: payload) }
        let engine = Engine(
            tools: tools,
            backend: backend,
            root: settings.archiveURL,
            config: config
        ) { message in
            DispatchQueue.main.async {
                if self.working && !self.stopAfterCurrent { self.status = message }
            }
        }
        entries = []
        current = 0
        total = 0
        matchProblem = ""
        stopAfterCurrent = false
        working = true
        status = "正在解析…"
        cancellation = engine.cancellation
        job = Task {
            defer {
                job = nil
                cancellation = nil
                working = false
                if stopAfterCurrent { status = "已停止"; stopAfterCurrent = false }
            }
            var saved = 0, errors = 0, skipped = 0, bookmarked = 0
            do {
                let items: [Object]
                var asked = false
                if original, let bv = Bili.id(input) {
                    playlist = []
                    selected = []
                    items = [["id": bv, "query": "视频音轨 · " + bv]]
                } else if !frames && !playlist.isEmpty {
                    items = selected.sorted().map { index in
                        let row = playlist[index]
                        let discovery = TrackMetadata.discovery(row: row, source: playlistInfo?.source ?? "歌单",
                                                               video: Bili.id(input), title: playlistInfo?.videoTitle)
                        return ["query": Bili.query(row), "browse": false, "cue": row, "discovery": discovery]
                    }
                    guard items.count <= maxBatch else { throw Failure("请一次选择最多 \(maxBatch) 首") }
                    playlist = []
                    selected = []
                } else if isPlaylist {
                    playlist = []
                    selected = []
                    let list: TrackList
                    let pasted = Bili.timedRows(input)
                    if frames, let bv = Bili.id(input) {
                        list = try await Task.detached { try engine.frameTracks(bv) }.value
                    } else if pasted.count >= 3 {
                        list = TrackList(source: "粘贴的歌单", rows: pasted)
                    } else if let id = Bili.id(input) {
                        list = try await Bili.fetch(id, engine: engine)
                    } else {
                        throw Failure("未识别到 BV 号")
                    }
                    if stopAfterCurrent { return }
                    playlistInfo = list
                    playlist = list.rows
                    selected = Set(playlist.indices.prefix(maxBatch))
                    status = list.source + " · " + String(playlist.count) + " 首"
                    return
                } else {
                    (items, asked) = try await Task.detached { try engine.interpret(input) }.value
                }
                guard items.count <= maxBatch else { throw Failure("一次最多 \(maxBatch) 首，请分批添加") }
                let requests = items.filter { $0["id"] == nil }.map {
                    (query: $0["query"] as? String ?? "", browse: $0["browse"] as? Bool)
                }
                var matches = [SongMatch]()
                if !requests.isEmpty {
                    let asking = !asked
                    let result = try await Task.detached { try engine.match(requests, asking: asking) }.value
                    if stopAfterCurrent { return }
                    matches = result.songs
                    matchProblem = result.problem ?? ""
                }
                var remaining = matches.makeIterator()
                total = items.count
                for (index, item) in items.enumerated() {
                    if stopAfterCurrent { return }
                    current = index + 1
                    let query = item["query"] as? String ?? item["id"] as? String ?? ""
                    do {
                        status = "处理第 \(index + 1) / \(items.count) 首 · " + query
                        let key: String
                        if let id = item["id"] as? String {
                            key = id
                        } else {
                            guard let match = remaining.next() else { throw Failure("未找到音源") }
                            if let reason = match.failure { throw Failure(reason) }
                            let songs = match.songs
                            if match.certain && !alwaysConfirm {
                                key = songs[0].id
                            } else {
                                candidateTitle = query
                                status = matchProblem.isEmpty ? "选择音源" : "未经 Agent 核对 · " + matchProblem
                                let origin = Discovery.from(input)
                                if let cue = item["cue"] as? String {
                                    candidateOrigin = Favorite.cue(cue, from: origin).sources.first
                                } else {
                                    candidateOrigin = origin
                                }
                                let chosen: Selection = await withCheckedContinuation { continuation in
                                    pending = continuation
                                    choices = songs
                                }
                                switch chosen {
                                case .bookmark: bookmarked += 1; continue
                                case .skip: skipped += 1; continue
                                case .download(let song): key = song.id
                                }
                            }
                        }
                        let url = try await Task.detached {
                            try engine.archive(key, query: query, bilibili: original, discovery: item["discovery"] as? Object)
                        }.value
                        entries.removeAll { $0.file == url }
                        entries.insert(Entry(text: url.lastPathComponent, file: url, failed: false), at: 0)
                        saved += 1
                    } catch {
                        if stopAfterCurrent { return }
                        errors += 1
                        entries.insert(Entry(text: query + " · " + error.localizedDescription, file: nil, failed: true), at: 0)
                    }
                }
                status = (saved == 0 && bookmarked > 0 ? "" : "已下载 \(saved) 首")
                    + (bookmarked > 0 ? (saved > 0 ? "  ·  " : "") + "已收藏 \(bookmarked) 首" : "")
                    + (skipped > 0 ? "  ·  跳过 \(skipped) 首" : "")
                    + (errors > 0 ? "  ·  失败 \(errors) 首" : "")
                if autoClear && !stopAfterCurrent && errors == 0 && skipped == 0 {
                    note = ""
                }
            } catch {
                if stopAfterCurrent { return }
                status = "解析失败"
                entries.insert(Entry(text: error.localizedDescription, file: nil, failed: true), at: 0)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var windowManager: WindowManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        windowManager?.setupMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowManager?.reopen()
        return true
    }

    func applicationDidResignActive(_ notification: Notification) {
        windowManager?.enforceAlwaysOnTop()
    }
}

#if !PANEL_TESTS
@main struct TrackCrateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var settings: AppSettings
    @StateObject private var downloader: Downloader
    @StateObject private var windowManager: WindowManager

    init() {
        let appSettings = AppSettings()
        let appDownloader = Downloader(settings: appSettings)
        let manager = WindowManager(settings: appSettings, downloader: appDownloader)
        _settings = StateObject(wrappedValue: appSettings)
        _downloader = StateObject(wrappedValue: appDownloader)
        _windowManager = StateObject(wrappedValue: manager)
        delegate.windowManager = manager
    }

    var body: some Scene {
        MenuBarExtra("TrackCrate", systemImage: "waveform") {
            Button("打开 TrackCrate") {
                windowManager.showMainWindow()
            }
            Button("智能找歌") {
                windowManager.openFinder()
            }
            Button("音乐收藏") {
                windowManager.openCollection()
            }
            Button("打开下载目录") {
                downloader.reveal()
            }
            Divider()
            Button(settings.windowMode == .notch ? "切换为页面悬浮" : "切换为顶部刘海吸顶") {
                settings.windowMode = settings.windowMode == .notch ? .floating : .notch
            }
            Button("设置…") {
                windowManager.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
            Divider()
            Button("退出") {
                NSApp.terminate(nil)
            }
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") {
                    windowManager.openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
#endif
