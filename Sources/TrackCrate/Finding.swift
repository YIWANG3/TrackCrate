import Foundation

enum FindIntent: String, CaseIterable {
    case identify = "找原曲"
    case similar = "找相似"
    case memory = "找曲库"
    case playlist = "核对歌单"
}

/// Intentionally contains no notes, URLs, timestamps or file references.
struct SavedReference: Hashable {
    let artist: String
    let title: String

    init?(_ item: Favorite) {
        let artist = SongClues.sanitized(item.artist, limit: 85)
        guard item.recording != nil, !artist.isEmpty else { return nil }
        self.artist = artist
        self.title = SongClues.sanitized(item.title, limit: 100)
    }

    var display: String { artist + " · " + title }

    static func frequentArtists(in items: [Favorite]) -> [Self] {
        let refs = items.compactMap(Self.init)
        let byArtist = Dictionary(grouping: refs) { $0.artist.lowercased() }
        var seen = Set<String>()
        return Array(refs.filter { seen.insert($0.artist.lowercased()).inserted }.sorted {
            (byArtist[$0.artist.lowercased()]?.count ?? 0) > (byArtist[$1.artist.lowercased()]?.count ?? 0)
        }.prefix(3))
    }
}

extension Discovery {
    /// Timeline numbers locate excerpts in the source video. They never
    /// describe the runtime of the complete recording in the music catalog.
    var timelineLabel: String {
        let name = SongClues.sanitized(Bili.query(caption.replacingOccurrences(of: "：", with: ":")), limit: 130)
        guard let seconds else { return name }
        return "视频 \(Self.clock(seconds)) 起 · \(name)"
    }
}

struct SongClues: Equatable {
    var intent: FindIntent = .identify
    var question = ""
    var evidence = ""
    var address = "" {
        didSet { if address != oldValue { video = nil } }
    }
    var video: VideoClues?
    var position = ""
    var keywords = ""
    var references: [SavedReference] = []
    var seeds: [SavedReference] { intent == .similar ? Array(references.prefix(3)) : [] }

    static func sanitized(_ value: String, limit: Int) -> String {
        String(value.replacingOccurrences(of: #"(?i)(?:https?|file)://[^\s]+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    init(_ text: String = "", item: Favorite? = nil) {
        let origin = item?.sources.first ?? Discovery.from(text)
        address = origin?.link?.absoluteString ?? ""
        position = origin?.seconds.map(Discovery.clock) ?? ""
        if let item {
            question = [item.title, item.artist].filter { !$0.isEmpty }.joined(separator: " ")
            evidence = origin?.caption ?? ""
        } else if text.contains("\n") {
            let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && Discovery.from($0) == nil }
            if let first = lines.first, Discovery.timestamp(first) == nil || first.contains("？") || first.contains("?") {
                question = first
                evidence = lines.dropFirst().joined(separator: "\n")
            } else { evidence = lines.joined(separator: "\n") }
        } else {
            question = origin?.caption ?? text
        }
    }

    var source: Discovery? { Discovery.from(address) }
    var seconds: Int? {
        Discovery.timestamp(position) ?? Discovery.timestamp(question) ?? source?.seconds
    }
    var videoSource: VideoSource? { intent == .memory ? nil : VideoSource(source) }
    private func timeline(_ lines: [String]) -> [Discovery] {
        let base = source?.link
        return lines.compactMap { line -> Discovery? in
            let text = line.replacingOccurrences(of: "：", with: ":").trimmingCharacters(in: .whitespaces)
            guard let time = Discovery.timestamp(text), !Bili.query(text).isEmpty else { return nil }
            return Discovery(link: base, seconds: time, caption: text)
        }.sorted { ($0.seconds ?? 0) < ($1.seconds ?? 0) }
    }

    var manualCues: [Discovery] { timeline(evidence.components(separatedBy: .newlines)) }
    var cues: [Discovery] {
        let entered = manualCues
        return entered.isEmpty ? timeline(video?.rows ?? []) : entered
    }
    var activeCue: Discovery? {
        guard intent != .playlist, let seconds, !outsideVideo else { return nil }
        return cues.last { ($0.seconds ?? 0) <= seconds }
    }
    var outsideVideo: Bool {
        guard let duration = video?.duration, duration > 0, let seconds else { return false }
        return seconds >= duration
    }
    var conflictingCue: Discovery? {
        guard let cue = activeCue, let time = cue.seconds else { return nil }
        let sameTime = cues + (manualCues.isEmpty ? [] : timeline(video?.rows ?? []))
        return sameTime.first { $0.seconds == time &&
            Bili.query($0.caption).localizedCaseInsensitiveCompare(Bili.query(cue.caption)) != .orderedSame }
    }
    var timeWarning: String? {
        guard intent == .identify else { return nil }
        if outsideVideo { return "时间点超出这一段视频的时长，请检查分 P 和时间。" }
        if let other = conflictingCue { return "同一时间还有另一条标注「\(other.caption)」，请核对。" }
        if seconds == nil && cues.count > 1 { return "有多个时间点，请选一段，或切换到“核对歌单”。" }
        if seconds != nil && !cues.isEmpty && activeCue == nil { return "这个时间点早于首条标注，暂时无法定位。" }
        return nil
    }
    var origin: Discovery? {
        if let activeCue {
            return Discovery(link: activeCue.link, seconds: seconds, caption: activeCue.caption)
        }
        let hint = [question, String(evidence.prefix(150)), video?.title ?? ""].first { !$0.isEmpty } ?? ""
        if source == nil && seconds == nil && hint.isEmpty { return nil }
        return Discovery(link: source?.link, seconds: seconds, caption: hint)
    }
    var defaultTerm: String {
        if !seeds.isEmpty { return "" }
        if let activeCue { return Self.sanitized(Bili.query(activeCue.caption), limit: 140) }
        if let video, cues.isEmpty && !video.song.isEmpty { return video.song }
        if seconds == nil && cues.count == 1, let cue = cues.first {
            return Self.sanitized(Bili.query(cue.caption), limit: 140)
        }
        let simple = Bili.query(Self.sanitized(question, limit: 100).replacingOccurrences(of: "：", with: ":"))
        if simple.isEmpty, let video, video.rows.isEmpty && video.title.count <= 85 { return video.title }
        // Keep request phrasing and version details for local ranking. An
        // explicit quoted song name is a more useful, smaller catalog query.
        if let title = simple.firstMatch(of: /《([^《》]+)》/) {
            let prefix = String(simple[..<title.range.lowerBound])
                .replacingOccurrences(of: #"^(?:能不能|请|麻烦|帮我|我想|帮忙|找一下|找|听|搜|\s)+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "的，,：:")))
            let artist = prefix.count <= 30 && !prefix.contains("版") && !prefix.contains("视频") &&
                prefix.range(of: #"(?:19|20)\d{2}"#, options: .regularExpression) == nil ? prefix : ""
            return [String(title.1), artist].filter { !$0.isEmpty }.joined(separator: " ")
        }
        if let split = simple.firstIndex(where: { "，,".contains($0) }),
           simple[split...].range(of: #"(?i)现场|現場|版|混音|翻唱|\blive\b|remix|acoustic"#, options: .regularExpression) != nil {
            let base = String(simple[..<split]).trimmingCharacters(in: .whitespaces)
            if !base.isEmpty && !base.hasPrefix("帮我") { return base }
        }
        guard simple.count <= 65, !simple.contains("\n"), !simple.contains("？"),
              !simple.contains("?"), !simple.hasPrefix("帮我"), !simple.hasPrefix("找一") else { return "" }
        return simple
    }
    var term: String {
        let value = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? defaultTerm : value
    }
    var sourceOnly: Bool {
        intent == .identify && source != nil && video == nil && [question, evidence, keywords].allSatisfy {
            Bili.query(Self.sanitized($0, limit: 350).replacingOccurrences(of: "：", with: ":")).isEmpty
        }
    }
    var validation: String? {
        if intent == .memory {
            return question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "请输入曲库关键词。" : nil
        }
        if !address.isEmpty && source == nil { return "请输入有效的网页链接或 BV 号。" }
        if intent != .playlist && !position.isEmpty && (position.wholeMatch(of: /(?:\d{1,2}[:：])?\d{1,3}[:：][0-5]\d/) == nil) {
            return "时间点格式应为 03:42 或 01:03:42。"
        }
        if intent == .playlist && cues.isEmpty { return "请粘贴带时间点的歌单。" }
        if intent == .identify && outsideVideo { return timeWarning }
        if sourceOnly || video != nil || !seeds.isEmpty { return nil }
        if [question, evidence, keywords].allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return "请补充歌名、画面文字或歌单。只用链接无法判断是哪首。"
        }
        return nil
    }

    var matchedExcerpt: String {
        var sections = [String]()
        if let video {
            let details = [video.label, video.title, video.song].filter { !$0.isEmpty }
            sections.append(details.joined(separator: " · "))
        }
        if let warning = timeWarning { sections.append(warning) }
        if let cue = activeCue {
            let rows = cues
            let index = rows.firstIndex(of: cue) ?? 0
            if !manualCues.isEmpty { sections.append("手动提供的时间轴") }
            if index > 0 { sections.append("上一条 · " + rows[index - 1].timelineLabel) }
            sections.append("当前片段 · " + cue.timelineLabel)
            if index + 1 < rows.count { sections.append("下一条 · " + rows[index + 1].timelineLabel) }
            sections += evidence.components(separatedBy: .newlines).filter { Discovery.timestamp($0) == nil }
        } else {
            sections += evidence.components(separatedBy: .newlines).filter { Discovery.timestamp($0) == nil }
            sections += cues.prefix(6).map(\.timelineLabel)
        }
        return Self.sanitized(sections.joined(separator: "\n"), limit: 1500)
    }

    var batch: [Discovery] {
        var seen = Set<String>()
        return cues.filter { seen.insert(Bili.query($0.caption).lowercased()).inserted }
    }

    func localMatches(in items: [Favorite]) -> [Favorite] {
        let cue = intent == .memory ? nil : origin
        let words = [question, intent == .memory ? "" : term].joined(separator: " ").components(separatedBy: .alphanumerics.inverted)
            .filter { $0.count > 1 }.prefix(15)
        let result = items.compactMap { item -> (Favorite, Int)? in
            if let cue, cue.link != nil && item.includes(.bookmark(cue)) { return (item, 1000) }
            let score = words.reduce(0) { total, word in
                if item.matches(word) { return total + 5 }
                // Chinese descriptions rarely contain spaces. Look up tags such as 雪山 and 航拍.
                if word.count > 2 && word.contains(where: { !$0.isASCII }) {
                    let prefix = Array(word.prefix(36))
                    let hits = zip(prefix, prefix.dropFirst()).filter { item.matches(String([$0.0, $0.1])) }.count
                    return total + hits
                }
                return total
            }
            return score > 0 ? (item, score) : nil
        }
        return result.sorted { $0.1 > $1.1 }.prefix(6).map(\.0)
    }
}

struct FindingOption: Identifiable {
    let id: String
    let track: Favorite
    var local = false
    var cue: Discovery?
    var year = ""
    var duration = ""
    var confirmed = false
    var fit = RecordingFit()

    private var version: String {
        [track.artist, track.album, year].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var metadata: String {
        [version, duration].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var publicFields: [String: String] {
        var data = ["id": id, "title": SongClues.sanitized(track.title, limit: 140),
                    "version": SongClues.sanitized(version, limit: 180)]
        if !duration.isEmpty { data["recordingDuration"] = duration }
        if let cue { data["cue"] = cue.timelineLabel }
        return data
    }
}

struct FindingDecision {
    var picks: [String] = []
    var reasons: [String: String] = [:]
    var question = ""
    var next = ""

    static func from(_ json: Object, candidates: [FindingOption], intent: FindIntent = .identify) -> FindingDecision {
        var decision = FindingDecision()
        var seen = Set<String>()
        var selectedCues = Set<Discovery>()
        for pick in json["picks"] as? [Object] ?? [] {
            guard let id = pick["id"] as? String,
                  let candidate = candidates.first(where: { $0.id == id && !$0.fit.excluded }),
                  seen.insert(id).inserted, let reason = pick["reason"] as? String else { continue }
            let clean = SongClues.sanitized(reason, limit: 145)
            guard !clean.isEmpty else { continue }
            if let cue = candidate.cue {
                guard selectedCues.insert(cue).inserted else { continue }
            } else if decision.picks.count >= 3 { break }
            decision.picks.append(id)
            if (intent == .identify || intent == .playlist) &&
                RecordingRanker.unverifiedVersion(in: clean, track: candidate.track) {
                decision.reasons[id] = "建议核对这条曲目。现有资料不足以确认具体录音版本。"
            } else {
                decision.reasons[id] = clean
            }
        }
        decision.question = SongClues.sanitized(json["question"] as? String ?? "", limit: 160)
        if let next = json["next"] as? String, next.count <= 90, !next.contains("://"), !next.contains("\n") {
            decision.next = next.trimmingCharacters(in: .whitespaces)
        }
        if decision.picks.isEmpty && decision.question.isEmpty && decision.next.isEmpty {
            decision.question = "当前证据不足，请补充艺人、歌词以外的画面信息或演出年份。"
        }
        return decision
    }

    static let instruction = """
    根据用户选择的目标核对音乐。仅可选给定编号，不得创造链接，不把相似曲当成原曲。
    找原曲时先核对时间段，再核对艺人、别名、年份和录音室、演唱会、翻唱、混音版本。
    videoPosition 是视频内的目标位置。歌单中的时间是片段在视频里的起点，当前片段已由程序定位。
    只有 recordingDuration 是整首曲目的时长。视频可能剪辑过，不得把时间点或相邻片段的间隔与整首时长比较。
    不要把上一条或下一条的版本标签套用到当前片段。缺少版本标签时，只能说明曲名与艺人的关联，不得假定是原版、原唱或录音室版。中外文别名可结合艺人判断，证据有限时须写明。
    歌曲的发行年份不代表演出年份。如果时间轴冲突、无法确定场次、所要求的版本缺少证据，说明缺口并追问，避免猜测。
    找曲库时只看给出的本地候选。找相似时参考曲目仅代表偏好，不要推荐同曲重发，注明依据和无法确认的特性。
    若仅有同一艺人且不符合要求，可在 next 给出另一位艺人的一个具体曲名供目录补查。
    普通任务选零到三个，歌单任务每个 cue 最多选一条。有依据才选，写中文短理由并明确不确定之处。
    缺少候选则在 next 给一条用于检索目录的短关键词（曲名、艺人、版本），或在 question 给一条最有用的追问。
    没有候选时 picks 必须为空。不要复述输入或生成歌词。仅返回
    {"picks":[{"id":"C1","reason":"选择依据"}],"question":"","next":""}
    """
}
