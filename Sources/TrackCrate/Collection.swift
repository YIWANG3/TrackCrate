import Foundation
import Combine

/// A discovery can outlive the video it came from. Keep the original cue even
/// when the user later picks a recording on a different service.
struct Discovery: Codable, Hashable, Sendable {
    let link: URL?
    let seconds: Int?
    let caption: String

    static func timestamp(_ value: String) -> Int? {
        let text = value.replacingOccurrences(of: "：", with: ":")
        guard let range = text.range(of: #"(?<!\d)(?:\d{1,2}:)?\d{1,3}:[0-5]\d(?!\d)"#, options: .regularExpression) else { return nil }
        return text[range].split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    static func clock(_ seconds: Int) -> String {
        let minutes = (seconds / 60) % 60
        return (seconds >= 3600 ? String(format: "%02d:", seconds / 3600) : "") + String(format: "%02d:%02d", minutes, seconds % 60)
    }

    static func webURL(_ url: URL) -> Bool {
        guard let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    static func from(_ text: String) -> Discovery? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let token: String
        let url: URL
        if let link = ShortLink.links(in: trimmed).first {
            guard webURL(link.url) else { return nil }
            token = String(trimmed[link.range])
            url = link.url
        } else if let bv = Bili.id(trimmed), let found = URL(string: "https://www.bilibili.com/video/\(bv)/") {
            token = bv
            url = found
        } else { return nil }

        let description = trimmed.replacingOccurrences(of: token, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let caption = description.contains("\n") ? "" : String(description.prefix(180))
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let params = parts?.queryItems ?? []
        func value(_ key: String) -> String? { params.first { $0.name == key }?.value }
        let host = url.host?.lowercased() ?? ""
        var canonical = url
        var seconds: Int?
        let youtubeID = Engine.videoID(url), clip = Video(url).flatMap { $0.site.isOpen ? nil : $0 }
        let biliID = ["www.bilibili.com", "m.bilibili.com", "bilibili.com"].contains(host)
            ? Bili.id(host + url.path) : nil
        if let id = youtubeID {
            canonical = URL(string: youtube + id)!
        } else if let id = biliID {
            let page = value("p").flatMap(Int.init).flatMap { $0 > 0 ? "?p=\($0)" : nil } ?? ""
            canonical = URL(string: "https://www.bilibili.com/video/\(id)/" + page)!
        } else if let clip {
            canonical = clip.link
        } else if host == "music.apple.com" || host == "open.spotify.com" {
            var clean = parts
            let kept = params.filter { !["uo", "at", "ct", "si", "itsct", "itscg", "ls"].contains($0.name) }
            clean?.queryItems = kept.isEmpty ? nil : kept
            canonical = clean?.url ?? url
        }
        if youtubeID != nil || biliID != nil {
            let fragment = parts?.fragment.flatMap { $0.hasPrefix("t=") ? String($0.dropFirst(2)) : nil }
            let time = value("t") ?? value("start") ?? fragment ?? ""
            if let n = Int(time), (0...31_536_000).contains(n) {
                seconds = n
            } else if !time.isEmpty, let m = time.wholeMatch(of: /(?:(\d{1,4})h)?(?:(\d{1,5})m)?(?:(\d{1,7})s)?/) {
                let h = m.1.flatMap { Int($0) } ?? 0
                let min = m.2.flatMap { Int($0) } ?? 0
                seconds = h * 3600 + min * 60 + (m.3.flatMap { Int($0) } ?? 0)
            }
        }
        return Discovery(link: canonical, seconds: seconds ?? timestamp(caption), caption: caption)
    }

    // Apple supplies both /song/.../123 and /album/.../456?i=123 for a track.
    // Never treat an album ID as a song ID or infer a version from the title.
    private static func appleSongID(_ url: URL) -> Int64? {
        guard ["music.apple.com", "itunes.apple.com"].contains(url.host?.lowercased() ?? "") else { return nil }
        let path = url.pathComponents
        if path.contains("song") { return Int64(url.lastPathComponent) }
        guard path.contains("album") else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        return items?.first(where: { $0.name == "i" })?.value.flatMap(Int64.init)
    }

    static func recordingKey(_ url: URL) -> String {
        appleSongID(url).map { "apple:\($0)" } ?? url.absoluteString
    }

    static func sameRecording(_ a: URL?, _ b: URL?) -> Bool {
        guard let a, let b else { return false }
        return recordingKey(a) == recordingKey(b)
    }

    var destination: URL? {
        guard let link, Self.webURL(link) else { return nil }
        guard let seconds, Engine.videoID(link) != nil || link.host == "www.bilibili.com" else { return link }
        return link.appending(queryItems: [URLQueryItem(name: "t", value: String(seconds))])
    }

    var platform: String {
        switch link?.host?.lowercased() {
        case "www.youtube.com": return "YouTube"
        case "www.bilibili.com", "b23.tv": return L("哔哩哔哩")
        case "open.spotify.com": return "Spotify"
        case "music.apple.com": return "Apple Music"
        case "www.douyin.com", "v.douyin.com": return L("抖音")
        case "www.tiktok.com", "vm.tiktok.com", "vt.tiktok.com": return "TikTok"
        default: return link?.host ?? (seconds == nil ? L("找歌线索") : L("粘贴的歌单"))
        }
    }
}

struct Favorite: Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var artist = ""
    var album = ""
    var note = ""
    var recording: URL?
    var sources: [Discovery] = []
    var files: [URL]?
    var tags: [SongTag] = []
    /// An agent has been asked for tags. One the user removed doesn't come back by itself.
    var tagged = false
    /// The same for who sings or plays it.
    var credited = false
    /// As exact as the catalog keeps it, so that a song read back is the same one.
    var created = Date(timeIntervalSince1970: Date().timeIntervalSince1970)

    var primaryURL: URL? { recording ?? sources.first?.destination }

    /// The title only stands in for a link that nobody has named yet.
    var isUntitled: Bool {
        sources.first.map { title == Favorite.bookmark(Discovery(link: $0.link, seconds: nil, caption: "")).title } ?? false
    }

    static func bookmark(_ source: Discovery) -> Favorite {
        let identifier = source.link.flatMap(Video.init)?.id ?? source.link?.lastPathComponent ?? ""
        let fallback = [source.platform, identifier].filter { !$0.isEmpty && $0 != "/" }.joined(separator: " · ")
        let title = Bili.query(source.caption.replacingOccurrences(of: "：", with: ":"))
        return Favorite(title: title.isEmpty ? fallback : title, sources: [source])
    }

    static func cue(_ line: String, from source: Discovery?) -> Favorite {
        let normalized = line.replacingOccurrences(of: "：", with: ":")
        let cue = Discovery(link: source?.link, seconds: Discovery.timestamp(normalized) ?? source?.seconds, caption: line)
        return Favorite(title: Bili.query(normalized), sources: [cue])
    }

    /// What the source said about the song, without the time and the name that are shown already.
    func remark(of source: Discovery) -> String {
        let text = source.caption.replacing(/^\s*(?:\d{1,2}[:：])?\d{1,3}[:：][0-5]\d\s*/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text == title ? "" : text
    }

    var searchable: String {
        let values = [title, artist, album, note, recording?.absoluteString ?? ""] + sources.flatMap {
            [$0.caption, $0.platform, $0.destination?.absoluteString ?? "", $0.seconds.map(Discovery.clock) ?? ""]
        } + tagWords
        return values.joined(separator: " ")
    }

    func matches(_ filter: String) -> Bool {
        let haystack = searchable
        return filter.split(whereSeparator: \.isWhitespace).allSatisfy { haystack.localizedStandardContains(String($0)) }
    }

    func hasRecording(_ link: URL?) -> Bool {
        Discovery.sameRecording(recording, link)
    }

    func includes(_ incoming: Favorite) -> Bool {
        if let files, let other = incoming.files, !Set(files).isDisjoint(with: other) { return true }
        if let link = incoming.recording {
            return hasRecording(link) || (recording == nil && Discovery.sameRecording(sources.first?.link, link) && sources.first?.seconds == nil)
        }
        guard let cue = incoming.sources.first else { return id == incoming.id }
        if hasRecording(cue.link), cue.seconds == nil { return true }
        return sources.contains { known in
            guard known.link == cue.link, known.seconds == cue.seconds else { return false }
            return cue.link != nil && (cue.seconds != nil || cue.caption.isEmpty || known.caption.isEmpty) || known.caption == cue.caption
        }
    }

    /// Merge another record of the same song.
    mutating func absorb(_ incoming: Favorite) {
        if recording == nil, incoming.recording != nil {
            recording = incoming.recording
            title = incoming.title
            artist = incoming.artist
            album = incoming.album
        }
        for file in incoming.files ?? [] where !(files ?? []).contains(file) { files = (files ?? []) + [file] }
        for source in incoming.sources where !sources.contains(source) && (source.link == nil || !hasRecording(source.link) || source.seconds != nil) {
            sources.append(source)
        }
        if !incoming.note.isEmpty && incoming.note != note {
            note = [note, incoming.note].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        let known = Set(tags.map(\.name))
        tags += incoming.tags.filter { !known.contains($0.name) }
        tagged = tagged || incoming.tagged
        credited = credited || incoming.credited
    }

    /// Take a file as this song's audio. What the user saved wins over the file's tags, except for
    /// a title that only ever was a placeholder for a link.
    mutating func receive(_ track: LocalTrack, from origin: Discovery?) {
        if isUntitled { title = track.title }
        if artist.isEmpty { artist = track.artist ?? "" }
        if album.isEmpty { album = track.album ?? "" }
        if recording == nil { recording = track.link }
        absorb(Favorite(title: title, sources: origin.map { [$0] } ?? [], files: [track.file]))
    }
}

/// Songs the user put together. A song can be in several playlists, downloaded or not.
struct Playlist: Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var songs: [UUID] = []

    /// Put a song behind the one it follows in `order`, or in front of the one that comes next there.
    static func insert(_ song: UUID, into songs: inout [UUID], along order: [UUID]) {
        guard let place = order.firstIndex(of: song) else { return songs.append(song) }
        if let last = order[..<place].last(where: songs.contains), let index = songs.firstIndex(of: last) {
            songs.insert(song, at: index + 1)
        } else if let next = order[place...].dropFirst().first(where: songs.contains), let index = songs.firstIndex(of: next) {
            songs.insert(song, at: index)
        } else { songs.append(song) }
    }

    /// The songs after two copies of the app changed the same list. What either of them added or took out counts,
    /// and `ours` decides the order if it was changed there.
    static func merge(_ ours: [UUID], _ theirs: [UUID], from base: [UUID]) -> [UUID] {
        if theirs == base { return ours }
        let old = Set(base), mine = Set(ours)
        let moved = ours.filter(old.contains) != base.filter(mine.contains)
        let (first, second) = moved ? (ours, theirs) : (theirs, ours)
        let other = Set(second)
        var songs = first.filter { !old.contains($0) || other.contains($0) }, known = Set(songs)
        for song in second where !old.contains(song) && known.insert(song).inserted { insert(song, into: &songs, along: second) }
        return songs
    }
}

/// The open catalog: its songs, downloaded or only saved, and the audio files found for them.
@MainActor
final class TrackCollection: ObservableObject {
    /// Remembers the open catalog between launches. nil keeps a test away from the user's own.
    private let defaults: UserDefaults?
    @Published private(set) var file: CatalogFile
    @Published private(set) var folder: URL
    @Published private(set) var recents: [CatalogFile] = []
    @Published private(set) var items: [Favorite] = [] { didSet { forgetSongs(changedSince: oldValue) } }
    @Published private(set) var local: [URL: LocalTrack] = [:] { didSet { if local != oldValue { forgetDerived() } } }
    @Published private(set) var playlists: [Playlist] = []
    /// The catalog itself can't be read, so nothing may be written to it.
    @Published private(set) var problem: String?
    /// The music folder couldn't be scanned. Songs can still be saved.
    @Published private(set) var scanProblem: String?
    @Published private(set) var syncing = false
    /// What the library window shows.
    enum Scope: Hashable { case all, missing, playlist(UUID) }
    @Published var scope = Scope.all
    @Published var selection = Set<UUID>()
    @Published var filter = ""
    /// How many songs each known catalog had when it was last open, by path.
    private var sizes: [String: Int] = [:]
    // Worked out when a view first asks, and again after `items` or `local` changed.
    private var index: [UUID: String] = [:]
    private var downloads: [String: URL]?
    private var recordings: Set<String>?
    private var missing: Int?
    private var places: [UUID: Int]?
    private var pictures: [UUID: URL?] = [:]
    private var tagUse: [TagUse]?
    private var revision = 0
    /// Notes that aren't saved yet. One that can't be saved stays for the next try.
    private var drafts: [UUID: String] = [:]
    private var writing: Task<Void, Never>?
    /// The name being typed for a playlist.
    private var naming: (list: UUID, name: String)?
    private var work: Task<Void, Never>?

    /// The user's catalog. The first song creates it, so nothing asks for access to the desktop earlier.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = (defaults.string(forKey: "archivePath") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = saved.isEmpty ? music : URL(fileURLWithPath: (saved as NSString).expandingTildeInPath, isDirectory: true)
        self.folder = folder
        recents = (defaults.stringArray(forKey: "catalogs") ?? []).map { CatalogFile(url: URL(fileURLWithPath: $0)) }
        let last = defaults.string(forKey: "catalog").map { URL(fileURLWithPath: $0) }
        file = CatalogFile(url: last ?? folder.deletingLastPathComponent().appendingPathComponent("我的曲库.tccatalog"))
        sizes = defaults.dictionary(forKey: "catalogSizes") as? [String: Int] ?? [:]
    }

    /// A catalog at a fixed place, created on the first write.
    init(at url: URL, folder: URL) {
        defaults = nil
        file = CatalogFile(url: url)
        self.folder = folder.canonical
        load()
    }

    private var isNew: Bool { !file.exists && !recents.contains(file) }

    func load() {
        file = CatalogFile(url: file.url.canonical)
        // An earlier build could remember one twice, or by a path through a link.
        recents = recents.map { CatalogFile(url: $0.url.canonical) }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        do {
            if !isNew { show(try file.read()) }
            problem = nil
        } catch { problem = L("无法读取曲库。") + error.localizedDescription }
    }

    private func show(_ contents: CatalogFile.Contents) {
        folder = contents.folder
        // A scan doesn't say whether a picture has come or gone.
        pictures = [:]
        items = contents.items
        local = contents.local
        count()
        playlists = contents.playlists
        let known = selection.intersection(items.map(\.id))
        if known != selection { selection = known }
        if case .playlist(let id) = scope, !playlists.contains(where: { $0.id == id }) { scope = .all }
    }

    private func forgetDerived() {
        index = [:]
        pictures = [:]
        downloads = nil
        recordings = nil
        missing = nil
        places = nil
        tagUse = nil
    }

    /// After a change to one song, what is known about thousands of others still holds.
    private func forgetSongs(changedSince old: [Favorite]) {
        recordings = nil
        missing = nil
        places = nil
        tagUse = nil
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in items where before[item.id] != item {
            index[item.id] = nil
            pictures[item.id] = nil
        }
    }

    func song(_ id: UUID?) -> Favorite? {
        guard let id else { return nil }
        let known = places ?? Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        places = known
        return known[id].map { items[$0] }
    }

    /// How many songs have no file.
    var missingCount: Int {
        let known = missing ?? items.count { audio($0) == nil }
        missing = known
        return known
    }

    struct TagUse: Equatable { let name: String, count: Int }
    /// The tags in the catalog, the most common first.
    var tagsInUse: [TagUse] {
        if let tagUse { return tagUse }
        var counts = [String: Int]()
        for item in items { for tag in item.tags { counts[tag.name, default: 0] += 1 } }
        let sorted = counts.map { TagUse(name: $0.key, count: $0.value) }.sorted { one, two in
            one.count != two.count ? one.count > two.count : one.name.localizedStandardCompare(two.name) == .orderedAscending
        }
        tagUse = sorted
        return sorted
    }

    /// Changes would be saved.
    var isWritable: Bool { problem == nil && file.isWritable }

    /// Save what an agent said about songs that are still there. Only those the user asked about `anew` get other tags than they have.
    func describe(_ found: [UUID: SongFacts], anew: Set<UUID> = []) throws {
        var updated = items
        for index in updated.indices {
            guard let facts = found[updated[index].id] else { continue }
            if !updated[index].tagged || anew.contains(updated[index].id) { updated[index].take(facts.tags) }
            updated[index].credit(facts.artist)
        }
        try commit(updated)
    }

    private func remember() {
        recents = [file] + recents.filter { $0 != file }
        defaults?.set(file.url.path, forKey: "catalog")
        defaults?.set(recents.map(\.url.path), forKey: "catalogs")
    }

    private func count() {
        guard recents.contains(file), sizes[file.url.path] != items.count else { return }
        sizes[file.url.path] = items.count
        defaults?.set(sizes, forKey: "catalogSizes")
    }

    // MARK: Catalogs

    /// Every catalog the user has opened, the current one included.
    var catalogs: [CatalogFile] {
        recents.contains(file) ? recents : [file] + recents
    }

    /// "42 首 · 6 首未下载". Only the open catalog is read, the others show their last count.
    func summary(_ catalog: CatalogFile) -> String {
        guard catalog == file else { return sizes[catalog.url.path].map { L("\($0) 首") } ?? catalog.url.deletingLastPathComponent().tildePath }
        let missing = missingCount
        return L("\(items.count) 首") + (missing > 0 ? L(" · \(missing) 首未下载") : "")
    }

    func create(at url: URL, dropping: Bool = false) throws {
        let url = url.pathExtension.lowercased() == CatalogFile.pathExtension ? url : url.appendingPathExtension(CatalogFile.pathExtension)
        let place = url.deletingLastPathComponent(), name = url.deletingPathExtension().lastPathComponent
        // Never take over a folder that happens to have the same name.
        let folder = ([name, name + L(" 音乐")] + (2...99).map { L("\(name) 音乐 \($0)") })
            .map { place.appendingPathComponent($0, isDirectory: true) }.first { !fm.fileExists(atPath: $0.path) }
        guard let folder else { throw Failure(L("请换一个曲库名称")) }
        try leave(dropping)
        try open(CatalogFile.create(at: url, folder: folder).url, dropping: dropping)
    }

    /// A note or a name that can't be saved in the open catalog. The user decides whether to leave without it.
    struct Unsaved: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    private func leave(_ dropping: Bool) throws {
        do { try saveDrafts() } catch { if !dropping { throw Unsaved(reason: error.localizedDescription) } }
    }

    /// Switch only once the other catalog could be read. `dropping` leaves behind what can't be saved in this one.
    func open(_ url: URL, dropping: Bool = false) throws {
        try leave(dropping)
        let next = CatalogFile(url: url.canonical)
        let contents = try next.read()
        drafts = [:]
        naming = nil
        work?.cancel()
        work = nil
        syncing = false
        file = next
        revision += 1
        problem = nil
        scanProblem = nil
        selection = []
        scope = .all
        filter = ""
        remember()
        show(contents)
    }

    func forget(_ catalog: CatalogFile) {
        recents.removeAll { $0 == catalog }
        sizes[catalog.url.path] = nil
        defaults?.set(recents.map(\.url.path), forKey: "catalogs")
        defaults?.set(sizes, forKey: "catalogSizes")
    }

    func setFolder(_ url: URL) throws {
        try prepare()
        try file.setFolder(url)
        folder = url.canonical
        revision += 1
    }

    private func prepare() throws {
        if let problem { throw Failure(problem) }
        guard isNew else { return }
        _ = try CatalogFile.create(at: file.url, folder: folder)
        remember()
    }

    // MARK: Files

    /// Look for new, changed and missing files, one scan at a time.
    func sync(_ claims: [CatalogFile.Claim] = []) async {
        let previous = work, file = file
        let task = Task {
            await previous?.value
            // Only the last one in the row is cancelled when another catalog is opened. The files are of this one.
            guard !Task.isCancelled, file == self.file else { return }
            // An empty folder is no reason to create a catalog.
            if problem != nil || isNew && claims.isEmpty && !fm.fileExists(atPath: folder.path) { return }
            do {
                try prepare()
                var seen = revision
                syncing = true
                let known = local
                var contents = try await Task.detached {
                    try claims.isEmpty ? file.sync() : file.indexDownloads(claims, known: known)
                }.value
                // Something was edited meanwhile.
                while seen != revision, file == self.file {
                    seen = revision
                    contents = try await Task.detached { try file.read() }.value
                }
                guard !Task.isCancelled, file == self.file else { return }
                show(contents)
                scanProblem = nil
            } catch {
                // It may be about a catalog that isn't open any more.
                guard !Task.isCancelled, file == self.file else { return }
                scanProblem = (error as? CocoaError)?.code == .fileReadNoPermission
                    ? L("没有读取权限，请在系统设置里允许访问，或换一个音乐文件夹") : error.localizedDescription
            }
            syncing = false
        }
        work = task
        await task.value
    }

    /// The file downloaded from a link.
    func download(of link: URL?) -> URL? {
        guard let link else { return nil }
        let known = downloads ?? Dictionary(local.values.compactMap { track in
            track.link.map { (Discovery.recordingKey($0), track.file) }
        }, uniquingKeysWith: { first, _ in first })
        downloads = known
        return known[Discovery.recordingKey(link)]
    }

    /// The song is in the catalog, downloaded or not.
    func contains(_ link: URL?) -> Bool {
        guard let link else { return false }
        let known = recordings ?? Set(items.compactMap { $0.recording.map(Discovery.recordingKey) })
        recordings = known
        return known.contains(Discovery.recordingKey(link))
    }

    /// The audio to play for a song, nil when it isn't downloaded or its file was gone at the last scan.
    func audio(_ item: Favorite) -> URL? { item.files?.first { local[$0] != nil } }

    /// The song a file belongs to.
    func item(for file: URL?) -> Favorite? {
        guard let file else { return nil }
        return items.first { $0.files?.contains(file) == true }
    }

    /// The picture that stands for a song: that of its video on YouTube, or the one saved with its file.
    func picture(_ item: Favorite) -> URL? {
        if let known = pictures[item.id] { return known }
        let found = findPicture(item)
        pictures[item.id] = .some(found)
        return found
    }

    func coverArrived(for audio: URL) {
        guard local[audio] != nil else { return }
        for item in items where item.files?.contains(audio) == true { pictures[item.id] = nil }
        objectWillChange.send()
    }

    private func findPicture(_ item: Favorite) -> URL? {
        let file = audio(item)
        if let picture = item.recording.flatMap(Video.init)?.picture ?? file.flatMap({ local[$0]?.link }).flatMap(Video.init)?.picture { return picture }
        if let saved = file?.deletingLastPathComponent().appendingPathComponent(Engine.picture), fm.fileExists(atPath: saved.path) { return saved }
        return item.sources.first { $0.seconds == nil }?.link.flatMap(Video.init)?.picture
    }

    /// There is no audio, or it is of another version than the one the song's link leads to now.
    func needsDownload(_ item: Favorite) -> Bool {
        guard let audio = audio(item) else { return true }
        guard let link = item.recording, Video(link) != nil, let origin = local[audio]?.link else { return false }
        return !Discovery.sameRecording(link, origin)
    }

    /// Songs with every word somewhere in their names, notes, tags or sources.
    func search(_ input: String) -> [Favorite] {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return items }
        let id = Bili.id(query) ?? URL(string: query).flatMap(Video.init)?.id
        let terms = LocalTrack.normalize(id ?? query).split(whereSeparator: \.isWhitespace)
        return items.filter { item in
            let text = searchText(item)
            return terms.allSatisfy { text.contains($0) }
        }
    }

    private func searchText(_ item: Favorite) -> String {
        if let known = index[item.id] { return known }
        let files = (item.files ?? []).compactMap { local[$0]?.searchText }
        let text = ([LocalTrack.normalize(item.searchable)] + files).joined(separator: " ")
        index[item.id] = text
        return text
    }

    /// The best guesses for words that aren't all in one song, such as "上次拍雪山用的曲子".
    func closest(to input: String) -> [Favorite] {
        let words = LocalTrack.normalize(input).components(separatedBy: .alphanumerics.inverted).filter { $0.count > 1 }.prefix(15)
        let rated = items.compactMap { item -> (item: Favorite, score: Int)? in
            let text = searchText(item)
            let score = words.reduce(0) { total, word in
                if text.contains(word) { return total + 5 }
                // Chinese has no spaces. Look for parts such as 雪山.
                guard word.count > 2, word.contains(where: { !$0.isASCII }) else { return total }
                let part = Array(word.prefix(36))
                return total + zip(part, part.dropFirst()).filter { text.contains(String([$0.0, $0.1])) }.count
            }
            return score > 0 ? (item, score) : nil
        }
        return rated.sorted { $0.score > $1.score }.prefix(6).map(\.item)
    }

    // MARK: Songs

    private func commit(_ updated: [Favorite]) throws {
        if let problem { throw Failure(problem) }
        guard updated != items else { return }
        try prepare()
        try file.save(old: items, new: updated)
        items = updated
        revision += 1
        count()
        // The catalog has taken removed songs out of its playlists.
        let known = Set(updated.map(\.id))
        if playlists.contains(where: { !known.isSuperset(of: $0.songs) }) {
            for index in playlists.indices { playlists[index].songs.removeAll { !known.contains($0) } }
        }
        if !known.isSuperset(of: selection) { selection.formIntersection(known) }
    }

    // MARK: Playlists

    /// The songs the library window lists.
    var visible: [Favorite] {
        let found = search(filter)
        switch scope {
        case .all: return found
        case .missing: return found.filter { audio($0) == nil }
        case .playlist(let id):
            let shown = Set(found.map(\.id))
            return playlists.first { $0.id == id }?.songs.compactMap { shown.contains($0) ? song($0) : nil } ?? []
        }
    }

    /// The selected songs that are listed. The others can't be seen, so nothing is done to them.
    var chosen: [UUID] { selection.isEmpty ? [] : visible.map(\.id).filter(selection.contains) }

    private func save(_ updated: [Playlist]) throws {
        if let problem { throw Failure(problem) }
        guard updated != playlists else { return }
        try prepare()
        // Songs that another copy of the app added are listed after the next scan.
        playlists = try file.save(old: playlists, new: updated).map { list in
            var list = list
            list.songs.removeAll { song($0) == nil }
            return list
        }
        revision += 1
    }

    private func change(_ id: UUID, _ body: (inout Playlist) -> Void) throws {
        var updated = playlists
        guard let index = updated.firstIndex(where: { $0.id == id }) else { throw Failure(L("这个歌单已删除")) }
        body(&updated[index])
        try save(updated)
    }

    @discardableResult
    func makePlaylist(_ name: String = "", songs: [UUID] = []) throws -> UUID {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines), base = name.isEmpty ? L("新歌单") : String(name.prefix(80))
        let taken = Set(playlists.map(\.name))
        let list = Playlist(name: ([base] + (2...999).map { "\(base) \($0)" }).first { !taken.contains($0) } ?? base, songs: fresh(songs))
        try save(playlists + [list])
        return list.id
    }

    func rename(_ id: UUID, to name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { try change(id) { $0.name = String(name.prefix(80)) } }
    }

    /// The songs stay in the catalog.
    func removePlaylist(_ id: UUID) throws {
        try save(playlists.filter { $0.id != id })
        if scope == .playlist(id) { scope = .all }
    }

    /// Each song of the catalog once, without those that are in the list already.
    private func fresh(_ songs: [UUID], for list: [UUID] = []) -> [UUID] {
        var seen = Set(list)
        return songs.filter { song($0) != nil && seen.insert($0).inserted }
    }

    /// `order` is the list the songs come from. One that comes later goes behind the one it follows there.
    func put(_ songs: [UUID], in id: UUID, along order: [UUID] = []) throws {
        try change(id) { list in
            for song in fresh(songs, for: list.songs) { Playlist.insert(song, into: &list.songs, along: order) }
        }
    }

    func take(_ songs: Set<UUID>, from id: UUID) throws { try change(id) { $0.songs.removeAll(where: songs.contains) } }

    /// Put songs of a playlist in front of another of its songs, or at the end.
    func move(_ songs: Set<UUID>, before next: UUID?, in id: UUID) throws {
        try change(id) { list in
            let moved = list.songs.filter(songs.contains)
            // Dropped on itself, they go in front of what follows them.
            let target = next.flatMap { list.songs.firstIndex(of: $0) }.flatMap { list.songs[$0...].first { !songs.contains($0) } }
            list.songs.removeAll(where: songs.contains)
            list.songs.insert(contentsOf: moved, at: target.flatMap { list.songs.firstIndex(of: $0) } ?? list.songs.endIndex)
        }
    }

    // MARK: Changing songs

    func select(_ id: UUID) {
        filter = ""
        scope = .all
        selection = [id]
    }

    @discardableResult
    func add(_ favorites: [Favorite], replacing oldID: UUID? = nil) throws -> UUID {
        guard let first = favorites.first else { throw Failure(L("请先选择曲目")) }
        if let oldID {
            guard favorites.count == 1, items.contains(where: { $0.id == oldID }) else { throw Failure(L("这首歌已从曲库移除")) }
        }
        var updated = items
        var firstID = first.id
        for var incoming in favorites.reversed() {
            if let oldID, let index = updated.firstIndex(where: { $0.id == oldID }) {
                let previous = updated.remove(at: index), found = incoming
                incoming.id = previous.id
                incoming.created = previous.created
                incoming.files = previous.files
                incoming.sources = previous.sources
                incoming.note = previous.note
                incoming.tags = previous.tags
                incoming.tagged = previous.tagged
                incoming.credited = previous.credited
                incoming.absorb(found)
            }
            if let index = updated.firstIndex(where: { $0.includes(incoming) }) {
                updated[index].absorb(incoming)
                firstID = updated[index].id
            } else {
                updated.insert(incoming, at: 0)
                firstID = incoming.id
            }
        }
        try commit(updated)
        return firstID
    }

    /// Take over what differs from `original`. The rest may have changed while the user was editing.
    func edit(_ item: Favorite, from original: Favorite? = nil) throws {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { throw Failure(L("这首歌已移除")) }
        var updated = items
        let base = original ?? items[index]
        func take<T: Equatable>(_ field: WritableKeyPath<Favorite, T>) {
            if item[keyPath: field] != base[keyPath: field] { updated[index][keyPath: field] = item[keyPath: field] }
        }
        take(\.title)
        take(\.artist)
        take(\.album)
        take(\.note)
        take(\.recording)
        take(\.sources)
        take(\.files)
        take(\.tags)
        try commit(updated)
    }

    /// What the user wrote about a song, saved or not.
    func note(of item: Favorite) -> String { drafts[item.id] ?? item.note }

    /// Keep what is being written about a song, and save it after a pause.
    func write(_ note: String, for id: UUID, failed: @escaping (String) -> Void = { _ in }) {
        drafts[id] = note
        writing?.cancel()
        writing = Task {
            try? await Task.sleep(for: .seconds(0.7))
            guard !Task.isCancelled else { return }
            do { try saveNote() } catch { failed(error.localizedDescription) }
        }
    }

    /// Called before anything that ends the writing: another catalog, a closed window, or the end of the app.
    func saveDrafts() throws {
        let name = Result { try saveName() }
        try saveNote()
        try name.get()
    }

    func write(name: String?, for list: UUID) { naming = name.map { (list, $0) } }

    func saveName() throws {
        guard let naming else { return }
        if playlists.contains(where: { $0.id == naming.list }) { try rename(naming.list, to: naming.name) }
        self.naming = nil
    }

    func saveNote() throws {
        writing?.cancel()
        for (id, text) in drafts {
            if let song = song(id), song.note != text {
                var updated = song
                updated.note = text
                try edit(updated, from: song)
            }
            drafts[id] = nil
        }
    }

    func remove(_ id: UUID) throws { try remove([id]) }

    func remove(_ ids: Set<UUID>) throws {
        let next = visible.drop { !ids.contains($0.id) }.first { !ids.contains($0.id) } ?? visible.last { !ids.contains($0.id) }
        try commit(items.filter { !ids.contains($0.id) })
        if selection.isEmpty, let next { selection = [next.id] }
    }
}
