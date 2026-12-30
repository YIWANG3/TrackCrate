import Foundation

extension Engine {
    /// How many songs share one request.
    static let tagBatch = 40

    /// What goes out about a song.
    struct Named {
        let title: String
        var artist = "", album = "", channel = ""
        var genres = [String]()
    }

    /// Tags for songs and who sings or plays them, by their place in `songs`. Only names go out: no notes, links or files.
    func facts(about songs: [Named], known: [String]) throws -> [Int: SongFacts] {
        let rows = songs.enumerated().map { index, song -> Object in
            var row: Object = ["id": "S\(index + 1)", "title": SongClues.sanitized(song.title, limit: 160)]
            for (key, value) in [("artist", song.artist), ("album", song.album), ("channel", song.artist.isEmpty ? song.channel : ""),
                                 ("genres", song.genres.prefix(5).joined(separator: "、"))] where !value.isEmpty {
                row[key] = SongClues.sanitized(value, limit: 120)
            }
            return row
        }
        guard let reply = try ask(Self.tagInstruction, ["songs": rows, "known": known])["songs"] as? [Object] else { throw Failure(L("Agent 没有返回标签")) }
        return Dictionary(reply.compactMap { row in
            guard let id = row["id"] as? String, id.hasPrefix("S"), let number = Int(id.dropFirst()), songs.indices.contains(number - 1) else { return nil }
            return (number - 1, SongFacts(tags: (row["tags"] as? [Any] ?? []).compactMap { $0 as? String }, artist: row["artist"] as? String ?? ""))
        }, uniquingKeysWith: { first, _ in first })
    }

    static let tagInstruction = """
    给 songs 里的每首歌写 4 到 8 个中文标签，方便用户以后在曲库里搜到它。从这些方面挑合适的：曲风、情绪、适合的场景或画面、人声或主要乐器、语言，以及现场、翻唱、伴奏、混音这类版本。
    known 是曲库在用的写法，意思相同时照抄，没有合适的再写新的。每个标签不超过 8 个字，不带 #，不写歌名、歌手和专辑名。
    只写你确实了解或从标题能看出的内容。不认识的歌可以少写，完全看不出时 tags 为空。
    没有给出 artist 的歌，再写 artist：这个版本由谁演唱或演奏，用他们发行时的名字，只写名字，多人用 & 连接。从标题和你对这首歌的了解推断。翻唱和改编写翻唱、演奏的人，不写原唱。
    channel 是发布视频的频道。是本人的频道或本人演奏时可以据此写，搬运、合集和歌词频道不是作者。有把握才写，否则 artist 为空。
    仅返回 {"songs":[{"id":"S1","tags":["流行","夜晚"],"artist":""}]}
    """
}
