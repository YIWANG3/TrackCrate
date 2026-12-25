import Foundation

extension FinderTests {
    @MainActor static func checkDiscovery() async throws {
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
        var lookups = [String]()
        let video = FinderSession(lookup: { term in lookups.append(term); return [] }, read: { source in
            precondition(source == .youtubeID("ABC12345678"))
            return notes
        }, ask: { _,_ in preconditionFailure("Unexpected model request") })
        video.prepare(youtubeURL)
        video.input.evidence = "演出年份待定"
        video.readVideo()
        try await settle(video)
        precondition(video.input.evidence == "演出年份待定" && video.input.term == "Meadow" && lookups.isEmpty)
        let excerpt = video.payload()["evidence"] as! String
        precondition(excerpt.contains("当前片段 · 视频 03:05 起 · Meadow"))
        precondition(video.payload()["videoPosition"] as? String == "03:45")
        let catalogInfo = FindingOption(id: "C1", track: Favorite(title: "Meadow"), duration: "05:11").publicFields
        precondition(catalogInfo["recordingDuration"] == "05:11" && catalogInfo["version"]?.contains("05:11") == false)
        precondition(excerpt.contains("YouTube 章节") && excerpt.contains("Intro") && excerpt.contains("Encore"))
        precondition(!excerpt.contains("Outro") && !excerpt.contains("https") && !excerpt.contains("private"))
        video.collect(from: [])
        try await settle(video)
        precondition(lookups == ["Meadow"] && video.calls == 0)
        video.input.evidence = "03:05 Valley"
        precondition(video.input.activeCue?.caption == "03:05 Valley" && video.input.timeWarning?.contains("Meadow") == true)
        precondition(video.input.matchedExcerpt.contains("Valley") && video.input.matchedExcerpt.contains("Meadow"))
        video.input.address = bilibiliURL
        precondition(video.input.video == nil && video.input.evidence == "03:05 Valley")
        video.input.video = second
        video.input.position = "04:10"
        precondition(video.input.validation?.contains("超出") == true && video.input.activeCue == nil)
        let delayed = FinderSession(read: { _ in
            try? await Task.sleep(for: .milliseconds(35))
            return notes
        })
        delayed.prepare(youtubeURL)
        delayed.readVideo()
        await Task.yield()
        delayed.prepare(bilibiliURL)
        try await Task.sleep(for: .milliseconds(65))
        precondition(delayed.input.video == nil && delayed.input.address.contains("bilibili") && !delayed.busy)
        let failed = FinderSession(read: { _ in throw Failure("offline") })
        failed.prepare(youtubeURL)
        failed.input.evidence = "User entry"
        failed.readVideo()
        try await settle(failed)
        precondition(failed.notice.contains("offline") && failed.input.evidence == "User entry")
        print("PASS: metadata-only source reads, parts, comments, time conflicts, privacy, cancellation and offline recovery")

        func row(_ id: Int, _ name: String, _ artist: String, _ year: Int = 2021) -> CatalogTrack {
            CatalogTrack(trackId: Int64(id), trackName: name, artistName: artist, collectionName: "Music",
                         trackViewUrl: "https://music.apple.com/us/song/test/\(id)", trackTimeMillis: nil, releaseDate: "\(year)-01-01")
        }
        let plain = row(10, "Meadow", "Iris")
        let live = row(11, "Meadow (Live in Tokyo)", "Iris", 2014)
        let mix = row(12, "Meadow (Remix)", "Iris")
        let alternatives = (20..<32).map { row($0, "Meadow", "Iris") } + [live]
        let ranked = FinderSession(lookup: { _ in alternatives })
        ranked.input.question = "2014 Tokyo 现场"
        ranked.input.keywords = "Meadow"
        ranked.collect(from: [])
        try await settle(ranked)
        precondition(ranked.options.count == 8 && ranked.options.first?.track.recording == live.link)
        let focus = FinderSession(lookup: { query in
            precondition(query == "海阔天空 Beyond")
            return [row(101, "Beyond", "Other"), row(102, "海闊天空", "Beyond"),
                    row(103, "海闊天空 (Live)", "Beyond", 2003)]
        })
        focus.prepare("帮我找 Beyond 的《海阔天空》2003年现场版")
        focus.collect(from: [])
        try await settle(focus)
        precondition(focus.orderedOptions.count == 2 && focus.orderedOptions.first?.year == "2003" && focus.otherCount == 1)
        precondition(!String(describing: focus.payload()).contains("Other"))
        focus.showOtherTitles = true
        precondition(focus.orderedOptions.count == 3 && String(describing: focus.payload()).contains("Other"))
        focus.prepare("Meadow Iris，想要现场版")
        precondition(focus.input.term == "Meadow Iris" && !focus.showOtherTitles)
        print("PASS: quoted requests, focused candidates, opt-in alternative titles and review scope")
        let exclusions = RecordingRanker(term: "Meadow", request: "不要现场，也不要混音")
        precondition(exclusions.evaluate(live.favorite).excluded && exclusions.evaluate(mix.favorite).excluded)
        precondition(!exclusions.evaluate(plain.favorite).excluded)
        let bad = FindingOption(id: "C4", track: mix.favorite, fit: exclusions.evaluate(mix.favorite))
        let rejected = FindingDecision.from(["picks":[["id":"C4", "reason":"wrong"]]], candidates: [bad])
        precondition(rejected.picks.isEmpty)
        let uncertain = FindingDecision.from(["picks":[["id":"C1", "reason":"默认对应录音室原曲"]]],
            candidates: [FindingOption(id:"C1", track:plain.favorite)])
        precondition(uncertain.picks == ["C1"] && uncertain.reasons["C1"]?.contains("不足以确认") == true)
        let supported = FindingDecision.from(["picks":[["id":"C2", "reason":"曲目标有 Live"]]],
            candidates: [FindingOption(id:"C2", track:live.favorite)])
        precondition(supported.reasons["C2"] == "曲目标有 Live")
        let unavailable = FinderSession(lookup: { _ in [plain] })
        unavailable.prepare("求现场版")
        unavailable.input.keywords = "Meadow"
        unavailable.collect(from: [])
        try await settle(unavailable)
        precondition(unavailable.notice.contains("未能核实") && !unavailable.options[0].confirmed)
        precondition(unavailable.options[0].fit.warnings.first?.contains("现场") == true)
        precondition(!exclusions.evaluate(Favorite(title: "Live and Let Die")).excluded)
        precondition(RecordingRanker.normalized("海闊天空") == RecordingRanker.normalized("海阔天空"))
        print("PASS: rank before truncation, missing versions stay uncertain and conflicting IDs are rejected")

        var favorite = plain.favorite
        favorite.note = "do not disclose"
        favorite.files = [URL(fileURLWithPath: "/private/test.mp3")]
        let saved = [row(41,"West","Leo").favorite, favorite, row(42,"Again","Iris").favorite,
                     row(43,"C","Roy").favorite, row(44,"D","Vic").favorite]
        let seeds = SavedReference.frequentArtists(in: saved)
        precondition(seeds.count == 3 && seeds[0].artist == "Iris")
        var artists = [String]()
        let similar = FinderSession(lookup: { artist in
            artists.append(artist)
            return [plain, live, row(100 + artists.count, "New " + artist, artist)]
        })
        similar.input.intent = .similar
        similar.input.references = seeds
        similar.collect(from: saved)
        try await settle(similar)
        precondition(artists == ["Iris", "Leo", "Roy"] && similar.options.count == 3)
        precondition(similar.options.allSatisfy { $0.track.title.hasPrefix("New ") })
        let payload = String(describing: similar.payload())
        precondition(payload.contains("Meadow") && !payload.contains("do not disclose") && !payload.contains("test.mp3"))
        similar.input.intent = .memory
        precondition(similar.payload()["references"] == nil)
        print("PASS: opt-in artist references, cross-query exclusions and no note or file leakage")

        var terms = [String]()
        let list = FinderSession(lookup: { q in terms.append(q); return [plain, live] })
        list.prepare(youtubeURL)
        list.input.intent = .playlist
        list.input.video = VideoClues(label: "Chapters", rows: (0..<14).map { String(format:"%02d:00 Song %d", $0, $0) })
        list.collect(from: [])
        try await settle(list)
        precondition(list.pages == 2 && list.page == 0 && terms.count == 8 && list.options.count == 16)
        list.collect(from: [], page: 1)
        try await settle(list)
        precondition(terms.count == 14 && list.options.count == 12 && list.options.first?.cue?.seconds == 480)
        list.collect(from: [], page: 2)
        precondition(list.page == 1 && !list.busy)
        list.collect(from: [], page: 0)
        try await settle(list)
        precondition(list.page == 0 && terms.count == 14 && list.options.count == 16)
        print("PASS: all 14 cues accessible, eight-song pages and cached return without new lookups")
    }
}
