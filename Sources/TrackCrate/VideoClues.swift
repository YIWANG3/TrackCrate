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

    func read(engine: Engine, at seconds: Int?) async throws -> VideoClues {
        switch self {
        case let .bili(id, page):
            if page == 1, let file = Bundle.main.url(forResource: id, withExtension: "txt", subdirectory: "Playlists"),
               let saved = try? String(contentsOf: file, encoding: .utf8) {
                let rows = VideoClues.timed(saved)
                if !rows.isEmpty { return VideoClues(label: L("随附歌单"), rows: rows) }
            }
            let view = try await Bili.read(.info, id, engine: engine)
            try Task.checkCancellation()
            var result = try VideoClues.bili(view: view, page: page)
            // Public comments and bili-cli's first-part subtitles cannot be
            // attributed to a specific part of a multipart upload.
            guard page == 1, (view["pages"] as? [Object] ?? []).count <= 1 else { return result }
            if result.rows.count < 3, let data = try? await Bili.read(.comments, id, engine: engine)["comments"] as? Object {
                result.considerComments(Bili.messages(data))
            }
            try Task.checkCancellation()
            if let seconds, result.needsCaptions(at: seconds),
               let data = try? await Bili.read(.subtitles, id, engine: engine) {
                result.captions = Caption.near(data["items"] as? [Object] ?? [], at: seconds)
            }
            try Task.checkCancellation()
            return result
        case let .youtubeID(id):
            if engine.tools.find("yt-dlp") != nil {
                do {
                    return try await withTaskCancellationHandler {
                        try await Task.detached {
                            let info = try engine.session.perform(.youtube) {
                                let text = try engine.run("yt-dlp", Self.metadataArguments(id, captions: seconds != nil), timeout: 18)
                                return try engine.parse(text)
                            }
                            var result = try VideoClues.youtubeMetadata(info)
                            if let seconds, result.needsCaptions(at: seconds), let address = Caption.track(info) {
                                let vtt = try? engine.session.perform(.youtube) {
                                    try engine.run("curl", ["-q", "-fsS", "--proto", "=https", "--max-filesize", "4000000",
                                                             "--max-time", "9", "--", address.absoluteString], timeout: 10)
                                }
                                try engine.cancellation.check()
                                if let vtt { result.captions = Caption.vtt(vtt, at: seconds) }
                            }
                            return result
                        }.value
                    } onCancel: { engine.cancellation.cancel() }
                } catch let failure as SiteFailure { throw failure }
                catch { try Task.checkCancellation(); try engine.cancellation.check() }
            }
            // The title is still useful on machines without a metadata extractor.
            var parts = URLComponents(string: "https://www.youtube.com/oembed")!
            parts.queryItems = [URLQueryItem(name: "url", value: youtube + id), URLQueryItem(name: "format", value: "json")]
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: parts.url!, timeoutInterval: 8))
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let info = try JSONSerialization.jsonObject(with: data) as? Object else {
                throw Failure(L("无法读取 YouTube 公开标题，可以粘贴歌单或从截图识别。"))
            }
            return try VideoClues.youtubeMetadata(info)
        }
    }

    static func metadataArguments(_ id: String, captions: Bool = false) -> [String] {
        let extra = captions ? ",language,subtitles,automatic_captions" : ""
        return ["--ignore-config", "--no-playlist", "--no-plugin-dirs", "--simulate", "--skip-download",
         "--no-cache-dir", "--extractor-args", "youtube:skip=hls,dash", "--no-check-formats",
         "--ignore-no-formats-error", "--socket-timeout", "6", "--retries", "0", "--extractor-retries", "0",
         "--print", "%(.{title,track,artist,chapters,description,duration\(extra)})j", "--", youtube + id]
    }
}

struct VideoClues: Equatable {
    var label: String
    var title = ""
    var song = ""
    var rows: [String] = []
    var duration: Int?
    // Spoken commentary can be evidence. It is never a verified track list.
    var captions: [String] = []

    func needsCaptions(at seconds: Int) -> Bool {
        guard song.isEmpty, duration.map({ $0 <= 0 || seconds < $0 }) ?? true else { return false }
        return !rows.contains { (Discovery.timestamp($0) ?? Int.max) <= seconds }
    }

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
                throw Failure(L("找不到第 \(page) P，请检查视频链接。"))
            }
            let name = SongClues.sanitized(part["part"] as? String ?? "", limit: 140)
            if !name.isEmpty { title = name }
            return VideoClues(label: L("B 站第 \(page) P 标题"), title: title,
                              song: singleSong(title), duration: part["duration"] as? Int)
        }
        let rows = timed(view["desc"] as? String ?? "")
        return VideoClues(label: rows.isEmpty ? L("B 站标题") : L("B 站简介"), title: title,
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
            label = L("B 站公开评论")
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
            throw Failure(L("视频没有可用的公开文字。"))
        }
        let duration = (info["duration"] as? NSNumber)?.intValue
        if !desc.isEmpty && desc.count >= chapters.count {
            return Self(label: L("YouTube 简介"), title: title, song: song, rows: desc, duration: duration)
        }
        return Self(label: chapters.isEmpty ? L("YouTube 标题") : L("YouTube 章节"),
                    title: title, song: song, rows: chapters, duration: duration)
    }
}

enum Caption {
    /// Pick exactly one VTT from the metadata already fetched. A translated
    /// version can have the same language code as an original automatic track.
    static func track(_ info: Object) -> URL? {
        let original = (info["language"] as? String ?? "").lowercased()
        var best: (score: Int, url: URL)?
        for key in ["subtitles", "automatic_captions"] {
            guard let tracks = info[key] as? Object else { continue }
            for lang in tracks.keys.sorted() where lang != "live_chat" {
                let language = lang.lowercased().replacingOccurrences(of: "-orig", with: "")
                for row in tracks[lang] as? [Object] ?? [] where row["ext"] as? String == "vtt" {
                    guard let address = row["url"] as? String, let url = URL(string: address),
                          url.scheme == "https", ["www.youtube.com", "youtube.com"].contains(url.host),
                          url.user == nil, url.password == nil, url.port == nil, url.path == "/api/timedtext" else { continue }
                    let translated = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "tlang" } == true
                    let quality = translated ? 3 : key == "subtitles" ? 0 : (lang.hasSuffix("-orig") || language == original ? 1 : 2)
                    let preference = language.hasPrefix("zh") ? 0 : language == original ? 1 : language.hasPrefix("en") ? 2 : 3
                    let score = quality * 4 + preference
                    if score < (best?.score ?? Int.max) { best = (score, url) }
                }
            }
        }
        return best?.url
    }

    static func vtt(_ text: String, at seconds: Int) -> [String] {
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        let cues: [Object] = blocks.compactMap { block in
            let lines = block.components(separatedBy: "\n")
            guard let i = lines.firstIndex(where: { $0.contains(" --> ") }) else { return nil }
            let parts = lines[i].split(separator: " ")
            guard parts.count >= 3, parts[1] == "-->", let start = Engine.seconds(String(parts[0])),
                  let end = Engine.seconds(String(parts[2])) else { return nil }
            return ["from": start, "to": end, "content": lines.dropFirst(i + 1).joined(separator: " ")]
        }
        return near(cues, at: seconds)
    }

    static func near(_ cues: [Object], at seconds: Int) -> [String] {
        let point = Double(seconds)
        var seen = Set<String>(), nearby = [(time: Double, text: String)]()
        for cue in cues {
            guard let start = (cue["from"] as? NSNumber)?.doubleValue, let end = (cue["to"] as? NSNumber)?.doubleValue,
                  start >= 0, end >= start, end >= point - 30, start <= point + 30, let raw = cue["content"] as? String else { continue }
            let text = SongClues.sanitized(Engine.plain(raw), limit: 120)
            guard !text.isEmpty, seen.insert(text).inserted else { continue }
            nearby.append((start, text))
        }
        return nearby.sorted { abs($0.time - point) < abs($1.time - point) }.prefix(8)
            .sorted { $0.time < $1.time }.map { Discovery.clock(Int($0.time)) + " " + $0.text }
    }
}
