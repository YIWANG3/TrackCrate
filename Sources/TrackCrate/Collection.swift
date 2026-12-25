import Foundation
import Combine

/// A discovery can outlive the video it came from. Keep the original cue even
/// when the user later picks a recording on a different service.
struct Discovery: Codable, Hashable {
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
        if let range = trimmed.range(of: #"(?i)https?://[^\s<>\x22，。！？）」】]+"#, options: .regularExpression) {
            token = String(trimmed[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;)"))
            guard let found = URL(string: token), webURL(found) else { return nil }
            url = found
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
        let youtubeID = Engine.videoID(url)
        let biliID = ["www.bilibili.com", "m.bilibili.com", "bilibili.com"].contains(host)
            ? Bili.id(host + url.path) : nil
        if let id = youtubeID {
            canonical = URL(string: youtube + id)!
        } else if let id = biliID {
            let page = value("p").flatMap(Int.init).flatMap { $0 > 1 ? "?p=\($0)" : nil } ?? ""
            canonical = URL(string: "https://www.bilibili.com/video/\(id)/" + page)!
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

    static func sameRecording(_ a: URL?, _ b: URL?) -> Bool {
        guard let a, let b else { return false }
        if a == b { return true }
        guard let id = appleSongID(a) else { return false }
        return id == appleSongID(b)
    }

    var destination: URL? {
        guard let link, Self.webURL(link) else { return nil }
        guard let seconds, Engine.videoID(link) != nil || link.host == "www.bilibili.com" else { return link }
        return link.appending(queryItems: [URLQueryItem(name: "t", value: String(seconds))])
    }

    var platform: String {
        switch link?.host?.lowercased() {
        case "www.youtube.com": return "YouTube"
        case "www.bilibili.com", "b23.tv": return "哔哩哔哩"
        case "open.spotify.com": return "Spotify"
        case "music.apple.com": return "Apple Music"
        default: return link?.host ?? (seconds == nil ? "找歌线索" : "粘贴的歌单")
        }
    }
}

struct Favorite: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var artist = ""
    var album = ""
    var note = ""
    var recording: URL?
    var sources: [Discovery] = []
    var files: [URL]?
    var created = Date()

    var primaryURL: URL? { recording ?? sources.first?.destination }

    static func bookmark(_ source: Discovery) -> Favorite {
        let identifier = source.link.flatMap(Engine.videoID) ?? source.link?.lastPathComponent ?? ""
        let fallback = [source.platform, identifier].filter { !$0.isEmpty && $0 != "/" }.joined(separator: " · ")
        let title = Bili.query(source.caption.replacingOccurrences(of: "：", with: ":"))
        return Favorite(title: title.isEmpty ? fallback : title, sources: [source])
    }

    static func cue(_ line: String, from source: Discovery?) -> Favorite {
        let normalized = line.replacingOccurrences(of: "：", with: ":")
        let cue = Discovery(link: source?.link, seconds: Discovery.timestamp(normalized) ?? source?.seconds, caption: line)
        return Favorite(title: Bili.query(normalized), sources: [cue])
    }

    func matches(_ filter: String) -> Bool {
        let values = [title, artist, album, note, recording?.absoluteString ?? ""] + sources.flatMap {
            [$0.caption, $0.platform, $0.destination?.absoluteString ?? "", $0.seconds.map(Discovery.clock) ?? ""]
        }
        let haystack = values.joined(separator: " ")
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
}

enum CollectionSection { case catalog, finder, archive }

@MainActor
final class TrackCollection: ObservableObject {
    nonisolated static var defaultFile: URL {
        URL.applicationSupportDirectory.appending(path: "TrackCrate/collection.json")
    }
    private let file: URL
    @Published private(set) var items: [Favorite] = []
    @Published private(set) var problem: String?
    @Published var section: CollectionSection = .catalog
    @Published var selection: UUID?
    @Published var filter = ""

    init(file: URL = TrackCollection.defaultFile) {
        self.file = file
        load()
    }

    func load() {
        do {
            if fm.fileExists(atPath: file.path) {
                let rows = try JSONDecoder().decode([Favorite].self, from: Data(contentsOf: file))
                guard Set(rows.map(\.id)).count == rows.count, rows.allSatisfy({ item in
                    (item.files?.allSatisfy { $0.isFileURL } ?? true) &&
                    (item.recording.map(Discovery.webURL) ?? true) &&
                    item.sources.allSatisfy { $0.link.map(Discovery.webURL) ?? true }
                }) else { throw Failure("收藏数据无效") }
                items = rows
            } else { items = [] }
            problem = nil
        } catch {
            problem = "无法读取收藏，原文件已保留。\(error.localizedDescription)"
        }
    }

    private func commit(_ updated: [Favorite]) throws {
        if let problem { throw Failure(problem) }
        guard updated != items else { return }
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(updated)
        try data.write(to: file, options: .atomic)
        items = updated
    }

    func select(_ id: UUID?) {
        filter = ""
        selection = id
    }

    @discardableResult
    func add(_ favorites: [Favorite], replacing oldID: UUID? = nil) throws -> UUID {
        guard let first = favorites.first else { throw Failure("请选择要收藏的曲目") }
        if let oldID {
            guard favorites.count == 1, items.contains(where: { $0.id == oldID }) else { throw Failure("原收藏已移除") }
        }
        var updated = items
        var firstID = first.id
        for var incoming in favorites.reversed() {
            if let oldID, let index = updated.firstIndex(where: { $0.id == oldID }) {
                let previous = updated.remove(at: index)
                incoming.id = previous.id
                incoming.created = previous.created
                incoming.files = previous.files
                incoming.sources = previous.sources
                incoming.note = previous.note
            }
            if let index = updated.firstIndex(where: { $0.includes(incoming) }) {
                var existing = updated[index]
                if existing.recording == nil, incoming.recording != nil {
                    existing.recording = incoming.recording
                    existing.title = incoming.title
                    existing.artist = incoming.artist
                    existing.album = incoming.album
                }
                for file in incoming.files ?? [] where !(existing.files ?? []).contains(file) {
                    existing.files = (existing.files ?? []) + [file]
                }
                for source in incoming.sources where !existing.sources.contains(source) && (source.link == nil || !existing.hasRecording(source.link) || source.seconds != nil) {
                    existing.sources.append(source)
                }
                if !incoming.note.isEmpty && incoming.note != existing.note {
                    existing.note = [existing.note, incoming.note].filter { !$0.isEmpty }.joined(separator: "\n")
                }
                updated[index] = existing
                firstID = existing.id
            } else {
                updated.insert(incoming, at: 0)
                firstID = incoming.id
            }
        }
        try commit(updated)
        return firstID
    }

    func edit(_ item: Favorite) throws {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { throw Failure("这首歌已移除") }
        var updated = items
        updated[index] = item
        try commit(updated)
    }

    func remove(_ id: UUID) throws {
        try commit(items.filter { $0.id != id })
        if selection == id { selection = items.first?.id }
    }
}
