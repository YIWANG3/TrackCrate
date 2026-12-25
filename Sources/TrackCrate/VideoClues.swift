import Foundation

/// Only a parsed video identifier goes to the platform. Never pass a pasted URL,
/// its tracking parameters or a local path to an extractor.
enum VideoSource: Equatable, Hashable {
    case youtubeID(String)
    case bili(String, page: Int)

    init?(_ discovery: Discovery?) {
        guard let url = discovery?.link else { return nil }
        if let id = Engine.videoID(url) {
            self = .youtubeID(id)
        } else if url.host == "www.bilibili.com", let id = Bili.id(url.absoluteString) {
            let page = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "p" }?.value.flatMap(Int.init)
            self = .bili(id, page: page ?? 1)
        } else { return nil }
    }

    func read() async throws -> VideoClues {
        switch self {
        case let .bili(id, page):
            if page == 1, let file = Bundle.main.url(forResource: id, withExtension: "txt", subdirectory: "Playlists"),
               let saved = try? String(contentsOf: file, encoding: .utf8) {
                let rows = VideoClues.timed(saved)
                if !rows.isEmpty { return VideoClues(label: "随附歌单", rows: rows) }
            }
            let view = try await Bili.request("web-interface/view?bvid=" + id, bv: id)
            try Task.checkCancellation()
            var result = try VideoClues.bili(view: view, page: page)
            // Comments and the overall description can refer to any part of a
            // multi-part video. Keep the requested part separate.
            guard page == 1, (view["pages"] as? [Object] ?? []).count <= 1,
                  result.rows.count < 3, let aid = view["aid"] as? NSNumber else { return result }
            let path = "v2/reply?type=1&sort=2&ps=20&pn=1&oid=" + aid.stringValue
            if let data = try? await Bili.request(path, bv: id) {
                result.considerComments(Bili.messages(data))
            }
            try Task.checkCancellation()
            return result
        case let .youtubeID(id):
            let tools = Tools()
            if tools.find("yt-dlp") != nil {
                let engine = Engine(tools: tools, backend: "", root: fm.temporaryDirectory, report: { _ in })
                let result = try? await withTaskCancellationHandler {
                    try await Task.detached {
                        let text = try engine.run("yt-dlp", Self.metadataArguments(id), timeout: 18)
                        return try VideoClues.youtubeMetadata(engine.parse(text))
                    }.value
                } onCancel: { engine.cancellation.cancel() }
                try Task.checkCancellation()
                if let result { return result }
            }
            // The title is still useful on machines without a metadata extractor.
            var parts = URLComponents(string: "https://www.youtube.com/oembed")!
            parts.queryItems = [URLQueryItem(name: "url", value: youtube + id), URLQueryItem(name: "format", value: "json")]
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: parts.url!, timeoutInterval: 8))
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let info = try JSONSerialization.jsonObject(with: data) as? Object else {
                throw Failure("无法读取 YouTube 公开标题，可以粘贴歌单或从截图识别。")
            }
            return try VideoClues.youtubeMetadata(info)
        }
    }

    static func metadataArguments(_ id: String) -> [String] {
        ["--ignore-config", "--no-playlist", "--no-plugin-dirs", "--simulate", "--skip-download",
         "--no-cache-dir", "--extractor-args", "youtube:skip=hls,dash", "--no-check-formats",
         "--ignore-no-formats-error", "--socket-timeout", "6", "--retries", "0", "--extractor-retries", "0",
         "--print", "%(.{title,track,artist,chapters,description})j", "--", youtube + id]
    }
}

struct VideoClues: Equatable {
    var label: String
    var title = ""
    var song = ""
    var rows: [String] = []
    var duration: Int?

    static func timed(_ text: String) -> [String] {
        // Keep repeated titles at different times. They matter when locating
        // a reprise. Batch search is responsible for avoiding duplicate lookups.
        var seen = Set<String>()
        return String(text.prefix(32_000)).components(separatedBy: .newlines).compactMap {
            let line = SongClues.sanitized($0, limit: 180).replacingOccurrences(of: "：", with: ":")
            guard Discovery.timestamp(line) != nil, !Bili.query(line).isEmpty, line.count < 140,
                  seen.insert(line).inserted else { return nil }
            return line
        }
    }

    static func bili(view: Object, page: Int) throws -> Self {
        var title = SongClues.sanitized(view["title"] as? String ?? "", limit: 170)
        let parts = view["pages"] as? [Object] ?? []
        if page > 1 || parts.count > 1 {
            guard let part = parts.first(where: { $0["page"] as? Int == page }) else {
                throw Failure("找不到第 \(page) P，请检查视频链接。")
            }
            let name = SongClues.sanitized(part["part"] as? String ?? "", limit: 140)
            if !name.isEmpty { title = name }
            return VideoClues(label: "B 站第 \(page) P 标题", title: title,
                              song: singleSong(title), duration: part["duration"] as? Int)
        }
        let rows = timed(view["desc"] as? String ?? "")
        return VideoClues(label: rows.isEmpty ? "B 站标题" : "B 站简介", title: title,
                          song: singleSong(title), rows: rows, duration: view["duration"] as? Int)
    }

    private static func singleSong(_ title: String) -> String {
        let titles = Bili.titleRows(title)
        return titles.count == 1 ? titles[0] : ""
    }

    mutating func considerComments(_ comments: [String]) {
        for text in comments.prefix(60) {
            let candidate = Self.timed(text)
            guard candidate.count >= 3, candidate.count > rows.count else { continue }
            label = "B 站公开评论"
            rows = candidate
        }
    }

    static func youtubeMetadata(_ info: Object) throws -> Self {
        let title = SongClues.sanitized(info["title"] as? String ?? "", limit: 170)
        let track = SongClues.sanitized(info["track"] as? String ?? "", limit: 100)
        let artist = SongClues.sanitized(info["artist"] as? String ?? "", limit: 75)
        let song = track.isEmpty ? singleSong(title) : [track, artist].filter { !$0.isEmpty }.joined(separator: " ")
        let desc = timed(info["description"] as? String ?? "")
        let parts = info["chapters"] as? [Object] ?? []
        let chapters: [String] = parts.prefix(350).compactMap { chapter in
            guard let start = chapter["start_time"] as? NSNumber, (0..<360000).contains(start.intValue),
                  let name = chapter["title"] as? String else { return nil }
            let text = SongClues.sanitized(name, limit: 120)
            return text.isEmpty ? nil : Discovery.clock(start.intValue) + " " + text
        }
        guard !title.isEmpty || !song.isEmpty || !desc.isEmpty || !chapters.isEmpty else {
            throw Failure("视频没有可用的公开文字。")
        }
        if !desc.isEmpty && desc.count >= chapters.count {
            return Self(label: "YouTube 简介", title: title, song: song, rows: desc)
        }
        return Self(label: chapters.isEmpty ? "YouTube 标题" : "YouTube 章节",
                    title: title, song: song, rows: chapters)
    }
}
