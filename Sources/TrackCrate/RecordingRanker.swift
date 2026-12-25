import Foundation

// Rank the catalog's metadata, never infer the contents of a recording.
// A missing tag is missing evidence. Explicitly conflicting tags are stronger.
struct RecordingFit {
    var score = 0
    var matches: [String] = []
    var warnings: [String] = []
    var excluded = false
    var otherTitle = false

    var explanation: String {
        Array(matches.prefix(3)).joined(separator: " · ")
    }
}

struct RecordingRanker {
    private enum Version: String, CaseIterable {
        case live = "现场"
        case remix = "混音"
        case acoustic = "不插电"
        case instrumental = "伴奏"
        case cover = "翻唱"
        case remaster = "重制"
        case orchestra = "管弦乐"
        case piano = "钢琴"
        case studio = "录音室"

        var names: [String] {
            switch self {
            case .live: ["现场", "演唱会", "音乐会", "live", "concert"]
            case .remix: ["混音", "混编", "remix", "mix"]
            case .acoustic: ["不插电", "原声吉他", "木吉他", "acoustic", "unplugged"]
            case .instrumental: ["伴奏", "纯音乐", "无唱", "无人声", "instrumental", "karaoke", "off vocal"]
            case .cover: ["翻唱", "翻弹", "cover"]
            case .remaster: ["重制", "重录", "remaster", "remastered"]
            case .orchestra: ["管弦乐", "交响乐", "orchestra", "orchestral", "symphony"]
            case .piano: ["钢琴", "piano"]
            case .studio: ["录音室", "原版", "原唱", "studio"]
            }
        }

        func appears(in text: String) -> Bool {
            names.contains { name in
                if name.first?.isASCII == true { return (" " + text + " ").contains(" " + name + " ") }
                return text.contains(name)
            }
        }
    }

    // Never publish a model's version inference as an established property of
    // a recording. A missing Live tag alone cannot establish a studio original.
    static func unverifiedVersion(in explanation: String, track: Favorite) -> Bool {
        let words = normalized(explanation)
        let record = normalized(track.title + " " + track.album)
        return Version.allCases.contains { $0.appears(in: words) && !$0.appears(in: record) }
    }

    private let term: String
    private let hint: String
    private let wanted: [Version]
    private let avoided: [Version]
    private let words: Set<String>
    private let year: String?

    static func normalized(_ value: String) -> String {
        var text = value.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
                                 locale: Locale(identifier: "en_US_POSIX"))
        if text.range(of: #"\p{Han}"#, options: .regularExpression) != nil {
            text = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        }
        return text.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func baseTitle(_ text: String) -> String {
        normalized(String(text.prefix { !"([（【".contains($0) }))
    }

    // Treat a word like "Beyond" as the artist only if a returned row
    // accounts for the entire query. Keep covers and alternate versions.
    func exactTitle(in rows: [CatalogTrack]) -> String? {
        for row in rows {
            let title = Self.baseTitle(row.trackName)
            guard title.count > 1 else { continue }
            let artist = Self.normalized(row.artistName)
            if term == title || term == title + " " + artist || term == artist + " " + title { return title }
        }
        return nil
    }

    init(term: String, request: String) {
        self.term = Self.normalized(term)
        hint = Self.normalized(request).replacingOccurrences(of: "不要人声", with: "无人声")
        let combined = hint + " " + self.term
        var include: [Version] = [], exclude: [Version] = []
        for version in Version.allCases where version.appears(in: combined) {
            let negated = version.names.contains { word in
                ["不要", "排除", "不想要", "不是", "非", "no ", "without ", "avoid "].contains { prefix in
                    combined.contains(prefix + word) || combined.contains(prefix + " " + word)
                }
            }
            if negated { exclude.append(version) } else { include.append(version) }
        }
        wanted = include
        avoided = exclude
        let skip = Set(["and", "the", "for", "you", "with", "from", "version", "不要", "版本", "现场版"] + Version.allCases.flatMap(\.names))
        words = Set(hint.split(separator: " ").map(String.init).filter {
            $0.count >= 2 && !$0.allSatisfy(\.isNumber) && !skip.contains($0)
        })
        year = combined.range(of: #"(?<!\d)(?:19|20)\d{2}(?!\d)"#, options: .regularExpression).map { String(combined[$0]) }
    }

    func evaluate(_ track: Favorite, year releaseYear: String = "") -> RecordingFit {
        let title = Self.normalized(track.title)
        let base = Self.baseTitle(track.title)
        let artist = Self.normalized(track.artist)
        let album = Self.normalized(track.album)
        let text = title + " " + artist + " " + album
        var fit = RecordingFit()
        if !base.isEmpty && term.contains(base) { fit.score += 32 }
        if !artist.isEmpty && term.contains(artist) { fit.score += 12 }
        if artist.count > 1 && hint.contains(artist) {
            fit.score += 44
            fit.matches.append("艺人吻合")
        }
        if base.count > 1 && hint.contains(base) { fit.score += 30 }
        let matched = words.filter { text.contains($0) }
        fit.score += min(4, matched.count) * 14
        if let year {
            if title.contains(year) {
                fit.score += 30
                fit.matches.append("曲名标有 " + year)
            } else if releaseYear == year {
                fit.score += 19
                fit.matches.append(year + " 年发行")
            }
        }

        // "Live and Let Die" is a title. Version words are usually in the
        // qualifier, after a dash or on the album, not in the base title.
        let qualifiers = String(track.title.drop { !"([（【-–—".contains($0) })
        let annotations = Self.normalized(qualifiers) + " " + album
        let present = Version.allCases.filter { $0.appears(in: annotations) }
        for version in avoided where present.contains(version) {
            fit.score -= 70
            fit.warnings.append("已排除" + version.rawValue + "版")
            fit.excluded = true
        }
        for version in wanted {
            if present.contains(version) {
                fit.score += 32
                fit.matches.append(version.rawValue + "标记")
            } else if version == .studio {
                let variants: [Version] = [.live, .remix, .cover, .instrumental, .acoustic]
                if present.contains(where: { variants.contains($0) && !wanted.contains($0) }) {
                    fit.score -= 45
                    fit.warnings.append("版本与原版要求冲突")
                    fit.excluded = true
                }
            } else {
                fit.score -= 8
                fit.warnings.append("未见" + version.rawValue + "标记")
            }
        }
        return fit
    }

    func ranked(_ rows: [CatalogTrack]) -> [(track: CatalogTrack, fit: RecordingFit)] {
        rows.map { row in
            (track: row, fit: evaluate(row.favorite, year: String((row.releaseDate ?? "").prefix(4))))
        }.sorted { $0.fit.score > $1.fit.score }
    }

    func sorted(_ rows: [CatalogTrack]) -> [CatalogTrack] { ranked(rows).map(\.track) }
}
