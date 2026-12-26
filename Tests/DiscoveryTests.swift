import Foundation

extension FinderTests {
    static func checkDiscovery() throws {
        let youtubeURL = "https://youtu.be/ABC12345678?t=225&si=private"
        let bilibiliURL = "https://www.bilibili.com/video/BV12g4y137UA/?p=2&t=222"
        precondition(VideoSource(Discovery.from("https://www.youtube.com.example.com/watch?v=ABC12345678")) == nil)
        precondition(VideoSource(Discovery.from("file:///Users/me/notes")) == nil)
        precondition(VideoSource(Discovery.from(bilibiliURL)) == .bili("BV12g4y137UA", page: 2))
        let flags = VideoSource.metadataArguments("ABC12345678")
        precondition(flags.contains("--simulate") && flags.contains("--skip-download") && flags.contains("--ignore-config"))
        precondition(flags.last == youtube + "ABC12345678")
        let view: Object = ["title": "合集", "desc": "00:00 A\n01:00 B\n03:00 C",
                            "pages": [["page": 1, "part": "First"], ["page": 2, "part": "《Meadow》—Iris", "duration": 250]]]
        let second = try VideoClues.bili(view: view, page: 2)
        precondition(second.rows.isEmpty && second.duration == 250 && second.song == "Meadow — Iris")
        refuses { _ = try VideoClues.bili(view: view, page: 3) }
        var comment = try VideoClues.bili(view: ["title":"Trip", "desc":"00:00 Intro"], page: 1)
        comment.considerComments(["00:00 X\n00:08 Y", "Uploader Name\n00:00 A\n02：22 Meadow https://example.org/private\n03:00 C\n07:42 Meadow"])
        precondition(comment.rows.count == 4 && comment.label.contains("评论"))
        precondition(!comment.rows.joined().contains("example.org") && !comment.rows.joined().contains("Uploader"))
        let youtubeData: Object = ["title": "Festival https://example.org/private",
            "chapters": [["start_time":0, "title":"Intro"], ["start_time":185, "title":"Meadow"],
                         ["start_time":260, "title":"Encore"], ["start_time":410, "title":"Outro"]]]
        let notes = try VideoClues.youtubeMetadata(youtubeData)
        precondition(notes.rows[1] == "03:05 Meadow" && notes.title == "Festival")
        let titleOnly = try VideoClues.youtubeMetadata(["title":"Field notes"])
        precondition(titleOnly.rows.isEmpty && titleOnly.label == "YouTube 标题")
        refuses { _ = try VideoClues.youtubeMetadata([:]) }
        var clues = SongClues(youtubeURL)
        clues.evidence = "演出年份待定"
        precondition(clues.named == nil && clues.position == "03:45")
        clues.video = notes
        precondition(clues.named == "Meadow" && clues.problem == nil && clues.origin?.seconds == 225)
        let excerpt = clues.matchedExcerpt
        precondition(excerpt.contains("当前片段 · 视频 03:05 起 · Meadow") && excerpt.contains("演出年份待定"))
        precondition(excerpt.contains("YouTube 章节") && excerpt.contains("Intro") && excerpt.contains("Encore"))
        precondition(!excerpt.contains("Outro") && !excerpt.contains("https") && !excerpt.contains("private"))
        clues.evidence = "03:05 Valley"
        precondition(clues.activeCue?.caption == "03:05 Valley" && clues.named == nil, "Two names for one moment need a decision")
        precondition(clues.matchedExcerpt.contains("Valley") && clues.matchedExcerpt.contains("Meadow"))
        clues.address = bilibiliURL
        precondition(clues.video == nil && clues.evidence == "03:05 Valley")
        clues.video = second
        clues.position = "04:10"
        precondition(clues.problem?.contains("超出") == true && clues.activeCue == nil)
        var untimed = SongClues("")
        untimed.evidence = "00:10 A song\n01:00 Another"
        precondition(untimed.problem?.contains("时间点") == true && untimed.named == nil)
        untimed.evidence = "00:10 A song"
        precondition(untimed.problem == nil && untimed.named == "A song")
        untimed.evidence = "03:18 https://example.com/bgm"
        precondition(untimed.named == nil, "A link names no song")
        var single = SongClues(bilibiliURL)
        single.video = second
        precondition(single.named == "Meadow — Iris")
        print("PASS: metadata-only source reads, parts, comments, time conflicts and no links in what an agent sees")

        // Captions are only hints. Keep their times and prefer a single
        // non-translated track, even when a translation is listed first.
        let textURL = "https://www.youtube.com/api/timedtext?v=ABC12345678"
        func track(_ url: String) -> [Object] { [["ext": "vtt", "url": url]] }
        var metadata: Object = [
            "language": "en", "title": "Host discussion", "duration": 360,
            "automatic_captions": ["zh": track(textURL + "&tlang=zh"), "en-orig": track(textURL + "&lang=en")],
            "subtitles": ["live_chat": track(textURL), "zh": track("https://example.com/api/timedtext")]
        ]
        precondition(Caption.track(metadata)?.absoluteString == textURL + "&lang=en")
        metadata["subtitles"] = ["zh-Hans": track(textURL + "&lang=zh-Hans")]
        precondition(Caption.track(metadata)?.absoluteString == textURL + "&lang=zh-Hans")
        let vtt = """
        WEBVTT

        00:00:01.000 --> 00:00:02.000
        Irrelevant

        7
        00:03:13.500 --> 00:03:18.100 align:start
        <c>Discussing Iris</c>

        00:03:49.100 --> 00:03:54.100
        Meadow https://example.com/private

        00:04:16.000 --> 00:04:22.900
        Other
        """
        let excerpted = Caption.vtt(vtt.replacingOccurrences(of: "\n", with: "\r\n"), at: 225)
        precondition(excerpted == ["03:13 Discussing Iris", "03:49 Meadow"], "\(excerpted)")
        var spoken = SongClues(youtubeURL)
        spoken.video = try VideoClues.youtubeMetadata(metadata)
        spoken.video?.captions = excerpted
        precondition(spoken.named == nil && spoken.cues.isEmpty && spoken.matchedExcerpt.contains("Discussing Iris"))
        precondition(!notes.needsCaptions(at: 225) && spoken.video?.needsCaptions(at: 225) == true)
        precondition(spoken.video?.needsCaptions(at: 400) == false && spoken.origin?.seconds == 225)
        print("PASS: original subtitles first, timestamped spoken clues stay separate from confirmed song titles")

        let plain = Favorite(title: "Meadow", artist: "Iris"), live = Favorite(title: "Meadow (Live in Tokyo)", artist: "Iris")
        let mix = Favorite(title: "Meadow (Remix)", artist: "Iris")
        let exclusions = RecordingRanker(term: "Meadow", request: "不要现场，也不要混音")
        precondition(exclusions.evaluate(live).excluded && exclusions.evaluate(mix).excluded && !exclusions.evaluate(plain).excluded)
        precondition(!exclusions.evaluate(Favorite(title: "Live and Let Die")).excluded)
        precondition(RecordingRanker.normalized("海闊天空") == RecordingRanker.normalized("海阔天空"))
        let videos = ["Iris - Meadow (Live)", "Iris - Meadow", "Iris - Meadow (Cover)"].enumerated().map { Song(id: "\($0)", title: $1, channel: "Iris") }
        var options = SearchOptions()
        precondition(options.ordered(videos, for: "Meadow") == videos && options.phrase("Meadow Iris") == "Meadow Iris" && options.count(video: true) == 0)
        options.version = .studio
        precondition(options.ordered(videos, for: "Meadow").map(\.id) == ["1", "0", "2"], "Other versions come last and stay")
        options.version = .live
        precondition(options.ordered(videos, for: "Meadow").map(\.id) == ["0", "1", "2"])
        precondition(options.phrase("Meadow Iris") == "Meadow Iris live" && options.phrase("十年 陈奕迅") == "十年 陈奕迅 现场" && options.phrase("十年 现场") == "十年 现场")
        options.short = true
        options.position = "03:42"
        precondition(options.count(video: true) == 3 && options.count(video: false) == 2, "A time only counts with a video")
        var favorite = plain
        favorite.note = "do not disclose"
        favorite.files = [URL(fileURLWithPath: "/private/test.mp3")]
        options.references = [SavedReference(favorite)!]
        precondition(options.references[0].display == "Iris · Meadow" && SavedReference(Favorite(title: "Nobody")) == nil)
        options.forgetSong()
        precondition(options.version == .live && options.short && options.references.isEmpty && options.position.isEmpty)
        print("PASS: versions are ordered without dropping any, references carry only artist and title")
    }
}
