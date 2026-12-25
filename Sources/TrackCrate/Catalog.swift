import Foundation
import Combine

/// Only request catalog metadata. No artwork, preview or audio URL is used.
struct CatalogTrack: Decodable, Identifiable, Equatable {
    let trackId: Int64
    let trackName: String
    let artistName: String
    let collectionName: String?
    let trackViewUrl: String?
    let trackTimeMillis: Int?
    let releaseDate: String?

    var id: Int64 { trackId }
    var link: URL? {
        guard let raw = trackViewUrl, let parsed = URL(string: raw), parsed.scheme == "https",
              ["music.apple.com", "itunes.apple.com"].contains(parsed.host ?? "") else { return nil }
        return Discovery.from(raw)?.link
    }
    var favorite: Favorite {
        Favorite(title: trackName, artist: artistName, album: collectionName ?? "", recording: link)
    }
}

enum MusicCatalog {
    static func request(for term: String, country: String) throws -> URLRequest {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "itunes.apple.com"
        parts.path = "/search"
        parts.queryItems = [
            URLQueryItem(name: "term", value: term), URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "limit", value: "18")
        ]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw Failure("无法生成搜索地址") }
        return URLRequest(url: url, timeoutInterval: 15)
    }

    static func decode(_ data: Data) throws -> [CatalogTrack] {
        struct Reply: Decodable { var results: [CatalogTrack] }
        var ids = Set<Int64>()
        return try JSONDecoder().decode(Reply.self, from: data).results.filter {
            $0.link != nil && !$0.trackName.isEmpty && ids.insert($0.id).inserted
        }
    }

    static func search(_ term: String) async throws -> [CatalogTrack] {
        let region = Locale.current.region?.identifier ?? "US"
        let request = try request(for: term, country: region.count == 2 ? region : "US")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw Failure("暂时无法访问 Apple 音乐目录，请稍后重试")
        }
        return try decode(data)
    }
}

@MainActor
final class CatalogSearch: ObservableObject {
    @Published var query = "" {
        didSet { if oldValue != query { reset() } }
    }
    @Published private(set) var rows: [CatalogTrack] = []
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var matching: Favorite?
    private var task: Task<Void, Never>?
    private let lookup: (String) async throws -> [CatalogTrack]

    init(lookup: @escaping (String) async throws -> [CatalogTrack] = MusicCatalog.search) {
        self.lookup = lookup
    }

    func prepare(_ text: String, matching item: Favorite? = nil) {
        reset()
        matching = item
        query = text
    }

    func reset() {
        task?.cancel()
        task = nil
        busy = false
        message = ""
        rows = []
    }

    func submit() {
        reset()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        guard term.count <= 200, term.range(of: #"(?i)https?://"#, options: .regularExpression) == nil else {
            message = "请输入歌名和艺人。视频链接可直接粘贴到悬浮窗收藏。"
            return
        }
        busy = true
        task = Task { [weak self, lookup] in
            do {
                let found = try await lookup(term)
                guard let self, !Task.isCancelled else { return }
                self.rows = found
                if found.isEmpty { self.message = "没有找到匹配的曲目，试试简化歌名或补充艺人。" }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.message = "搜索失败，\(error.localizedDescription)"
            }
            self?.busy = false
        }
    }
}
