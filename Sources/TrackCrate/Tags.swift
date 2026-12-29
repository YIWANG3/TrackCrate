import Foundation

/// A word a song can be found by. Who put it there is written the way AfterFrame does.
struct SongTag: Hashable, Sendable {
    enum Source: String, Sendable { case ai, user }
    let name: String
    var source = Source.ai
}

/// What an agent said about a song.
struct SongFacts: Equatable, Sendable {
    var tags = [String]()
    /// Who sings or plays it, empty when that can't be told.
    var artist = ""
}

/// The spellings and groups of common tags. A tag is stored in one language and found in both.
enum TagWords {
    struct Concept { let name: String, other: String, group: String? }

    /// The groups are AfterFrame's built-in ones, and so are the spellings of the words it has as well.
    static let concepts: [Concept] = {
        let words: [(String?, String)] = [
            ("style", """
            流行 pop|摇滚 rock|民谣 folk|爵士 jazz|蓝调 blues|古典 classical|电子 electronic|说唱 hip hop|节奏布鲁斯 r&b|灵魂乐 soul|放克 funk|迪斯科 disco|\
            金属 metal|朋克 punk|独立 indie|乡村音乐 country|雷鬼 reggae|拉丁 latin|氛围 ambient|浩室 house|铁克诺 techno|出神 trance|低保真 lo-fi|\
            合成器浪潮 synthwave|城市流行 city pop|后摇 post-rock|新世纪 new age|世界音乐 world music|国风 chinese style|韩流 k-pop|日本流行 j-pop|抒情 ballad|\
            影视原声 soundtrack|游戏音乐 game music|动漫歌曲 anime|电影感 cinematic|复古 vintage|极简 minimal
            """),
            ("mood", """
            宁静 calm|平和 peaceful|热闹 lively|忧郁 melancholic|戏剧性 dramatic|温馨 cozy|孤独 lonely|浪漫 romantic|神秘 mysterious|欢乐 joyful|怀旧 nostalgic|\
            活力 energetic|壮阔 epic|俏皮 playful|空灵 ethereal|治愈 healing|励志 inspiring|伤感 sad|紧张 tense|慵懒 chill
            """),
            ("event", "旅行 travel|自驾 road trip|婚礼 wedding|生日 birthday|节日 festival|运动 sports|聚会 party|日常 daily life|通勤 commute|毕业 graduation|工作 work"),
            ("time", "日出 sunrise|清晨 morning|日落 sunset|夜晚 night|深夜 midnight"),
            ("season", "春天 spring|夏天 summer|秋天 autumn|冬天 winter"),
            ("place", "城市 city|海滩 beach|大海 ocean|山 mountain|森林 forest|咖啡馆 cafe|公路 road"),
            ("technique", "航拍 aerial"),
            ("weather", "晴天 sunny|雨天 rainy|雪 snow"),
            (nil, """
            女声 female vocals|男声 male vocals|合唱 choir|纯音乐 instrumental|钢琴 piano|吉他 guitar|弦乐 strings|萨克斯 saxophone|鼓点 drums|现场 live|翻唱 cover|\
            伴奏 karaoke|混音 remix|不插电 acoustic|延时 timelapse|片头 intro|片尾 outro|学习 study|助眠 sleep|舞曲 dance|\
            中文 chinese|粤语 cantonese|英语 english|日语 japanese|韩语 korean|法语 french|西班牙语 spanish
            """),
        ]
        return words.flatMap { group, list in
            list.split(separator: "|").map { pair in
                let parts = pair.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 1).map(String.init)
                return Concept(name: parts[0], other: parts[1], group: group)
            }
        }
    }()

    private static let known: [String: Concept] = Dictionary(concepts.flatMap { [(key($0.name), $0), (key($0.other), $0)] }, uniquingKeysWith: { first, _ in first })

    static func concept(_ tag: String) -> Concept? { known[key(tag)] }

    /// What makes two spellings the same tag, as in AfterFrame.
    static func key(_ tag: String) -> String {
        tag.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A tag as it is stored, in small letters like AfterFrame's. A sentence or an address isn't a tag.
    static func clean(_ text: String) -> String? {
        let name = key(text.trimmingCharacters(in: CharacterSet(charactersIn: "#＃").union(.whitespacesAndNewlines)))
        guard !name.isEmpty, name.count <= 24, !name.contains("://"), name.contains(where: \.isLetter) || name.contains(where: \.isNumber) else { return nil }
        return concept(name)?.name ?? name
    }
}

extension Favorite {
    /// The tags to find it by, in both languages.
    var tagWords: [String] { tags.flatMap { tag in [tag.name, TagWords.concept(tag.name)?.other].compactMap { $0 } } }

    /// What the agent came up with takes the place of its earlier tags. The user's own stay.
    mutating func take(_ found: [String]) {
        tagged = true
        let own = tags.filter { $0.source == .user }
        var seen = Set((own.map(\.name) + [title, artist]).map(TagWords.key))
        let new = found.compactMap(TagWords.clean).filter { seen.insert($0).inserted }.prefix(8)
        if !new.isEmpty { tags = own + new.map { SongTag(name: $0) } }
    }

    /// Fill in who sings or plays it. A name that is there already stays.
    mutating func credit(_ name: String) {
        credited = true
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let nobody = ["未知", "未知艺人", "佚名", "无", "unknown", "unknown artist", "various artists", "n/a", "none", "null"]
        guard artist.isEmpty, !name.isEmpty, name.count <= 80, !name.contains("://"), !nobody.contains(name.lowercased()) else { return }
        artist = name
    }

    /// One the agent had found becomes the user's own.
    mutating func add(tag text: String) {
        guard let name = TagWords.clean(text) else { return }
        if let index = tags.firstIndex(where: { $0.name == name }) { tags[index].source = .user } else { tags.append(SongTag(name: name, source: .user)) }
    }
}
