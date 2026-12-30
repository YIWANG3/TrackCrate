import SwiftUI
import AppKit
import Combine

/// One instance per transfer. A late update cannot affect the next song in the queue.
@MainActor final class DownloadProgress: ObservableObject {
    @Published var fraction: Double?
}

struct Entry: Identifiable {
    let id = UUID()
    let text: String
    let file: URL?
    let failed: Bool
}

/// A song that was searched for, with the versions found for it.
struct SongResult: Identifiable {
    let id = UUID()
    let query: String
    /// Best first.
    var songs: [Song]
    /// The version a batch download takes, nil when none of them fits.
    var pick: Song.ID?
    /// The agent chose the first version.
    var recommended = false
    /// The agent is sure about artist, title and version.
    var certain = false
    var failure: String?
    /// The query describes several songs instead of naming one.
    var browse: Bool?
    /// Where the user came across it, for the catalog and for track.json.
    var origin: Discovery?
    var discovery: Object?
    /// The song in the catalog that this search is for.
    var item: UUID?
    /// The version chosen here takes the place of the one that song has.
    var replacing = false
    /// The name the agent gave this song, and why it did.
    var title: String?
    var reason = ""

    var picked: Song? { songs.first { $0.id == pick } }
}

/// The panel's work: search first, let the user look, then download what they chose.
@MainActor final class Downloader: ObservableObject {
    let settings: AppSettings
    lazy var mcp = MCPService(self)
    lazy var browser = BrowserService(self)
    let collection: TrackCollection
    let player: Player
    @Published var tools = Tools()
    @Published private(set) var agents = [AgentInstallation]()
    @Published var backend = UserDefaults.standard.string(forKey: "provider") ?? "" {
        didSet {
            if backend != oldValue {
                if !working && !results.isEmpty { outdated = true }
                restartTagging()
                stopWebSearch()
                check = ""
                checkError = ""
            }
            UserDefaults.standard.set(backend, forKey: "provider")
        }
    }
    @Published var note = "" {
        didSet {
            if note.isEmpty { target = nil }
            if oldValue != note && !working { clear() }
        }
    }
    @Published var options = SearchOptions(sites: SearchOptions.sites(without: UserDefaults.standard.stringArray(forKey: "skippedSites") ?? [])) {
        didSet {
            if options != oldValue && !working && !results.isEmpty { outdated = true }
            guard options.sites != oldValue.sites else { return }
            // A site that is added later starts ticked.
            UserDefaults.standard.set(Site.searched.filter { !options.sites.contains($0) }.map(\.rawValue), forKey: "skippedSites")
        }
    }
    /// A song of the catalog that is looked for, until the user is done with it or starts over.
    struct Target: Equatable {
        let item: UUID
        let title: String
        /// The version found takes the place of the one it has.
        var replacing = false
    }
    @Published private(set) var target: Target?
    /// A screenshot is being read for the clues.
    @Published private(set) var reading = false { didSet { if oldValue && !reading { drainDownloads() } } }
    @Published private(set) var clueProblem = ""
    private var readingJob: Task<Void, Never>?
    /// The lines of a playlist that haven't been searched yet.
    @Published var playlist: [String] = []
    private var playlistInfo: TrackList?
    private var playlistName = ""
    /// Where the songs of a batch go besides the catalog.
    enum Destination: Equatable { case playlist(UUID), new(String) }
    @Published var destination: Destination?
    /// The playlist that was made for the songs on screen.
    private var ownList: UUID?
    /// The songs this list has put into each playlist, by line.
    private var filed: [UUID: [Int: UUID]] = [:]
    /// The results are the songs of a playlist, even when it has only one.
    private var fromList = false
    @Published private(set) var partTitle: String?
    /// The parts of videos among the results, once they have been read. Each is a recording of its own.
    @Published private(set) var parts = [Song.ID: [Song]]()
    /// The videos whose parts are shown below them.
    @Published private(set) var unfolded = Set<Song.ID>()
    /// The playlist that was made for the parts of a video.
    private var partLists = [Song.ID: UUID]()
    private var restoreResults: (() -> Void)?
    var selectionLimit: Int { partTitle == nil ? settings.maxBatchSize : results.count }
    var selectable: [Int] {
        if !isBatch { return Array(playlist.indices) }
        return results.indices.filter { results[$0].pick != nil && (partTitle == nil || !isHere($0)) }
    }
    private var watching = Set<AnyCancellable>()
    /// One result lists its versions, several are a batch with one version each.
    @Published var results: [SongResult] = []
    /// The results are songs the user didn't name. They are listened to and downloaded one by one,
    /// like the versions of a single song.
    @Published var offered = false
    /// The results are put away, and come back with one click instead of another search.
    @Published var folded = false
    /// The conditions have changed since these results were found.
    private var outdated = false
    /// What the button was last pressed for.
    private var searched = ""
    /// The chosen lines of `playlist`, or songs of a batch.
    @Published var selected = Set<Int>()
    @Published var status = ""
    @Published var working = false
    @Published var stopping = false
    @Published var entries: [Entry] = []
    private(set) var progress = DownloadProgress()
    @Published var active: Song.ID?
    /// The song of the catalog that is being downloaded.
    @Published private(set) var activeItem: UUID?
    @Published var failures: [Song.ID: String] = [:]
    /// Why a download that was started in the library window failed.
    @Published var fetchProblem = ""
    @Published var current = 0
    /// Songs this job has saved so far.
    private var finished = 0
    @Published var total = 0
    @Published var check = ""
    @Published var testing = false { didSet { if oldValue && !testing { drainDownloads() } } }
    @Published var checkError = ""
    @Published var collectionError = ""
    private let session: SiteSession
    private let readVideo: ((VideoSource) async throws -> VideoClues)?
    private let readList: (String, Engine) async throws -> TrackList
    private let resolveDouyin: (String) async throws -> URL
    private let followLink: (URL) async throws -> URL
    /// Versions of the one song on screen that the agent looks for on the web.
    struct WebSearch: Equatable {
        enum State: Equatable { case searching, found(Int), failed(String) }
        let sites: [Site]
        let phrase: String
        var state = State.searching
        var issues = [Site: Engine.WebMatches.Issue]()
        var counts = [Site: Int]()

        func label(_ site: Site) -> String {
            if let count = counts[site], count > 0 { return L("\(site.name) \(count) 个") }
            return "\(site.name) " + (issues[site]?.label ?? L("未返回链接"))
        }

        var canRetry: Bool { sites.contains { counts[$0, default: 0] == 0 } }

        mutating func complete(_ reply: Engine.WebMatches, showing songs: [Song]) {
            issues = reply.issues
            for site in sites { counts[site] = songs.count { $0.site == site } }
            let visible = counts.values.reduce(0, +)
            if visible == 0 && !issues.isEmpty {
                state = .failed(sites.map(label).joined(separator: " · "))
            } else {
                state = .found(visible)
            }
        }
    }
    @Published private(set) var webSearch: WebSearch?
    private var webJob: Task<Void, Never>?
    /// The songs an agent is finding tags for.
    @Published private(set) var tagging = Set<UUID>()
    /// Why there are no tags. They aren't asked for again by themselves then.
    @Published private(set) var tagProblem = ""
    private var tagJob: Task<Void, Never>?
    /// Songs whose tags the user wants to have found anew.
    private var toTag = Set<UUID>()
    /// How many songs are still tagged without being asked to, until the app is opened again.
    private var tagAllowance = 200
    /// Songs that are added one after the other share a request.
    var tagDelay = Duration.seconds(3)
    private var job: Task<Void, Never>?
    private var cancellation: JobCancellation?

    private var input: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// A link to a playlist on YouTube, which says exactly which videos are in it.
    var isPlaylistLink: Bool { Engine.playlistID(input) != nil }
    var isPlaylist: Bool { isPlaylistLink || Bili.id(input) != nil || Bili.timedRows(note).count >= 3 }
    var isBatch: Bool { !folded && (!offered && results.count > 1 || fromList && !results.isEmpty) }
    /// The button brings back what it has found for the same words and conditions.
    var reopens: Bool { folded && !outdated }
    struct Candidate: Identifiable {
        let song: Song
        /// Shown while the pointer rests on it.
        var hint: String
        var id: Song.ID { song.id }
    }
    /// The versions of the one song, or a version of each song the agent came up with.
    var candidates: [Candidate] {
        guard results.count > 1 else { return (results.first?.songs ?? []).map { Candidate(song: $0, hint: $0.title) } }
        var seen = Set<Song.ID>()
        return results.compactMap { result in
            guard let song = result.picked, seen.insert(song.id).inserted else { return nil }
            let unsure = result.recommended && !result.certain ? L("标题里没有找到这首歌名，先试听一下") : ""
            return Candidate(song: song, hint: [[result.query, result.reason].filter { !$0.isEmpty }.joined(separator: "："), unsure, song.title]
                .filter { !$0.isEmpty }.joined(separator: "\n"))
        }
    }
    /// What to look for on sites that are only searched in the browser.
    var webPhrase: String? {
        if results.count == 1 { return webSearch?.phrase ?? options.phrase(results[0].query) }
        return offered && canChooseAgent && !input.isEmpty && input.count <= 60 && !input.contains("\n") ? input : nil
    }
    var agentName: String { AgentClient.title(backend) }
    var manualAgent: Bool { AgentClient.isManual(backend) }
    var canSearchWeb: Bool { Subscription(rawValue: backend)?.supportsWeb == true }
    var agentTitle: String { backend.isEmpty ? L("选择 Agent") : agentName }

    var hasVideo: Bool { VideoSource(Discovery.from(note)) != nil || ShortLink.first(in: note).map(ShortLink.site) == .bilibili }
    /// The song isn't named, but there are hints: a moment in a video, or text about it.
    var hasClues: Bool {
        if !options.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard hasVideo else { return false }
        if !options.position.isEmpty || Discovery.from(note).flatMap({ Discovery.timestamp($0.caption) }) != nil { return true }
        // A comment pasted below a video belongs to that video. Leave lists of
        // links and full timestamped playlists on their dedicated paths.
        guard input.contains("\n"), ShortLink.only(input) == nil, Bili.timedRows(input).count < 3 else { return false }
        let text = SongClues(input)
        return !text.question.isEmpty || !text.evidence.isEmpty
    }
    /// Links and playlists are taken as they are, and what the agent has to work out can't be searched for.
    /// Otherwise the user can choose between a plain search and the agent.
    var canChooseAgent: Bool {
        options.references.isEmpty && !hasClues && !isPlaylist && note.range(of: "://") == nil
    }
    /// A link says where its video is, so there is no site to choose. Only a video on Bilibili is read for its songs first,
    /// which are then searched for.
    var choosesSites: Bool {
        if hasClues || !options.references.isEmpty { return true }
        return !isPlaylistLink && !namesVideos
    }
    /// Nothing but links, which are downloaded as they are.
    private var namesVideos: Bool {
        guard let links = ShortLink.only(note) else { return false }
        return links.count > 1 || (Video(links[0])?.site ?? ShortLink.site(of: links[0])) != .bilibili
    }
    /// The button asks the agent to find songs instead of searching for the words as they are.
    var asksAgent: Bool {
        if isBatch || !playlist.isEmpty { return false }
        if !options.references.isEmpty { return true }
        if hasClues || isPlaylist || ShortLink.only(note) != nil { return false }
        let unclear = Engine.plainQueries(note) == nil
        guard canChooseAgent else { return unclear }
        return !backend.isEmpty && (options.agent ?? (unclear && !input.isEmpty))
    }
    /// There is something to look for, or to choose from.
    var isReady: Bool {
        isBatch || !playlist.isEmpty || !input.isEmpty || !options.references.isEmpty || !options.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    /// Shared by the primary button and Return in the search editor.
    var canSubmit: Bool {
        guard !testing, !working, !reading, isReady else { return false }
        if !playlist.isEmpty || isBatch {
            return tools.missing.isEmpty && !selected.isEmpty && selected.count <= selectionLimit
        }
        return tools.missing.isEmpty || isPlaylist && !hasClues && options.references.isEmpty
    }

    var submitsDownload: Bool {
        isBatch || (playlist.isEmpty && !asksAgent && !hasClues && !isPlaylistLink && namesVideos)
    }

    var action: String {
        if partTitle != nil && !selected.isEmpty && selected.count == selectable.count { return L("全部下载") }
        if isBatch { return selected.isEmpty ? L("下载") : L("下载 \(selected.count) 首") }
        if !playlist.isEmpty { return L("搜索 \(selected.count) 首") }
        if asksAgent { return L("请 \(agentName) 找歌") }
        if hasClues { return L("按线索找歌") }
        if isPlaylistLink { return L("读取歌单") }
        // A link already names one recording.
        return namesVideos ? L("下载") : L("搜索")
    }

    init(settings: AppSettings, collection: TrackCollection? = nil,
         player: Player? = nil, session: SiteSession = SiteSession(),
         readVideo: ((VideoSource) async throws -> VideoClues)? = nil,
         readList: @escaping (String, Engine) async throws -> TrackList = { try await Bili.fetch($0, engine: $1) },
         douyinFile: @escaping (String) async throws -> URL = { try await DouyinPage.file($0) },
         followLink: @escaping (URL) async throws -> URL = ShortLink.resolve) {
        self.settings = settings
        self.session = session
        self.readList = readList
        self.resolveDouyin = douyinFile
        self.followLink = followLink
        self.readVideo = readVideo
        self.collection = collection ?? TrackCollection()
        self.player = player ?? Player()
        self.player.resolve = { [weak self] video in
            guard let self else { throw CancellationError() }
            if video.site == .douyin { return [Engine.request(try await self.douyinFile(video.id), from: video)] }
            return try await self.aside { try $0.streams(video) }
        }
        self.player.convert = { [weak self] file in try? await self?.aside { try $0.playable(file) } }
        self.collection.$items.dropFirst().sink { [weak self] items in
            guard let self, self.player.tune != nil else { return }
            let known = Set(items.map(\.id)), before = self.collection
            self.player.update { tune in
                guard let song = tune.song, !known.contains(song) else { return tune }
                // Two songs may have become one, which has got the file now. Another one that had it all along doesn't take its place.
                guard case .file(let file) = tune.source, let owner = items.first(where: { $0.files?.contains(file) == true }),
                      before.song(owner.id)?.files?.contains(file) != true else { return nil }
                var now = tune
                now.song = owner.id
                return now
            }
        }.store(in: &watching)
        self.collection.$playlists.sink { [weak self] lists in
            if case .playlist(let id) = self?.destination, !lists.contains(where: { $0.id == id }) { self?.destination = nil }
        }.store(in: &watching)
        self.collection.$items.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.tagSoon() }.store(in: &watching)
        settings.$autoTags.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.restartTagging() }.store(in: &watching)
        refresh()
    }

    /// MCP searches share platform caches and cooldowns but never recurse into a selected agent.
    func searchMusic(_ query: String, sites: Set<Site>, limit: Int, stop: JobCancellation) async throws -> SongMatch {
        var config = settings.engineConfig
        config.sites = sites
        let engine = Engine(cancellation: stop, tools: tools, backend: "", root: collection.folder,
                            config: config, session: session, report: { _ in })
        return try await Self.inBackground { try engine.find([(query, nil)], limit: limit)[0] }
    }

    /// Work for the player, which goes on beside a search or a download.
    private func aside<T: Sendable>(_ work: @escaping (Engine) throws -> T) async throws -> T {
        let engine = Engine(tools: tools, backend: "", root: collection.folder, config: settings.engineConfig, session: session, report: { _ in })
        let stop = engine.cancellation
        return try await withTaskCancellationHandler {
            try await Task.detached { try work(engine) }.value
        } onCancel: { stop.cancel() }
    }

    // MARK: Listening

    private func douyinFile(_ id: String) async throws -> URL {
        do { return try await resolveDouyin(id) }
        catch DouyinPage.ResolveError.noSource {
            try Task.checkCancellation()
            return try await aside { try $0.publicDouyinFile(id) }
        }
    }

    /// A version that was found. It is played from the disk when it is there, otherwise from its site.
    func tune(_ song: Song) -> Tune {
        let file = collection.download(of: song.link)
        return Tune(source: file.map(Tune.Source.file) ?? .video(song.video), title: song.title, artist: song.channel, seconds: song.duration, picture: song.picture ?? song.video.picture, song: collection.item(for: file)?.id)
    }

    /// A song of the catalog, nil when there is no file to play.
    func tune(_ item: Favorite) -> Tune? {
        guard let file = collection.audio(item) else { return nil }
        return Tune(source: .file(file), title: item.title, artist: item.artist, seconds: collection.local[file]?.seconds, picture: collection.picture(item), song: item.id)
    }

    /// A version may have been downloaded while it was being listened to. A video sounds when one of its parts does.
    func sound(_ song: Song) -> Player.State {
        if let parts = parts[song.id] { return parts.lazy.map(sound).first { $0 != .idle } ?? .idle }
        let streamed = player.state(of: .video(song.video))
        return streamed == .idle ? player.state(of: collection.download(of: song.link).map(Tune.Source.file)) : streamed
    }

    func listen(_ song: Song) {
        guard sound(song) == .idle else { return player.toggle() }
        if let first = parts[song.id]?.first {
            unfolded.insert(song.id)
            return player.toggle(tune(first))
        }
        withParts(of: song, found: { self.listen(song) }) { self.player.toggle(self.tune(song)) }
    }

    /// Play a song of the catalog. The other songs of the list it was chosen from follow.
    func play(_ item: Favorite, in list: [Favorite]) {
        if let tune = tune(item) { player.toggle(tune, in: list.compactMap(self.tune)) }
    }

    func refresh() {
        tools = Tools()
        agents = tools.detectAgents()
        // A new installation or a missing client must never route a request to someone else.
        if !backend.isEmpty && !manualAgent && !agents.contains(where: { $0.id == backend && $0.automatic }) {
            backend = ""
        }
        check = ""
        checkError = ""
    }

    /// Start over with another song.
    func forget() {
        options.forgetSong()
        target = nil
        readingJob?.cancel()
        reading = false
        clueProblem = ""
    }

    /// The song of the catalog has its file. What is typed next is about any song again.
    /// Another version from these results takes the place of that one, another guess is a song of its own.
    private func settleTarget(as name: String) {
        // The conditions were about that song. The name that was found says more than the link of its video.
        options.forgetSong()
        if hasVideo, !results.isEmpty { note = name }
        if results.count > 1 { return dropTarget() }
        target = nil
        for index in results.indices where results[index].item != nil { results[index].replacing = true }
    }

    /// Look for any song again. What is found becomes a song of its own.
    func dropTarget() {
        target = nil
        for index in results.indices {
            results[index].item = nil
            results[index].replacing = false
        }
    }

    /// Songs of one catalog mean nothing in another.
    func catalogChanged() {
        options.references = []
        target = nil
        destination = nil
        startFiling()
        fetchProblem = ""
        player.stop()
        if partTitle != nil || results.contains(where: { $0.item != nil }) { clear() }
    }

    /// Nothing of the list on screen is in a playlist yet.
    private func startFiling() {
        ownList = nil
        filed = [:]
    }

    func removeImage() {
        options.evidence = ""
        clueProblem = ""
        clear()
    }

    /// Keep the locally recognized text separate from the main editor. A screenshot
    /// of URLs or a list must never start a direct download or become a batch.
    func readClues(_ text: @escaping () async throws -> String) {
        readingJob?.cancel()
        reading = true
        clueProblem = ""
        readingJob = Task {
            var found = "", problem = L("这张截图里没有读到文字。")
            do { found = try await text() } catch { problem = error.localizedDescription }
            guard !Task.isCancelled else { return }
            found = found.trimmingCharacters(in: .whitespacesAndNewlines)
            if found.isEmpty {
                clueProblem = problem
            } else {
                clear()
                // Words that have been searched for already were about another song. A link or a song of the catalog
                // is what the picture is about.
                if input == searched && target == nil && !hasVideo && note.range(of: "://") == nil { note = "" }
                options.evidence = found
            }
            reading = false
        }
    }

    func clear() {
        partTitle = nil
        parts = [:]
        unfolded = []
        restoreResults = nil
        stopWebSearch()
        playlist = []
        results = []
        selected = []
        entries = []
        failures = [:]
        status = ""
        destination = nil
        startFiling()
        fromList = false
        offered = false
        folded = false
        outdated = false
        playlistInfo = nil
        playlistName = ""
    }

    func reveal() {
        do {
            try fm.createDirectory(at: collection.folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(collection.folder)
        } catch { status = error.localizedDescription }
    }

    // MARK: Jobs

    /// Work beside the panel's own job is `quiet`, the status line belongs to that job.
    private func engine(quiet: Bool = false) -> Engine {
        var config = settings.engineConfig
        config.sites = options.sites
        if manualAgent { config.handoff = Handoff.ask }
        if options.short { config.longest = SearchOptions.longest }
        return Engine(tools: tools, backend: backend, root: collection.folder, config: config, session: session, pictureReady: { [weak collection] file in
            DispatchQueue.main.async { collection?.coverArrived(for: file) }
        }) { message in
            DispatchQueue.main.async {
                if !quiet && self.working && !self.stopping { self.status = message }
            }
        }
    }

    func test() {
        guard !testing, !working, !backend.isEmpty, !manualAgent else { return }
        checkError = ""
        let engine = engine()
        testing = true
        check = L("检查中…")
        Task {
            do {
                let result = try await Task.detached { try engine.subscriptionStatus() }.value
                if backend == engine.backend { check = result }
            } catch {
                if backend == engine.backend {
                    check = L("检查失败")
                    checkError = error.localizedDescription
                }
            }
            testing = false
        }
    }

    /// Works off the main thread. What it reports is shown before this returns, so that a late report
    /// can't replace the status of the next step.
    static func inBackground<T>(_ work: @escaping () throws -> T) async throws -> T {
        let result = await Task.detached { Result { try work() } }.value
        await reported()
        return try result.get()
    }

    private static func reported() async {
        await withCheckedContinuation { next in DispatchQueue.main.async { next.resume() } }
    }

    private func run(_ message: String, then next: (() -> Void)? = nil, _ body: @escaping (Engine) async throws -> Void) {
        guard !working && !testing else { return }
        let engine = engine()
        entries = []
        fetchProblem = ""
        finished = 0
        current = 0
        total = 0
        working = true
        status = message
        cancellation = engine.cancellation
        job = Task {
            var done = false
            do {
                try await body(engine)
                done = !stopping
            } catch {
                if !stopping {
                    // A list on screen has no room for a banner, so its status line says what went wrong.
                    status = results.isEmpty && playlist.isEmpty ? L("没有完成") : error.localizedDescription
                    entries = [Entry(text: error.localizedDescription, file: nil, failed: true)]
                }
            }
            if stopping { status = [L("已停止"), saved(finished)].filter { !$0.isEmpty }.joined(separator: " · ") }
            job = nil
            cancellation = nil
            active = nil
            activeItem = nil
            stopping = false
            working = false
            if done { next?() }
            drainDownloads()
            tagSoon()
        }
    }

    /// Put the videos' own addresses in place of the links an app made for sharing, then go on.
    /// Several links are downloaded as they are, so each has to lead to a whole video then.
    private func openShortLinks(downloading: Bool = false, then next: @escaping () -> Void) {
        let several = downloading && (ShortLink.only(note)?.count ?? 0) > 1
        run(L("正在打开链接…"), then: next) { engine in
            var text = ShortLink.bare(self.note)
            while let link = ShortLink.links(in: text).first(where: { ShortLink.isShort($0.url) }) {
                let place = try await self.followLink(link.url)
                try engine.cancellation.check()
                guard !ShortLink.isShort(place) else { throw Failure(L("打不开这个短链接")) }
                text.replaceSubrange(link.range, with: place.absoluteString)
            }
            if several && Engine.links(text) == nil { throw Failure(L("其中一条是长视频里的一段，请把它单独拿出来搜索")) }
            self.note = text
            self.status = ""
        }
    }

    func stop() {
        guard working else { return }
        cancellation?.cancel()
        job?.cancel()
        stopping = true
        status = L("正在停止…")
    }

    // MARK: Search

    /// The panel's one button. What it does is what `action` says, unless it `reopens` the results.
    func submit() {
        guard isReady, !working, !testing, !reading else { return }
        if reopens { return folded = false }
        searched = input
        if folded { clear() }
        if isBatch {
            let jobs = selected.sorted().compactMap { index in results[index].picked.map { Download($0, for: results[index]) } }
            if partTitle != nil { downloadGroup(jobs[...]) }
            else { download(jobs, filing: true) }
        } else if !playlist.isEmpty {
            let requests = selected.sorted().map { request(for: playlist[$0]) }
            run(L("正在搜索…")) { try await self.search(requests, with: $0) }
        } else if ShortLink.first(in: note) != nil {
            openShortLinks(downloading: true) { [weak self] in self?.submit() }
        } else if !options.references.isEmpty {
            let references = options.references.map(\.display).joined(separator: "\n")
            var clues: Object = ["references": references]
            if !options.evidence.isEmpty { clues["evidence"] = SongClues.sanitized(options.evidence, limit: 1500) }
            clear()
            target = nil
            find(input, clues: clues)
        } else if hasClues {
            clear()
            identify()
        } else if let videos = Engine.links(note) {
            let song = videos.count == 1 ? target : nil
            download(videos.map { Download($0, query: song?.title ?? $0.id, item: song?.item, replacing: song?.replacing ?? false) })
        } else if isPlaylist {
            target = nil
            readPlaylist()
        } else {
            // The conditions may have changed since these results were found.
            clear()
            find(input)
        }
    }

    /// Search for the words as they are, or for what the agent makes of them.
    private func find(_ text: String, clues: Object = [:]) {
        // Without an agent even unclear text can only be searched for as it is.
        let agent = !canChooseAgent ? nil : backend.isEmpty ? false : options.agent
        run(L("正在搜索…")) { try await self.find(text, asking: agent, clues: clues, origin: self.target == nil ? Discovery.from(text) : nil, with: $0) }
    }

    private func find(_ text: String, asking: Bool?, clues: Object = [:], guessing: Bool = false, origin: Discovery?, with engine: Engine) async throws {
        let target = target
        let reading = try await Self.inBackground { try engine.interpret(text, asking: asking, clues: clues) }
        // A song that others should be like is none of them, whatever the reply says.
        let known = options.references.map { RecordingRanker.baseTitle($0.title) }
        let requests = reading.songs.filter { song in !known.contains { $0 == RecordingRanker.baseTitle(song.title ?? "") } }.map { song in
            SongResult(query: song.query, songs: [], browse: song.browse, origin: origin, item: target?.item, replacing: target?.replacing ?? false,
                       title: song.title, reason: song.reason)
        }
        try await search(requests, spent: reading.asked ? Engine.requestSpent : options.agent == false ? L("按你的选择直接搜索") : nil,
                         offering: reading.suggested || guessing || target != nil, with: engine)
        guard reading.asked else { return }
        if offered {
            let missing = results.filter { $0.picked == nil }.map(\.query)
            status = "\(agentName) " + (reading.suggested ? L("推荐了 \(candidates.count) 首") : L("列出了 \(candidates.count) 首可能的歌"))
                + (missing.isEmpty ? "" : L(" · 没搜到 ") + missing.joined(separator: "、"))
        } else if isBatch {
            let unsure = results.count { $0.pick != nil && !$0.certain }
            status = L("\(agentName) 列出了 \(results.count) 首") + (unsure > 0 ? L(" · \(unsure) 首待确认") : "")
        } else if let song = results.first, song.title != nil {
            status = [L("\(agentName) 认为是「\(song.query)」"), song.reason].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    /// Find the song that is heard at some point of a video, or that is written about in the clues.
    /// What a playlist or the video's own text already says needs no agent.
    private func identify() {
        var clues = SongClues(input)
        // Without a video the field for the time isn't there, whatever was typed in it before.
        if hasVideo && !options.position.isEmpty { clues.position = options.position }
        clues.evidence = [clues.evidence, options.evidence].filter { !$0.isEmpty }.joined(separator: "\n")
        run(L("正在核对线索…")) { [clues] engine in
            var clues = clues
            if let problem = clues.problem { throw Failure(problem) }
            if clues.named == nil, let source = clues.videoSource {
                self.status = L("正在读取视频的公开文字…")
                do {
                    if let read = self.readVideo { clues.video = try await read(source) }
                    else { clues.video = try await source.read(engine: engine, at: clues.seconds) }
                } catch {
                    try engine.cancellation.check()
                    if clues.evidence.isEmpty && clues.question.isEmpty { throw Failure(L("读取失败，\(error.localizedDescription) 可以在输入框粘贴歌单或评论。")) }
                }
                try engine.cancellation.check()
            }
            if let problem = clues.problem { throw Failure(problem) }
            // The catalog already knows where this song came from.
            let target = self.target, origin = target == nil ? clues.origin : nil
            if let song = clues.named {
                try await self.search([SongResult(query: song, songs: [], browse: false, origin: origin, item: target?.item,
                                                  replacing: target?.replacing ?? false)], with: engine)
                let time = clues.activeCue == nil ? nil : clues.seconds.map { L("视频 \(Discovery.clock($0)) 处") }
                self.status = L("\(time ?? L("线索里"))是「\(song)」 · \(self.results[0].songs.count) 个版本")
                return
            }
            let payload: Object = ["videoPosition": clues.seconds.map(Discovery.clock) ?? "", "evidence": clues.matchedExcerpt]
            try await self.find(clues.question, asking: true, clues: payload, guessing: true, origin: origin, with: engine)
        }
    }

    private func request(for row: String) -> SongResult {
        SongResult(query: Bili.query(row), songs: [], browse: false, origin: Favorite.cue(row, from: Discovery.from(note)).sources.first,
                   discovery: TrackMetadata.discovery(row: row, source: playlistInfo?.source ?? L("歌单"), video: Bili.id(input),
                                                      title: playlistInfo?.videoTitle))
    }

    /// Read once before auditioning or saving a search hit. The subsequent
    /// streams/audio request reuses this same public metadata.
    /// While something else is going on the list stays as it is. A single recording plays or waits in the queue,
    /// and a multipart upload says itself that it has to be opened first.
    private func withRecording(_ video: Video, preferred: Int? = nil, expanded: (() -> Void)? = nil, single: @escaping () -> Void) {
        lookForParts(of: video, show: { try self.showParts($0, title: $1, preferred: preferred) }, found: expanded, single: single)
    }

    /// The same for a row of the results. The parts appear below it, and everything else stays where it is.
    private func withParts(of song: Song, found: (() -> Void)? = nil, single: @escaping () -> Void) {
        guard parts[song.id] == nil else {
            unfolded.insert(song.id)
            return
        }
        lookForParts(of: song.video, show: { parts, _ in
            self.parts[song.id] = parts.map { part in
                var part = part
                part.picture = song.picture ?? part.picture
                return part
            }
            self.unfolded.insert(song.id)
        }, found: found, single: single)
    }

    private func lookForParts(of video: Video, show: @escaping ([Song], String?) throws -> Void, found: (() -> Void)?, single: @escaping () -> Void) {
        guard video.site == .bilibili, video.part == nil, collection.download(of: video.link) == nil, !working, !testing else {
            return single()
        }
        let previous = status
        var opened = false
        run(L("正在读取分 P…"), then: {
            if opened { found?() }
            else { self.status = previous; single() }
        }) { engine in
            let view = try await Bili.read(.info, video.id, engine: engine)
            try engine.cancellation.check()
            let parts = try Bili.parts(view, video.id)
            if !parts.isEmpty {
                self.status = previous
                try show(parts, view["title"] as? String)
                opened = true
            }
        }
    }

    /// Show or hide the parts of a video that have been read.
    func fold(_ song: Song) {
        if unfolded.remove(song.id) == nil, parts[song.id] != nil { unfolded.insert(song.id) }
    }

    func showParts(_ parts: [Song], title: String?, preferred: Int? = nil) throws {
        guard !parts.isEmpty, preferred == nil || parts.contains(where: { $0.video.part == preferred }) else {
            throw Failure(L("没有这个分 P"))
        }
        if !results.isEmpty {
            let previousWeb = webJob == nil ? webSearch : nil
            restoreResults = { [weak self, results, selected, status, fromList, offered, outdated, playlist, playlistInfo, playlistName,
                                destination, ownList, filed, target, failures, known = self.parts, unfolded] in
                guard let self else { return }
                self.results = results
                self.selected = selected
                self.status = status
                self.fromList = fromList
                self.offered = offered
                self.outdated = outdated
                self.playlist = playlist
                self.playlistInfo = playlistInfo
                self.playlistName = playlistName
                self.destination = destination
                self.ownList = ownList
                self.filed = filed
                self.target = target
                self.failures = failures
                self.parts = known
                self.unfolded = unfolded
                self.webSearch = previousWeb
            }
        }
        stopWebSearch()
        target = nil
        playlist = []
        playlistInfo = nil
        failures = [:]
        startFiling()
        playlistName = Engine.oneLine(title ?? "")
        partTitle = playlistName.isEmpty ? L("B 站分 P") : playlistName
        destination = .new(suggestedName)
        fromList = true
        offered = false
        folded = false
        outdated = false
        results = parts.map { SongResult(query: $0.title, songs: [$0], pick: $0.id, certain: true) }
        selected = Set(selectable.filter { preferred == nil || parts[$0].video.part == preferred })
        status = L("B 站 · \(parts.count) 首")
    }

    func backFromParts() {
        guard !working, partTitle != nil else { return }
        let restore = restoreResults
        clear()
        restore?()
    }

    /// Text on screen is recognized roughly, so those lines wait for a look before they are searched.
    func readPlaylist(frames: Bool = false) {
        stopWebSearch()
        folded = false
        outdated = false
        let text = input, limit = settings.maxBatchSize
        if let id = Engine.playlistID(text) {
            return run(L("正在读取歌单…")) { engine in
                let list = try await Self.inBackground { try engine.playlist(id) }
                try engine.cancellation.check()
                self.playlistName = list.title
                self.destination = .new(self.suggestedName)
                self.fromList = true
                self.offered = false
                self.results = list.songs.map { SongResult(query: $0.title, songs: [$0], pick: $0.id, certain: true) }
                self.startFiling()
                self.selected = Set(self.results.indices.filter { !self.isHere($0) }.prefix(limit))
                self.status = [list.title.isEmpty ? "" : "「\(list.title)」", L("\(list.songs.count) 首"), list.songs.count > limit ? L("一次最多下载 \(limit) 首") : ""]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
            }
        }
        run(L("正在读取歌单…")) { engine in
            let list: TrackList
            let pasted = Bili.timedRows(text)
            if frames, let bv = Bili.id(text) {
                list = try await Self.inBackground { try engine.frameTracks(bv) }
            } else if pasted.count >= 3 {
                list = TrackList(source: L("粘贴的歌单"), rows: pasted)
            } else if let bv = Bili.id(text) {
                list = try await self.readList(bv, engine)
                await Self.reported()
            } else {
                throw Failure(L("未识别到 BV 号"))
            }
            try engine.cancellation.check()
            if !list.parts.isEmpty {
                try self.showParts(list.parts, title: list.videoTitle, preferred: Discovery.from(text)?.link.flatMap(Video.init)?.part)
                return
            }
            self.results = []
            self.fromList = false
            self.offered = false
            self.startFiling()
            self.playlistInfo = list
            self.playlist = list.rows
            self.selected = Set(list.rows.indices.prefix(limit))
            if list.rows.isEmpty, !frames {
                guard let video = list.video else { throw Failure(list.problem ?? L("没有读出歌名")) }
                self.results = [SongResult(query: list.videoTitle ?? video.title, songs: [video], browse: false)]
                let missing = self.tools.missing(for: .bilibili)
                self.status = missing.isEmpty ? L("没有读出歌名，可以直接下载这个视频的声音")
                    : L("没有读出歌名，可以先记下。下载需要 ") + missing.joined(separator: "、")
                return
            }
            guard !frames, list.rows.count <= limit, self.tools.missing.isEmpty else {
                self.status = L("\(list.source) · \(list.rows.count) 首") + (list.rows.count > limit ? L("，一次最多选 \(limit) 首") : "")
                return
            }
            try await self.search(list.rows.map(self.request), spent: list.spent, about: list.video, with: engine)
        }
    }

    /// `spent` says why the agent isn't asked about a batch, usually because it already read the list.
    /// A `video` that is about the one song is a version of it too, whatever else is found.
    /// `offering` songs the user didn't name leaves the choice to them.
    private func search(_ requests: [SongResult], spent: String? = nil, about video: Song? = nil, offering: Bool = false, with engine: Engine) async throws {
        guard !requests.isEmpty else { throw Failure(L("没有识别出歌曲，请补充歌名或歌手")) }
        guard requests.count <= settings.maxBatchSize else { throw Failure(L("一次最多 \(settings.maxBatchSize) 首，请分批添加")) }
        stopWebSearch()
        let options = options, open = options.sites.count { $0.isOpen }, web = requests.count == 1 ? webSites : []
        let own = requests.count == 1 ? video.flatMap { !options.short || ($0.duration ?? 0) <= SearchOptions.longest ? $0 : nil } : nil
        if open == 0 && web.isEmpty && own == nil {
            throw Failure(requests.count > 1 ? L("一次找多首时在 YouTube 和 B 站里搜，请在来源里至少勾上一个") : L("抖音需要网页搜索，请先安装并登录支持网页搜索的 Agent，或勾上别的来源"))
        }
        let songs = requests.map { (query: options.phrase($0.query), browse: $0.browse) }
        // A partially rendered batch is not a selection. Stopping a search
        // restores the chosen playlist lines so a retry never changes them.
        let before = (results, selected, failures)
        offered = offering && requests.count > 1
        var finished = false
        defer {
            if !finished && (requests.count > 1 || !playlist.isEmpty) {
                (results, selected, failures) = before
            }
        }
        let progress: Engine.SearchProgress = { [weak self] index, found, waiting in
            DispatchQueue.main.async {
                guard let self, self.working, !self.stopping, self.cancellation === engine.cancellation else { return }
                if self.results.first?.id != requests.first?.id {
                    self.results = requests
                    self.selected = []
                    self.failures = [:]
                }
                var versions = options.ordered(found, for: requests[index].query)
                if let own { versions = [own] + versions.filter { $0.id != own.id } }
                self.results[index].songs = versions
                if requests.count == 1 {
                    self.status = L("\(versions.count) 个版本 · 正在搜索 ") + waiting.map(\.name).joined(separator: "、")
                } else {
                    self.results[index].pick = versions.first?.id
                    self.status = L("正在搜索 · \(self.results.count { !$0.songs.isEmpty }) / \(requests.count) 首已有结果")
                }
            }
        }
        // The user compares the versions of a single song. A batch needs a choice made for each one.
        let reply: (songs: [SongMatch], problem: String?) = try await Self.inBackground {
            songs.count == 1 ? (try engine.find(songs, limit: open > 1 ? 12 : 8, progress: progress), nil) : try engine.match(songs, asking: spent == nil, progress: progress)
        }
        try engine.cancellation.check()
        if web.isEmpty, own == nil, let reason = reply.songs.first?.failure, reply.songs.allSatisfy({ $0.failure != nil }) { throw Failure(reason) }
        finished = true
        failures = [:]
        outdated = false
        results = zip(requests, reply.songs).map { request, match in
            var result = request
            result.songs = match.checked ? match.songs : options.ordered(match.songs, for: request.query)
            result.recommended = match.checked
            result.certain = match.certain
            result.failure = match.failure
            // Without the agent YouTube's first result stands in. When the agent found none that fits, nothing does.
            if match.checked || reply.problem != nil { result.pick = result.songs.first?.id }
            // The agent has only named this song. A video that doesn't mention the name may be about another one.
            if let title = request.title.map(RecordingRanker.baseTitle), requests.count > 1, !result.songs.isEmpty {
                let named = result.songs.first { RecordingRanker.normalized($0.title).contains(title) }
                result.pick = named?.id ?? result.pick
                result.recommended = true
                result.certain = named != nil
            }
            return result
        }
        playlist = []
        // The lines are the ones that were ticked before.
        filed = [:]
        selected = Set(offered ? [] : results.indices.filter { results[$0].picked != nil && !isHere($0) })
        if results.count == 1 {
            let missed = results[0].songs.isEmpty && own == nil ? results[0].failure.map { [$0] } ?? [] : reply.songs[0].missed
            if let own { results[0].songs = [own] + results[0].songs.filter { $0.id != own.id } }
            status = ([results[0].songs.isEmpty && !missed.isEmpty ? "" : L("\(results[0].songs.count) 个版本")] + missed).filter { !$0.isEmpty }.joined(separator: " · ")
            if own != nil { status = L("\(results[0].songs.count) 个版本 · 第一个是链接里的视频") + missed.map { " · " + $0 }.joined() }
            if own != nil && hasNoSite { status += L(" · 没有勾选能搜的来源") }
            if results[0].songs.isEmpty && missed.isEmpty { status = web.isEmpty ? Self.nothing : waiting }
            searchWeb()
        } else if let problem = reply.problem {
            status = L("未经 Agent 核对 · ") + (spent ?? problem)
        } else {
            let chosen = results.filter { $0.pick != nil }, unsure = chosen.count { !$0.certain }
            status = chosen.isEmpty ? L("没有找到合适的版本，可以逐首换版本")
                : L("已为 \(chosen.count == results.count ? "" : "\(chosen.count) / ")\(results.count) 首选好版本") + (unsure > 0 ? L(" · \(unsure) 首待确认") : "")
        }
        if results.count > 1, let missed = reply.songs.compactMap(\.missed.first).first { status += " · " + missed }
    }

    // MARK: Search on the web

    /// Ticked sites that only the agent can search. It is asked about one song at a time.
    private var webSites: [Site] { !canSearchWeb ? [] : Site.searched.filter { !$0.isOpen && options.sites.contains($0) } }

    /// None of the ticked sites can be searched, for example because there is no agent any more.
    var hasNoSite: Bool { webSites.isEmpty && !options.sites.contains(where: \.isOpen) }
    /// What the status line says while there is no version yet, and when the search has ended without one.
    private var waiting: String { L("由 \(agentName) 上网找") }
    private static var nothing: String { L("暂无可用版本") }

    /// Let the agent look for more versions of the one song on screen, which can be used in the meantime.
    func searchWeb() {
        stopWebSearch()
        let sites = webSites
        guard results.count == 1, let result = results.first, !sites.isEmpty else { return }
        // Web search is automatic for the selected sources, regardless of the supported provider.
        let engine = engine(quiet: true)
        let wanted = options.phrase(result.query), stop = engine.cancellation, options = options, waiting = waiting
        if !working && status == Self.nothing { status = waiting }
        let search = WebSearch(sites: sites, phrase: wanted)
        webSearch = search
        webJob = Task { [engine] in
            var report = search
            do {
                let found = try await withTaskCancellationHandler {
                    try await Self.inBackground { try engine.searchWeb(wanted, sites: sites) }
                } onCancel: { stop.cancel() }
                guard !Task.isCancelled, results.count == 1, results[0].id == result.id else { return }
                let known = results[0].songs.count
                var seen = Set(results[0].songs.map(\.id))
                let new = options.ordered(found.songs, for: result.query).filter { seen.insert($0.id).inserted }
                results[0].songs += new
                report.complete(found, showing: results[0].songs)
                let count = L("\(known + new.count) 个版本")
                if working {} else if known > 0 { status = status.replacingOccurrences(of: L("\(known) 个版本"), with: count) }
                // Why a site didn't answer, or which song the agent took it for, is still worth knowing.
                else if !new.isEmpty { status = [waiting, ""].contains(status) ? count : count + " · " + status }
                else if status == waiting { status = Self.nothing }
            } catch { report.state = .failed(error.localizedDescription) }
            guard !Task.isCancelled, results.count == 1, results[0].id == result.id else { return }
            if case .failed = report.state, status == waiting, !working { status = Self.nothing }
            webSearch = report
        }
    }

    /// The user doesn't want to wait. Without other versions there is nothing left to show.
    func giveUpWebSearch() {
        stopWebSearch()
        guard results.count == 1, results[0].songs.isEmpty else { return }
        // A download from the library may be going on, and the status line is about that.
        let going = working ? status : L("已停止")
        clear()
        status = going
    }

    // MARK: Tags

    var canTag: Bool { !backend.isEmpty && !manualAgent && collection.isWritable }

    /// The songs of the next request: those the user asked about, then new ones.
    private var untagged: [Favorite] {
        guard canTag else { return [] }
        let wanted = collection.items.filter { toTag.contains($0.id) }
        guard settings.autoTags else { return Array(wanted.prefix(Engine.tagBatch)) }
        let new = collection.items.lazy.filter { (!$0.tagged || $0.artist.isEmpty && !$0.credited) && !$0.isUntitled && !self.toTag.contains($0.id) }.prefix(max(0, min(tagAllowance, Engine.tagBatch)))
        return Array((wanted + new).prefix(Engine.tagBatch))
    }

    private func tagSoon(after delay: Duration? = nil) {
        guard tagJob == nil, tagProblem.isEmpty, !working, !untagged.isEmpty else { return }
        let delay = delay ?? tagDelay
        tagJob = Task {
            try? await Task.sleep(for: delay)
            // A download brings more songs. This goes on when it is over.
            while !Task.isCancelled, !working, await findTags(for: untagged) { }
            if !Task.isCancelled { tagJob = nil }
        }
    }

    /// Whether there may be more to do.
    private func findTags(for songs: [Favorite]) async -> Bool {
        guard !songs.isEmpty else { return false }
        let ids = songs.map(\.id), place = collection.file, engine = engine(quiet: true), stop = engine.cancellation
        let rows = songs.map { song in
            let file = collection.audio(song)
            return Engine.Named(title: song.title, artist: song.artist, album: song.album,
                                channel: song.artist.isEmpty ? file.flatMap(LocalTrack.channel) ?? "" : "", genres: file.flatMap { collection.local[$0]?.genres } ?? [])
        }
        let known = TagWords.concepts.map(\.name), own = collection.tagsInUse.prefix(60).map(\.name).filter { TagWords.concept($0) == nil }
        tagging = Set(ids)
        defer { if !Task.isCancelled { tagging = [] } }
        do {
            let found = try await withTaskCancellationHandler {
                try await Self.inBackground { try engine.facts(about: rows, known: known + own) }
            } onCancel: { stop.cancel() }
            guard !Task.isCancelled else { return false }
            let anew = toTag.intersection(ids)
            tagAllowance -= ids.count - anew.count
            toTag.subtract(ids)
            guard collection.file == place else { return true }
            try collection.describe(Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, found[$0] ?? SongFacts()) }), anew: anew)
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            toTag = []
            tagProblem = error.localizedDescription
            return false
        }
    }

    /// Ask for the tags of these songs, whether they have any or not.
    func findTags(of ids: [UUID]) {
        toTag.formUnion(ids)
        tagProblem = ""
        tagSoon(after: .zero)
    }

    /// Another agent, or the user has changed their mind.
    private func restartTagging() {
        tagJob?.cancel()
        tagJob = nil
        tagging = []
        toTag = []
        tagProblem = ""
        tagSoon()
    }

    /// Leave out a site or take it back, but keep one that can be searched here.
    func toggle(_ site: Site) {
        options.toggle(site, usable: Set(Site.searched.filter { $0.isOpen || canSearchWeb }))
    }

    func stopWebSearch() {
        webJob?.cancel()
        webJob = nil
        webSearch = nil
    }

    /// Tick or untick a line of the playlist or a song of the batch.
    func toggle(_ index: Int) {
        if selected.remove(index) == nil && selected.count < selectionLimit && (partTitle == nil || !isHere(index)) { selected.insert(index) }
    }

    /// Take another version of a song in the batch. It may be one part of a video that was found.
    func choose(_ song: Song, at index: Int) {
        if !results[index].songs.contains(song) { results[index].songs.append(song) }
        results[index].pick = song.id
        if !selected.contains(index) { toggle(index) }
    }

    // MARK: Download

    struct Download {
        let video: Video
        let query: String
        var origin: Discovery?
        var discovery: Object?
        var sourceTitle: String?
        var item: UUID?
        var replacing = false

        init(_ video: Video, query: String, item: UUID? = nil, replacing: Bool = false) {
            self.video = video
            self.query = query
            self.item = item
            self.replacing = replacing
        }

        var key: String { video.key }

        init(_ song: Song, for result: SongResult) {
            self.init(song.video, query: result.query, item: result.item, replacing: result.replacing)
            origin = result.origin
            discovery = result.discovery
            if song.site == .douyin { sourceTitle = song.title }
        }
    }

    /// The result a song on screen belongs to. The same video may be among the versions of several.
    private func result(of song: Song) -> SongResult? {
        if let result = results.first(where: { $0.pick == song.id }) ?? results.first(where: { $0.songs.contains(song) }) { return result }
        guard song.video.part != nil, var result = results.first(where: { $0.songs.contains { parts[$0.id]?.contains(song) == true } }) else { return nil }
        // The search was for something else than this part, unless it was for a song of the catalog.
        if result.item == nil { result = SongResult(query: song.title, songs: [song], origin: result.origin, discovery: result.discovery) }
        return result
    }

    func download(_ song: Song) {
        guard let result = result(of: song) else { return }
        withParts(of: song) { self.download([Download(song, for: result)]) }
    }

    /// Every part of a video that isn't here yet. They come into a playlist of their own, in their order.
    func downloadParts(of song: Song) {
        guard let all = parts[song.id] else { return }
        let jobs = all.filter { collection.download(of: $0.link) == nil && !isWaiting($0) }.compactMap { part in
            result(of: part).map { Download(part, for: SongResult(query: part.title, songs: [part], origin: $0.origin, discovery: $0.discovery)) }
        }
        downloadGroup(jobs[...], of: Album(id: song.id, title: Self.listName(song.title), parts: all))
    }

    /// Whether it is on its way already.
    func isWaiting(_ song: Song) -> Bool {
        guard active != song.id, collection.download(of: song.link) == nil else { return false }
        return pendingDownloads.contains { batch in
            batch.remaining.contains { $0.video == song.video }
                || batch.jobs.contains { $0.video == song.video && (batch.state == .queued || failures[$0.key] == nil) }
        }
    }

    /// The sound of a Bilibili video as it is, without looking for the song.
    func downloadVideo() {
        guard let video = Bili.id(input).flatMap({ Video(.bilibili, $0) }) else { return }
        withRecording(video, preferred: Discovery.from(input)?.link.flatMap(Video.init)?.part) {
            self.download([Download(video, query: L("视频音轨 · ") + video.id)])
        }
    }

    /// Download a song that is only noted in the catalog. Without a link to its recording it is searched for first.
    func fetch(_ item: Favorite, expanded: (() -> Void)? = nil) {
        if let job = direct(item) {
            if job.video.site == .bilibili && job.video.part == nil && !working && !testing && partTitle == nil {
                return withRecording(job.video, expanded: expanded) { self.download([job], fromInput: false) }
            }
            return download([job], fromInput: false)
        }
        guard !working && !testing else { return }
        search(for: item, replacing: collection.audio(item) != nil)
    }

    /// Download the songs that need no search.
    func fetch(_ items: [Favorite]) {
        download(Array(items.compactMap(direct).prefix(settings.maxBatchSize)), fromInput: false)
    }

    /// The song's link says exactly what to download.
    func isDirect(_ item: Favorite) -> Bool { direct(item) != nil }

    private func direct(_ item: Favorite) -> Download? {
        let source = item.sources.first { $0.seconds == nil }?.link
        // The link was changed after a file was downloaded. The new version goes first.
        let replacing = collection.audio(item) != nil
        guard let video = (item.recording ?? source).flatMap(Video.init) else { return nil }
        // A video on Bilibili where a song was heard often has others in it, so that song is searched for.
        if item.recording == nil && video.site == .bilibili { return nil }
        return Download(video, query: item.title, item: item.id, replacing: replacing)
    }

    /// Look for another version of a song in the catalog.
    func change(_ item: Favorite) {
        guard !working && !testing else { return }
        search(for: item, replacing: true)
    }

    private func search(for item: Favorite, replacing: Bool) {
        forget()
        let wanted = Target(item: item.id, title: item.title, replacing: replacing)
        if item.isUntitled {
            // Only a moment in a video is known. Its text may name the song.
            guard let source = item.sources.first(where: { $0.seconds != nil && VideoSource($0) != nil }), let link = source.link, let time = source.seconds else {
                collectionError = L("这条只有链接。请先在曲库里写上歌名，再来搜索。")
                return
            }
            note = link.absoluteString
            clear()
            options.position = Discovery.clock(time)
            target = wanted
            return identify()
        }
        let query = [item.artist, item.title].filter { !$0.isEmpty }.joined(separator: " ")
        note = query
        clear()
        target = wanted
        run(L("正在搜索…")) {
            try await self.search([SongResult(query: query, songs: [], browse: false, item: item.id, replacing: replacing)], with: $0)
        }
    }

    /// Prepare to ask for songs like this one.
    func similar(to item: Favorite) {
        guard !working, let reference = SavedReference(item) else { return }
        note = ""
        clear()
        forget()
        options.references = [reference]
    }

    /// The song of a line of the list has been downloaded.
    private func isHere(_ line: Int) -> Bool { collection.download(of: results[line].picked?.link) != nil }

    /// A video that consists of several recordings.
    struct Album {
        let id: Song.ID
        let title: String
        let parts: [Song]
    }

    /// The panel, library, browser and MCP clients feed the same serial worker.
    struct Batch: Identifiable {
        enum Source: String {
            case app, mcp, browser
            var prefix: String {
                switch self {
                case .app: ""
                case .mcp: "MCP · "
                case .browser: L("浏览器 · ")
                }
            }
        }
        struct Filing {
            let destination: Destination
            let listed: [(line: Int, link: URL)]
        }
        enum State: String {
            case queued, running, completed, partial, failed, cancelled
            var pending: Bool { self == .queued || self == .running }
        }
        let id = UUID()
        let jobs: [Download]
        let catalog: URL
        let folder: URL
        let fromInput: Bool
        let filing: Filing?
        let source: Source
        var remaining: ArraySlice<Download> = []
        /// The video among the results that all of these are parts of.
        var album: Album?
        var external: Bool { source != .app }
        var state = State.queued
        var completed = 0
        var failed = 0
        var sourceIssue: AudioSourceIssue?
        var tracks = [UUID]()
        var title: String { source.prefix + (jobs.count == 1 ? jobs[0].query : L("\(jobs.count) 首")) }
    }

    @Published private(set) var downloads = [Batch]()
    var pendingDownloads: [Batch] { downloads.filter { $0.state.pending } }

    func enqueueExternal(url: URL?, track: UUID?, source: Batch.Source = .mcp) throws -> UUID {
        let job: Download
        if let track, let item = collection.song(track), let direct = direct(item) {
            job = direct
        } else if track == nil, let url, let video = Video(url) {
            // The same recording may be requested by its canonical URL or its catalog ID.
            // Only reuse a catalog association if it identifies this exact version.
            let known = collection.items.first { $0.hasRecording(video.link) }.flatMap(direct)
            if let known, known.video == video { job = known }
            else { job = Download(video, query: video.id) }
        } else { throw Failure(L("请提供有效的视频链接，或指定已有音源的曲目。")) }
        let missing = tools.missing(for: job.video.site)
        guard missing.isEmpty else { throw Failure(L("缺少下载工具 ") + missing.joined(separator: "、")) }
        return try enqueue([job], fromInput: false, filing: false, source: source)
    }

    func cancelDownload(_ id: UUID) throws {
        guard let i = downloads.firstIndex(where: { $0.id == id && $0.state.pending }) else { throw Failure(L("没有这个待处理的任务")) }
        if downloads[i].state == .running { stop() }
        else { downloads[i].state = .cancelled }
    }

    /// Parts of one video, as many at a time as a batch may have.
    private func downloadGroup(_ jobs: ArraySlice<Download>, of album: Album? = nil) {
        guard partTitle != nil || album != nil, !jobs.isEmpty else { return }
        let group = jobs.prefix(max(1, settings.maxBatchSize))
        do {
            _ = try enqueue(Array(group), fromInput: true, filing: true, source: .app, remaining: jobs.dropFirst(group.count), album: album)
        } catch { status = error.localizedDescription }
    }

    private func download(_ jobs: [Download], fromInput: Bool = true, filing: Bool = false) {
        guard !jobs.isEmpty else { return }
        do { _ = try enqueue(jobs, fromInput: fromInput, filing: filing, source: .app) }
        catch {
            if fromInput {
                status = error.localizedDescription
                entries = [Entry(text:status, file:nil, failed:true)]
            } else { fetchProblem = error.localizedDescription }
        }
    }

    private func enqueue(_ jobs: [Download], fromInput: Bool, filing: Bool, source: Batch.Source, remaining: ArraySlice<Download> = [], album: Album? = nil) throws -> UUID {
        guard jobs.count <= settings.maxBatchSize else { throw Failure(L("一次最多 \(settings.maxBatchSize) 首，请分批添加")) }
        let pending = pendingDownloads
        // A panel selection may carry playlist order or discovery metadata.
        // Only plain download requests can reuse an existing job.
        if !fromInput, jobs.count == 1, let existing = pending.first(where: {
            $0.catalog == collection.file.url && $0.folder == collection.folder &&
            $0.jobs.count == 1 && $0.jobs[0].video == jobs[0].video &&
            ($0.jobs[0].item == jobs[0].item || (source != .app && jobs[0].item == nil))
        }) { return existing.id }
        guard pending.count < settings.maxBatchSize else { throw Failure(L("下载队列已满，请稍后重试")) }
        let batch = Batch(jobs: jobs, catalog: collection.file.url, folder: collection.folder,
                          fromInput: fromInput, filing: filing ? filingPlan(for: album) : nil, source: source, remaining: remaining, album: album)
        // Bound completed history without dropping queued work.
        if downloads.count >= 80, let old = downloads.firstIndex(where: { !$0.state.pending }) {
            downloads.remove(at: old)
        }
        downloads.append(batch)
        drainDownloads()
        return batch.id
    }

    private func drainDownloads() {
        guard !working, !testing, !reading else { return }
        while let index = downloads.firstIndex(where: { $0.state == .queued }) {
            let batch = downloads[index]
            guard batch.catalog == collection.file.url, batch.folder == collection.folder else {
                downloads[index].state = .cancelled
                continue
            }
            downloads[index].state = .running
            startDownload(batch)
            return
        }
    }

    /// Capture the chosen playlist and order at submission, before later
    /// searches or selections can change the visible results.
    private func filingPlan(for album: Album? = nil) -> Batch.Filing? {
        if let album {
            let list = partLists[album.id].flatMap { id in collection.playlists.contains { $0.id == id } ? id : nil }
            return Batch.Filing(destination: list.map(Destination.playlist) ?? .new(album.title),
                                listed: album.parts.enumerated().compactMap { line, part in part.link.map { (line: line, link: $0) } })
        }
        guard isBatch, let destination else { return nil }
        let others: (Int) -> Bool = switch destination {
        case .new: isHere
        case .playlist(let id): { [filed = filed[id], ownList] in id == ownList && filed?[$0] == nil && self.isHere($0) }
        }
        let listed = results.indices.filter { selected.contains($0) || others($0) }.compactMap { index in
            results[index].picked?.link.map { (line: index, link: $0) }
        }
        return Batch.Filing(destination:destination, listed:listed)
    }

    private func startDownload(_ batch: Batch) {
        let jobs = batch.jobs, fromInput = batch.fromInput
        run(L("准备下载…"), then: { self.downloadGroup(batch.remaining, of: batch.album) }) { engine in
            var saved = [Entry](), failed = [Entry]()
            // Stopping keeps what was finished.
            defer {
                if let index = self.downloads.firstIndex(where: { $0.id == batch.id }) {
                    self.downloads[index].remaining = []
                    self.downloads[index].state = self.stopping && saved.count < jobs.count ? .cancelled :
                        saved.count == jobs.count ? .completed : saved.isEmpty ? .failed : .partial
                }
                if self.finished > 0, let filing = batch.filing {
                    let list = self.fileAway(filing.listed.compactMap { song in
                        self.collection.item(for:self.collection.download(of:song.link)).map { (song.line, $0.id) }
                    }, in:filing.destination)
                    if let album = batch.album, let list { self.partLists[album.id] = list }
                }
                if !fromInput, let problem = failed.first { self.fetchProblem = problem.text + (failed.count > 1 ? L(" · 共 \(failed.count) 首失败") : "") }
                if self.results.isEmpty { self.entries = failed + saved }
            }
            self.total = jobs.count
            for job in jobs {
                try engine.cancellation.check()
                self.current += 1
                self.progress = DownloadProgress()
                self.active = job.key
                let existing = self.song(job.item) ?? self.collection.items.first { $0.hasRecording(job.video.link) }
                self.activeItem = job.item ?? existing?.id
                self.failures[job.key] = nil
                self.status = batch.source.prefix + L("正在下载 · ") + job.query
                do {
                    if let item = job.item {
                        guard let current = self.song(item), fromInput || self.direct(current)?.video == job.video else {
                            throw Failure(L("曲目已移除或音源已改变"))
                        }
                        try self.checkFree(job.video.link, for: item)
                    }
                    let known = job.video.site == .douyin ? try await Self.inBackground { try engine.archived(job.video) } : nil
                    let remote = job.video.site == .douyin && known == nil ? try await self.douyinFile(job.key) : nil
                    // The file gets the names the song has in the catalog.
                    let title = existing.map { $0.isUntitled ? "" : $0.title } ?? "", artist = existing?.artist ?? ""
                    var transfer = engine
                    transfer.transferProgress = { [weak progress = self.progress] fraction in
                        DispatchQueue.main.async { progress?.fraction = fraction }
                    }
                    let file = try await Self.inBackground {
                        try transfer.archive(job.video, query: job.query, file: remote, discovery: job.discovery, title: title, artist: artist, sourceTitle: job.sourceTitle)
                    }
                    await self.collection.sync([CatalogFile.Claim(file: file.canonical, item: job.item, origin: job.origin)])
                    if batch.external, self.collection.problem != nil || self.collection.scanProblem != nil {
                        throw Failure(L("文件已保存，但曲库索引未成功，请在 App 中刷新"))
                    }
                    if job.replacing, let song = self.song(job.item) { try self.replaceVersion(of: song, with: job.video.link, file: file.canonical) }
                    saved.append(Entry(text: file.lastPathComponent, file: file, failed: false))
                    self.finished += 1
                    if let i = self.downloads.firstIndex(where: { $0.id == batch.id }) {
                        self.downloads[i].completed += 1
                        if let id = self.collection.item(for: file.canonical)?.id { self.downloads[i].tracks.append(id) }
                    }
                    if !batch.external { self.selected.subtract(self.results.indices.filter { self.results[$0].pick == job.key }) }
                } catch {
                    try engine.cancellation.check()
                    if let i = self.downloads.firstIndex(where: { $0.id == batch.id }) {
                        self.downloads[i].failed += 1
                        self.downloads[i].sourceIssue = error as? AudioSourceIssue
                    }
                    self.failures[job.key] = error.localizedDescription
                    failed.append(Entry(text: job.query + " · " + error.localizedDescription, file: nil, failed: true))
                }
            }
            // What was found stays until the user closes it. A link has nothing else to show.
            if fromInput && batch.remaining.isEmpty && failed.isEmpty {
                if let job = jobs.first(where: { $0.item != nil }) { self.settleTarget(as: job.query) }
                if self.results.isEmpty && self.settings.autoClearInput {
                    self.note = ""
                    self.forget()
                    self.clear()
                }
            }
            // A song from the catalog has no row in the results that could show what went wrong.
            let reason = !fromInput && !self.results.isEmpty ? failed.first?.text : nil
            self.status = [self.saved(saved.count), failed.isEmpty ? "" : reason ?? L("\(failed.count) 首失败"),
                           (self.collection.problem ?? self.collection.scanProblem).map { L("没能写进曲库：") + $0 } ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    private func saved(_ count: Int) -> String {
        count == 0 ? "" : L("已下载 \(count) 首到「\(collection.file.name)」")
    }

    // MARK: Save without downloading

    private func favorite(_ song: Song, for result: SongResult, title: String) -> Favorite {
        let artist = song.channel.hasSuffix(" - Topic") ? String(song.channel.dropLast(8)) : song.channel
        return Favorite(title: title, artist: artist, recording: song.link, sources: result.origin.map { [$0] } ?? [])
    }

    func keep(_ song: Song) {
        guard let result = result(of: song) else { return }
        let title = offered && song.video.part == nil ? result.query : song.title
        withParts(of: song) { self.keep(song, for: result, title: title) }
    }

    private func keep(_ song: Song, for result: SongResult, title: String) {
        // The song may have been removed since. Then this is a new one.
        guard let saved = self.song(result.item) else { return keep([favorite(song, for: result, title: title)]) }
        do {
            try replaceVersion(of: saved, with: song.link, named: result.query)
            status = L("已改用这个版本的链接，还没下载")
        } catch { collectionError = error.localizedDescription }
    }

    private func song(_ id: UUID?) -> Favorite? { collection.song(id) }

    /// Two songs of the catalog can't share a recording, or its file would belong to both.
    private func checkFree(_ link: URL?, for id: UUID) throws {
        guard let other = collection.items.first(where: { $0.id != id && $0.hasRecording(link) }) else { return }
        throw Failure(L("这个版本已经是曲库里的「\(other.title)」。"))
    }

    /// The song keeps its name, notes and sources. Its old file stays, behind the new one.
    /// One that only had a placeholder for a name gets the one that was found.
    private func replaceVersion(of song: Favorite, with link: URL?, file: URL? = nil, named name: String = "") throws {
        try checkFree(link, for: song.id)
        var updated = song
        if let link { updated.recording = link }
        if song.isUntitled && !name.isEmpty { updated.title = name }
        if let file { updated.files = [file] + (song.files ?? []).filter { $0 != file } }
        try collection.edit(updated, from: song)
    }

    /// A link, or the chosen songs of a playlist.
    func keepInput() {
        guard !working else { return }
        if !isBatch, playlist.isEmpty, ShortLink.first(in: note) != nil { return openShortLinks { [weak self] in self?.keepInput() } }
        let origin = Discovery.from(note)
        if isBatch {
            let lines = selected.sorted()
            keep(lines.map { index in
                let result = results[index]
                return result.picked.map { favorite($0, for: result, title: result.query) }
                    ?? Favorite(title: result.query, sources: result.origin.map { [$0] } ?? [])
            }, lines: lines)
        } else if !playlist.isEmpty {
            let lines = selected.sorted().filter(playlist.indices.contains)
            keep(lines.map { Favorite.cue(playlist[$0], from: origin) }, lines: lines)
        } else if hasVideo && !input.contains("\n") && (!options.position.isEmpty || !options.evidence.isEmpty) {
            // What is known about the moment is saved with it.
            var clues = SongClues(input)
            if !options.position.isEmpty { clues.position = options.position }
            clues.evidence = options.evidence
            if !options.position.isEmpty, Discovery.timestamp(options.position) == nil { return collectionError = clues.problem ?? "" }
            keep([clues.origin].compactMap { $0 }.map(Favorite.bookmark))
        } else {
            let rows = Bili.timedRows(note)
            keep(rows.count >= 3 ? rows.map { Favorite.cue($0, from: origin) }
                 : note.components(separatedBy: .newlines).compactMap(Discovery.from).map(Favorite.bookmark))
        }
    }

    /// `lines` says where the songs stand in the list on screen.
    private func keep(_ songs: [Favorite], lines: [Int] = []) {
        do {
            try collection.add(songs)
            entries = []
            status = L("已记进「\(collection.file.name)」\(songs.count) 首，还没下载")
            fileAway(zip(lines, songs).compactMap { line, song in collection.items.first { $0.includes(song) }.map { (line, $0.id) } }, in: destination)
        } catch { collectionError = error.localizedDescription }
    }

    // MARK: Playlists

    /// The name of the playlist or video the songs on screen come from.
    var suggestedName: String {
        Self.listName(playlistName.isEmpty ? playlistInfo?.videoTitle ?? "" : playlistName)
    }

    static func listName(_ name: String) -> String {
        name.isEmpty ? L("歌单 ") + Date().formatted(.iso8601.month().day()) : String(name.prefix(60))
    }

    /// The playlist they are in now, when it is a new one.
    @discardableResult private func fileAway(_ songs: [(line: Int, id: UUID)], in place: Destination?) -> UUID? {
        guard let place, !songs.isEmpty else { return nil }
        do {
            switch place {
            case .playlist(let id):
                // It may have been deleted while the songs were downloaded.
                guard let list = collection.playlists.first(where: { $0.id == id }) else { return nil }
                // What was in the playlist before says nothing about the order of this list.
                let before = Set(list.songs)
                for song in songs where !before.contains(song.id) { filed[id, default: [:]][song.line] = song.id }
                try collection.put(songs.map(\.id), in: id, along: (filed[id] ?? [:]).sorted { $0.key < $1.key }.map(\.value))
            case .new(let name):
                let list = try collection.makePlaylist(name, songs: songs.map(\.id))
                filed[list] = Dictionary(songs.map { ($0.line, $0.id) }, uniquingKeysWith: { first, _ in first })
                // The next songs of this list go to the same place.
                if destination == place {
                    destination = .playlist(list)
                    ownList = list
                }
                return list
            }
        } catch { collectionError = error.localizedDescription }
        return nil
    }
}
