import AVFoundation
import Combine
import MediaPlayer

/// Something to listen to.
struct Tune: Hashable {
    /// A file of the catalog, or a version on one of the sites that isn't downloaded.
    enum Source: Hashable { case file(URL), video(Video) }
    let source: Source
    let title: String
    var artist = ""
    var seconds: Double?
    var picture: URL?
    /// The song of the catalog. Two songs can have the same file.
    var song: UUID?

    var isPreview: Bool { if case .video = source { true } else { false } }
}

/// The one player of the app. The panel and the library window show and control the same sound.
@MainActor final class Player: ObservableObject {
    enum State {
        case idle, loading, playing, paused
        /// A click pauses it.
        var isOn: Bool { self == .loading || self == .playing }
    }
    /// What comes when a song is over.
    enum Mode: String, CaseIterable {
        case order, shuffle, one
        var title: String {
            switch self {
            case .order: L("顺序播放")
            case .shuffle: L("随机播放")
            case .one: L("单曲循环")
            }
        }
        var symbol: CrateIcon {
            switch self {
            case .order: .playInOrder
            case .shuffle: .shuffle
            case .one: .repeatOne
            }
        }
    }
    /// On its own, so that only the progress bar is drawn again several times a second.
    @MainActor final class Clock: ObservableObject {
        @Published fileprivate(set) var time = 0.0
        @Published fileprivate(set) var length = 0.0
    }

    @Published private(set) var tune: Tune?
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    private(set) var problem: String?
    @Published var mode = Mode.order {
        didSet {
            guard mode != oldValue else { return }
            line = mode == .shuffle ? mixed() : queue
            if !silent { UserDefaults.standard.set(mode.rawValue, forKey: "playMode") }
            announce()
        }
    }
    let clock = Clock()
    /// Where a video can be streamed from, the likeliest to work first.
    var resolve: (Video) async throws -> [URLRequest] = { _ in throw Failure(L("无法试听")) }
    /// Puts a file in a container the system plays with exact times. nil when it can't.
    var convert: (URL) async -> URL? = { _ in nil }
    /// The table at the beginning of a file on Bilibili, to fetch it piece by piece.
    var pieces: (URLRequest) async -> PieceList? = PieceList.read

    /// The list a song of the catalog was chosen from, and the order it is played in.
    private var queue = [Tune](), line = [Tune]()
    private let engine = AVPlayer()
    private var opening: Task<Void, Never>?
    private var watching = Set<AnyCancellable>()
    private var ticker: Any?
    private var temporary: URL?
    /// What the current item asks for its pieces. The system doesn't hold on to it.
    private var list: PieceList?
    /// How long a file or stream may take to open.
    var patience = 12.0
    /// Links stay valid for some hours.
    private var addresses = [Video: (list: [URLRequest], found: Date)]()
    /// Tests make no sound and leave the media keys to the user's music.
    private let silent: Bool

    init(silent: Bool = false) {
        self.silent = silent
        engine.isMuted = silent
        if !silent, let saved = UserDefaults.standard.string(forKey: "playMode").flatMap(Mode.init) { mode = saved }
        ticker = engine.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                // The last report of what played before can come late.
                guard let self, self.tune != nil, !self.seeking, self.wanted == nil, time.isNumeric, self.engine.currentItem?.status == .readyToPlay else { return }
                self.clock.time = max(0, time.seconds)
            }
        }
        NotificationCenter.default.addObserver(forName: Notification.Name("NSApplicationWillTerminateNotification"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        if !silent { listenToKeys() }
    }

    /// `song` tells songs of the catalog apart that have the same file.
    func state(of source: Tune.Source?, song: UUID? = nil) -> State {
        guard let source, let tune, tune.source == source, song == nil || tune.song == nil || tune.song == song else { return .idle }
        return !playing ? .paused : loading ? .loading : .playing
    }

    /// Start it, or pause and resume when it is on already.
    func toggle(_ tune: Tune, in queue: [Tune] = []) {
        if state(of: tune.source, song: tune.song) != .idle {
            let same = Set(queue) == Set(self.queue)
            self.queue = queue
            if mode != .shuffle { line = queue } else if !same { line = mixed() }
            return toggle()
        }
        play(tune, in: queue)
    }

    /// Play a list from one of its songs, from the beginning.
    func play(_ tune: Tune, in queue: [Tune]) {
        start(tune)
        self.queue = queue
        line = mode == .shuffle ? mixed() : queue
        announce()
    }

    /// Play a list the way that is chosen: from the top, or from any of its songs with the others following at random.
    func play(_ list: [Tune]) {
        guard let first = mode == .shuffle ? list.randomElement() : list.first else { return }
        play(first, in: list)
    }

    func toggle() {
        guard tune != nil else { return }
        playing.toggle()
        // While it is still being opened there is nothing to start. It looks at `playing` when it is ready.
        if engine.currentItem != nil { playing ? engine.play() : engine.pause() }
        announce()
    }

    var hasNext: Bool { neighbor(1) != nil }
    var hasPrevious: Bool { neighbor(-1) != nil }

    func next() {
        // Every song has had its turn. The next round starts with another one.
        if mode == .shuffle && place == line.count - 1 { line = mixed() }
        if let tune = neighbor(1) { start(tune) }
    }

    /// Back to the beginning first, like every player does.
    func previous() {
        if clock.time > 3 || !hasPrevious { return seek(to: 0) }
        if let tune = neighbor(-1) { start(tune) }
    }

    private func isCurrent(_ other: Tune) -> Bool { other.source == tune?.source && other.song == tune?.song }
    private var place: Int? { line.firstIndex(where: isCurrent) }

    private func neighbor(_ step: Int) -> Tune? {
        guard let place else { return nil }
        if line.indices.contains(place + step) { return line[place + step] }
        // At random there is always another one.
        return mode == .shuffle && step > 0 && line.count > 1 ? line[0] : nil
    }

    /// What is on now, and the rest of the list in any order.
    private func mixed() -> [Tune] { queue.filter(isCurrent) + queue.filter { !isCurrent($0) }.shuffled() }

    /// The catalog has changed. `current` is what a song is now, nil when it was removed and isn't played any more.
    func update(_ current: (Tune) -> Tune?) {
        guard let tune else { return }
        guard let now = current(tune) else { return stop() }
        let left = queue.compactMap(current), order = line.compactMap(current)
        guard now != tune || left != queue || order != line else { return }
        self.tune = now
        queue = left
        line = order
        announce()
    }

    private var seeking = false
    private var seeks = 0
    /// The sound can be played, and moved to any time.
    private var opened = false
    /// Where the user wants to be in a sound that isn't open yet. It may still have to be opened from another address.
    private var wanted: Double?

    func seek(to time: Double) {
        guard tune != nil else { return }
        let time = min(max(0, time), max(0, clock.length - 0.2))
        clock.time = time
        guard opened else { return wanted = time }
        seeking = true
        seeks += 1
        let latest = seeks
        engine.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                // A newer seek interrupts this one.
                if self?.seeks == latest { self?.seeking = false }
                self?.announce()
            }
        }
    }

    /// Without the panel nothing shows a version that isn't in the catalog.
    func stopPreview() { if tune?.isPreview == true { stop() } }

    func stop() {
        close()
        tune = nil
        queue = []
        line = []
        playing = false
        problem = nil
        error = nil
        announce()
    }

    private func close() {
        opening?.cancel()
        opening = nil
        watching = []
        engine.pause()
        engine.replaceCurrentItem(with: nil)
        list = nil
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
        temporary = nil
        loading = false
        seeking = false
        opened = false
        wanted = nil
        clock.time = 0
        clock.length = 0
    }

    private func fail(_ reason: String) {
        let title = tune?.title ?? ""
        stop()
        problem = reason
        error = title.isEmpty ? reason : "\(title) · \(reason)"
    }

    private func start(_ tune: Tune) {
        close()
        self.tune = tune
        problem = nil
        error = nil
        playing = true
        loading = true
        clock.length = tune.seconds ?? 0
        announce()
        opening = Task {
            do {
                let request = try await address(of: tune)
                guard !Task.isCancelled else { return }
                open(request, for: tune)
            } catch {
                guard !Task.isCancelled else { return }
                fail(error.localizedDescription)
            }
        }
    }

    private func address(of tune: Tune) async throws -> URLRequest {
        switch tune.source {
        case .video(let video):
            if let known = addresses[video], known.found.timeIntervalSinceNow > -3 * 3600, let request = known.list.first { return request }
            let list = try await resolve(video)
            guard let request = list.first else { throw Failure(L("这个版本暂时不能试听")) }
            addresses[video] = (list, Date())
            return request
        case .file(let file):
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { throw Failure(L("本地文件已移除")) }
            // The system only guesses the length of these, so the progress would be wrong.
            guard ["opus", "ogg", "webm", "mka"].contains(file.pathExtension.lowercased()), let other = await convert(file) else { return URLRequest(url: file) }
            if Task.isCancelled { try? FileManager.default.removeItem(at: other) } else { temporary = other }
            return URLRequest(url: other)
        }
    }

    private func open(_ request: URLRequest, for tune: Tune) {
        watching = []
        opened = false
        seeking = false
        opening = Task {
            var found: PieceList?
            if case .video(let video) = tune.source, video.site == .bilibili { found = await pieces(request) }
            guard !Task.isCancelled else { return }
            list = found
            // Some servers only answer when they are told which page plays the file.
            let headers = request.allHTTPHeaderFields ?? [:]
            let item = AVPlayerItem(asset: found?.asset(headers: headers) ?? AVURLAsset(url: request.url!, options: headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": headers]))
            watch(item, for: tune)
            engine.replaceCurrentItem(with: item)
            if playing { engine.play() } else { loading = false }
            try? await Task.sleep(for: .seconds(patience))
            if !Task.isCancelled, engine.currentItem === item, item.status != .readyToPlay { lose(tune) }
        }
    }

    private func watch(_ item: AVPlayerItem, for tune: Tune) {
        // Some of YouTube's audio files claim to be twice as long as they are.
        if case .video(let video) = tune.source, video.site == .youtube, let seconds = tune.seconds { item.forwardPlaybackEndTime = CMTime(seconds: seconds, preferredTimescale: 600) }
        item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self, weak item] status in
            guard let self, let item, self.engine.currentItem === item else { return }
            if status == .failed { self.lose(tune) }
            if status == .readyToPlay, !tune.isPreview || tune.seconds == nil, item.duration.isNumeric {
                self.clock.length = item.duration.seconds
                self.announce()
            }
            if status == .readyToPlay, !self.opened {
                self.opened = true
                if let wanted = self.wanted {
                    self.wanted = nil
                    self.seek(to: wanted)
                }
            }
        }.store(in: &watching)
        engine.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak self] status in
            guard let self else { return }
            let waiting = status == .waitingToPlayAtSpecifiedRate
            if self.loading != waiting { self.loading = waiting }
            self.announce()
        }.store(in: &watching)
        let center = NotificationCenter.default
        center.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item).receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            if self.mode == .one && !tune.isPreview { self.again() } else if self.hasNext { self.next() } else { self.stop() }
        }.store(in: &watching)
        center.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item).receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.lose(tune)
        }.store(in: &watching)
    }

    private func again() {
        seek(to: 0)
        engine.play()
    }

    private func lose(_ tune: Tune) {
        if case .video(let video) = tune.source {
            if !opened || clock.time < 1, let known = addresses[video], known.list.count > 1 {
                addresses[video] = (Array(known.list.dropFirst()), known.found)
                loading = true
                opening?.cancel()
                return open(known.list[1], for: tune)
            }
            // The link may have run out. The next try asks for a new one.
            addresses[video] = nil
        }
        fail(tune.isPreview ? L("这个版本暂时不能试听") : L("无法播放这个文件"))
    }

    // MARK: Media keys and Control Center

    private func listenToKeys() {
        let keys = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping (Player) -> Void) {
            command.addTarget { [weak self] _ in
                Self.onMain { if let self, self.tune != nil { action(self) } }
                return .success
            }
        }
        on(keys.togglePlayPauseCommand) { $0.toggle() }
        on(keys.playCommand) { if !$0.playing { $0.toggle() } }
        on(keys.pauseCommand) { if $0.playing { $0.toggle() } }
        on(keys.nextTrackCommand) { $0.next() }
        on(keys.previousTrackCommand) { $0.previous() }
        keys.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Self.onMain { self?.seek(to: event.positionTime) }
            return .success
        }
    }

    /// The system doesn't say on which thread it reports a key. It isn't kept waiting: what a key does tells it something in turn.
    private nonisolated static func onMain(_ body: @escaping @MainActor () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated(body) } else { DispatchQueue.main.async { MainActor.assumeIsolated(body) } }
    }

    private func announce() {
        guard !silent else { return }
        let center = MPNowPlayingInfoCenter.default(), keys = MPRemoteCommandCenter.shared()
        keys.nextTrackCommand.isEnabled = hasNext
        guard let tune else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: tune.title, MPMediaItemPropertyArtist: tune.artist,
            MPMediaItemPropertyPlaybackDuration: clock.length, MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.time,
            MPNowPlayingInfoPropertyPlaybackRate: playing && !loading ? 1.0 : 0.0
        ]
        center.playbackState = playing ? .playing : .paused
    }
}
