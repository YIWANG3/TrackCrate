import AppKit
import JavaScriptCore
import Combine

/// Search, choose and download with fake command line tools. They log every call, so the counts are real.
@MainActor
func checkFlow(settings: AppSettings) throws {
    for name in ["CODEX_API_KEY", "OPENAI_API_KEY", "OPENAI_BASE_URL", "CODEX_HOME", "OPENAI_API_BASE"] { unsetenv(name) }
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let bin = temp.appendingPathComponent("bin"), folder = temp.appendingPathComponent("BGM")
    try fm.createDirectory(at: bin, withIntermediateDirectories: true)
    let clears = settings.autoClearInput, limit = settings.maxBatchSize
    defer {
        settings.autoClearInput = clears
        settings.maxBatchSize = limit
        try? fm.removeItem(at: temp)
    }
    let searches = temp.appendingPathComponent("searches"), requests = temp.appendingPathComponent("requests")
    let prompt = temp.appendingPathComponent("prompt"), fixed = temp.appendingPathComponent("fixed")
    let answer = temp.appendingPathComponent("answer"), sound = temp.appendingPathComponent("sound.opus")
    let real = Tools()
    _ = try Engine(tools: real, backend: "", root: temp, report: { _ in })
        .run("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "anullsrc=d=0.3", "-c:a", "libopus", sound.path])
    func script(_ name: String, _ body: String) throws {
        let file = bin.appendingPathComponent(name)
        try Data(("#!/bin/sh\n" + body).utf8).write(to: file)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
    // Searching for SongN finds vidNNNN___0 to vidNNNN___9. Versions ending in 9 can't be downloaded.
    try script("yt-dlp", """
    out=; for last; do [ "$out" = next ] && out="$last"; [ "$last" = -o ] && out=next; done
    case " $* " in *" -o "*|*--skip-download*) ;; *" -J "*watch*) echo '{"formats":[{"url":"https://h/dub","protocol":"m3u8_native","ext":"mp4","vcodec":"none"},{"url":"https://h/audio","protocol":"m3u8_native","ext":"mp4","vcodec":"none"},{"url":"https://h/opus","protocol":"https","ext":"webm","vcodec":"none","acodec":"opus"},{"url":"https://h/file","protocol":"https","ext":"m4a","vcodec":"none","acodec":"mp4a"},{"url":"https://h/both","protocol":"https","ext":"mp4","vcodec":"avc1","acodec":"mp4a"},{"url":"https://h/silent","protocol":"https","ext":"mp4","vcodec":"avc1","acodec":"none"}]}'; exit;; esac
    case "$last" in
    *playlist?list=PLorder*) echo '{"title":"Order","entries":[{"id":"vid0091___0","title":"One"},{"id":"vid0092___9","title":"Two"},{"id":"vid0093___0","title":"Three"}]}';;
    *playlist?list=PLfails*) echo '{"title":"Fails","entries":[{"id":"vid0091___0","title":"One"},{"id":"vid0094___9","title":"Two"}]}';;
    *playlist?list=PLsingle*) echo '{"title":"Lone","entries":[{"id":"vid0096___0","title":"One"}]}';;
    *playlist?list=*) echo '{"title":"Road Trip","entries":[{"id":"vid0061___0","title":"One","channel":"C","duration":200},{"id":"vid0061___0","title":"Again"},{"id":"vid0062___0","title":"[Private video]"},{"id":"vid0063___0","title":"Two","duration":210},{"id":"vid0064___9","title":"Three"},{"id":"bad"}]}';;
    ytsearch*:*Slow*) sleep 20;;
    ytsearch*:*Broken*) echo '{"entries":[]}';;
    ytsearch*:*) echo "$last" >> '\(searches.path)'
       k=$(printf '%s' "$last" | sed 's/.*Song\\([0-9]*\\).*/\\1/'); printf '{"entries":['
       for i in 0 1 2 3 4 5 6 7 8 9; do [ $i = 0 ] || printf ,; printf '{"id":"vid%04d___%d","title":"Song%s take %d","channel":"C","duration":%d}' "$k" $i "$k" $i $((205 + (i == 1) * 1500)); done; printf ']}';;
    *9) [ -f '\(fixed.path)' ] || { echo 'blocked' >&2; exit 1; }
       cp '\(sound.path)' "$(dirname "$out")/source.opus"; printf '{"id":"%s","title":"Video %s","channel":"C"}' "${last##*v=}" "${last##*v=}";;
    *vid0001___5) echo 'TC:128:NA'; printf 'TC:128:'; sleep 0.12; echo 512; sleep 0.25
       cp '\(sound.path)' "$(dirname "$out")/source.opus"; printf '{"id":"%s","title":"Video %s","channel":"C"}' "${last##*v=}" "${last##*v=}";;
    *WAIT*) sleep 20;;
    *NAMES*) cp '\(sound.path)' "$(dirname "$out")/source.opus"; printf '{"id":"%s","title":"Iris - Meadow (Live)","channel":"IrisVEVO"}' "${last##*v=}";;
    *DOTS*) cp '\(sound.path)' "$(dirname "$out")/source.opus"; printf '{"id":"%s","title":"...Ready/For It? ","channel":"C"}' "${last##*v=}";;
    *) cp '\(sound.path)' "$(dirname "$out")/source.opus"; printf '{"id":"%s","title":"Video %s","channel":"C"}' "${last##*v=}" "${last##*v=}";;
    esac
    """)
    try script("codex", """
    if [ "$1" = login ]; then echo 'Logged in using ChatGPT' >&2; exit 0; fi
    cat > '\(prompt.path)'; echo asked >> '\(requests.path)'; cat '\(answer.path)'
    """)
    func lines(_ file: URL) -> Int { ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").count }

    let library = TrackCollection(at: temp.appendingPathComponent("flow.tccatalog"), folder: folder)
    var reads = 0
    let model = Downloader(settings: settings, collection: library, player: Player(silent: true), review: { { _, _ in true } }, readVideo: { source in
        reads += 1
        guard source == .bili("BV12g4y137UA", page: 1) else { throw Failure("offline") }
        return VideoClues(label: "B 站简介", title: "Trip", rows: ["00:00 Song41", "03:18 Song42", "06:00 Song43"])
    })
    let provider = model.backend
    defer { model.backend = provider }
    model.tools.dirs = [bin.path] + real.dirs
    model.backend = "codex"
    let sites = model.options.sites
    defer { model.options.sites = sites }
    model.options.sites = [.youtube]
    settings.autoClearInput = false
    func finish(_ label: String) {
        let deadline = Date().addingTimeInterval(20)
        while model.working && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(!model.working, label + " never finished")
    }
    func pump(_ body: @escaping @MainActor () async -> Void) {
        var done = false
        Task { await body(); done = true }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
    func submit(_ note: String) {
        model.note = note
        model.submit()
        finish(note)
    }

    // One song: a search only searches. The version that was clicked is the one downloaded.
    model.note = "Song1"
    precondition(model.action == "搜索")
    submit("Song1")
    precondition(model.results.count == 1 && model.results[0].songs.count == 8 && library.items.isEmpty && lines(requests) == 0)
    let third = model.results[0].songs[2]
    model.download(third)
    finish("download")
    precondition(library.items.count == 1 && library.items[0].recording == third.link && library.download(of: third.link) != nil)
    precondition(model.results.count == 1 && model.note == "Song1" && model.entries.isEmpty && model.failures.isEmpty)
    model.keep(model.results[0].songs[0])
    precondition(library.items.count == 2 && library.audio(library.items[0]) == nil)
    let noted = library.items[0].id
    try Data(#"{"songs":[{"id":"S1","picks":["vid0001___5"],"certain":true}]}"#.utf8).write(to: answer)
    model.recommend()
    finish("recommendation")
    precondition(lines(requests) == 1 && model.results[0].recommended && model.results[0].songs.count == 8 && model.results[0].songs[0].id == "vid0001___5")
    settings.autoClearInput = true
    model.download(model.results[0].songs[0])
    var measurements: [Double] = []
    let meter = model.$active.compactMap { id in id == nil ? nil : model.progress.$fraction }
        .switchToLatest().compactMap { $0 }.sink { measurements.append($0) }
    finish("last download")
    meter.cancel()
    precondition(measurements.contains(0.25) && measurements.last == 1, "Byte progress then processing: \(measurements)")
    precondition(model.note.isEmpty && model.results.isEmpty && model.entries.count == 1 && library.items.count == 3)
    print("PASS: a search lists versions, only the chosen one is downloaded, the agent is asked on request")

    // A noted song is downloaded into its own entry, by link or after a search.
    model.fetch(library.items.first { $0.id == noted }!)
    finish("noted song")
    precondition(library.items.count == 3 && library.items.allSatisfy { library.audio($0) != nil } && lines(searches) == 1)
    let apple = try library.add([Favorite(title: "Song7", artist: "Iris", recording: URL(string: "https://music.apple.com/us/song/morning/111"))])
    model.fetch(library.items[0])
    finish("search for a noted song")
    precondition(model.results.first?.item == apple && model.note == "Iris Song7")
    model.download(model.results[0].songs[1])
    finish("download for a noted song")
    let filled = library.items.first { $0.id == apple }!
    precondition(library.items.count == 4 && library.audio(filled) != nil && filled.title == "Song7" && filled.recording?.host == "music.apple.com")
    // The file has the names of the catalog, or else those of the site.
    func names(_ item: Favorite) throws -> [String?] {
        let engine = Engine(tools: Tools(), backend: "", root: temp, report: { _ in })
        let info = try engine.parse(engine.run("ffprobe", ["-v", "error", "-show_entries", "stream_tags", "-of", "json", library.audio(item)!.path]))
        let tags = (info["streams"] as? [Object])?.first?["tags"] as? Object
        return [tags?["title"] as? String, (tags?["artist"] ?? tags?["ARTIST"]) as? String]
    }
    let written = try names(filled)
    precondition(written == ["Song7", "Iris"], "\(written)")
    submit("https://youtu.be/vidNAMES__1")
    let split = library.items.first { $0.recording?.absoluteString.hasSuffix("vidNAMES__1") == true }!, splitNames = try names(split)
    precondition(split.title == "Meadow (Live)" && split.artist == "Iris" && splitNames == ["Meadow (Live)", "Iris"], "\(split) \(splitNames)")
    precondition(library.audio(split)!.lastPathComponent == "Iris - Meadow (Live) [vidNAMES__1].opus")
    try library.remove(split.id)
    _ = try library.add([.bookmark(Discovery.from("https://youtu.be/ABC12345678?t=30")!)])
    model.fetch(library.items[0])
    finish("unnamed moment")
    precondition(reads == 1 && model.results.isEmpty && model.entries.first?.failed == true, "Its video can't be read here")
    reads = 0
    model.note = ""
    model.options.forgetSong()

    // Its file was deleted, the folder around it wasn't. The new one takes its place.
    let lost = library.audio(filled)!
    try fm.removeItem(at: lost)
    pump { await library.sync() }
    precondition(library.audio(library.items.first { $0.id == apple }!) == nil)
    try library.edit({ var song = library.items.first { $0.id == apple }!; song.recording = URL(string: youtube + "vid0007___1"); return song }())
    model.fetch(library.items.first { $0.id == apple }!)
    finish("deleted file")
    let restored = library.items.first { $0.id == apple }!
    precondition(model.failures.isEmpty && restored.files?.count == 1 && restored.files != [lost] && library.audio(restored) != nil)
    // A failure is explained although the results on screen belong to another song.
    submit("Song1")
    try library.add([Favorite(title: "Blocked", recording: URL(string: youtube + "vid0099___9"))])
    model.fetch(library.items[0])
    finish("blocked song")
    precondition(model.results.count == 1 && model.status.contains("Blocked") && model.status.contains("blocked"))
    try library.remove(library.items[0].id)

    // A link already names its recording.
    model.note = "https://youtu.be/LINK1234567"
    precondition(model.action == "下载")
    let before = lines(searches)
    submit(model.note)
    precondition(lines(searches) == before && library.download(of: URL(string: youtube + "LINK1234567")) != nil && model.note.isEmpty)
    submit(youtube + "DOTS1234567")
    let visible = library.download(of: URL(string: youtube + "DOTS1234567"))!
    precondition(visible.lastPathComponent == "Ready-For It? [DOTS1234567].opus", visible.lastPathComponent)
    func stopAtSecond(_ step: String) {
        model.submit()
        let patience = Date().addingTimeInterval(10)
        while model.current < 2 && Date() < patience { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        model.stop()
        finish(step)
    }
    model.note = youtube + "FAST1234567\n" + youtube + "WAIT1234567"
    stopAtSecond("stopped links")
    precondition(model.status.hasPrefix("已停止 · 已下载 1 首") && model.entries.count == 1 && !model.entries[0].failed)
    print("PASS: noted songs and links download without a needless search")

    // A playlist is searched at once, with one version chosen per song.
    try Data(#"{"songs":[{"id":"S1","picks":["vid0011___4"],"certain":true},{"id":"S2","picks":["vid0012___9"]},{"id":"S3","picks":[]}]}"#.utf8).write(to: answer)
    submit("00:10 Song11\n01:20 Song12\n02:30 Song13\n03:40 Broken")
    precondition(model.playlist.isEmpty && model.results.map(\.pick) == ["vid0011___4", "vid0012___9", nil, nil] && lines(requests) == 2)
    precondition(model.selected == [0, 1] && model.action == "下载 2 首" && model.results[3].failure != nil && model.results.map(\.certain) == [true, false, false, false])
    model.submit()
    finish("batch")
    precondition(model.selected == [1] && model.failures["vid0012___9"] != nil && model.results.count == 4, "What failed stays selected for another try")
    let song = library.items.first { $0.recording?.absoluteString.hasSuffix("vid0011___4") == true }!
    precondition(song.sources.first?.seconds == 10)
    model.selected = [2]
    model.results[2].pick = model.results[2].songs[0].id
    model.keepInput()
    precondition(library.items.contains { $0.title == "Song13" && $0.sources.first?.seconds == 150 && library.audio($0) == nil })
    precondition(model.results[1].songs.count == 5, "Other versions stay available")
    model.results[1].pick = model.results[1].songs[1].id
    model.selected = [1]
    let link = model.results[1].picked?.link
    model.submit()
    finish("another version")
    precondition(library.download(of: link) != nil && model.results.count == 4 && !model.note.isEmpty, "Song13 is still to do")
    model.choose(model.results[2].songs[0], at: 2)
    model.submit()
    finish("last of the batch")
    precondition(model.results.isEmpty && model.note.isEmpty)
    try Data(#"{"songs":[{"id":"S1","picks":[]},{"id":"S2","picks":["made-up"]}]}"#.utf8).write(to: answer)
    submit("1. Song21 Iris\n2. Song22 Iris")
    precondition(model.results.count == 2 && model.selected.isEmpty && model.status.hasPrefix("没有找到合适的版本"))
    for (index, id) in ["FAST7654321", "WAIT7654321"].enumerated() {
        model.results[index].songs = [Song(id: id, title: id, channel: "C")]
        model.choose(model.results[index].songs[0], at: index)
    }
    stopAtSecond("stopped batch")
    precondition(model.status.hasPrefix("已停止 · 已下载 1 首") && model.results.count == 2 && model.selected == [1], model.status)

    // A report from the background never comes after the step that follows it.
    var shown = 0, late = 0
    pump {
        for step in 1...3000 {
            try? await Downloader.inBackground { DispatchQueue.main.async { shown = step } }
            if shown != step { late += 1 }
        }
    }
    precondition(late == 0, "\(late) late reports")

    // Too long for one go: the user picks the lines to search.
    settings.maxBatchSize = 10
    let count = lines(searches)
    submit((1...12).map { String(format: "%02d:00 Song%d", $0, $0) }.joined(separator: "\n"))
    model.toggle(11)
    precondition(!model.selected.contains(11), "The limit holds for every tick")
    precondition(model.playlist.count == 12 && model.results.isEmpty && lines(searches) == count && model.action == "搜索 10 首")
    model.selected = [0, 1]
    try Data("{}".utf8).write(to: answer)
    model.submit()
    finish("chosen lines")
    precondition(lines(searches) == count + 1 && model.results.map(\.query) == ["Song1", "Song2"] && model.status.contains("未经 Agent 核对"))
    precondition(model.selected == [1], "Song1 is downloaded already")

    model.note = "Slow"
    model.submit()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    model.stop()
    finish("stop")
    precondition(model.status == "已停止" && model.entries.isEmpty && model.note == "Slow")
    submit("Broken")
    precondition(model.entries.count == 1 && model.entries[0].failed && model.results.isEmpty)
    print("PASS: one version per song of a playlist, retries, long lists, stop and empty searches")

    // A description is a job for the agent, and the button says so. What it suggests is for the user to choose from.
    settings.autoClearInput = true
    model.note = "适合雪山航拍的歌"
    precondition(model.asksAgent && model.canChooseAgent && model.action == "请 Codex 找歌")
    model.options.agent = false
    precondition(!model.asksAgent && model.action == "搜索")
    var asked = lines(requests)
    submit("适合雪山航拍的歌")
    precondition(lines(requests) == asked && model.results.count == 1, "The user chose a plain search")
    model.options.agent = nil
    try Data(#"{"songs":[{"artist":"Iris","title":"Song31","reason":"开阔的弦乐"},{"artist":"Leo","title":"Unknown Song39","reason":"慢板 https://x.example"},{"title":""}],"suggested":true}"#.utf8).write(to: answer)
    model.clear()
    model.submit()
    finish("suggestions")
    precondition(lines(requests) == asked + 1 && model.results.map(\.query) == ["Iris Song31", "Leo Unknown Song39"] && model.results.map(\.certain) == [true, false])
    precondition(model.selected.isEmpty && model.action == "下载" && model.results[1].reason == "慢板" && model.status.contains("推荐了 2 首") && model.status.contains("1 首待确认"))
    model.note = "JVKE的热门BGM"
    precondition(!model.asksAgent && model.results.isEmpty)
    model.options.agent = true
    precondition(model.action == "请 Codex 找歌", "The user can ask for any text")

    // Songs like one from the catalog. Only its artist and title leave the Mac, and it isn't suggested itself.
    var reference = library.items.first { $0.id == apple }!
    let before42 = reference
    reference.note = "secret note"
    try library.edit(reference, from: before42)
    model.similar(to: reference)
    precondition(model.isReady && model.asksAgent && !model.canChooseAgent)
    model.options.evidence = "更安静 https://private.example"
    try Data(#"{"songs":[{"artist":"Iris","title":"Song7 (Live)"},{"artist":"Iris","title":"Song32"},{"artist":"Leo","title":"Song33"}],"suggested":true}"#.utf8).write(to: answer)
    model.submit()
    finish("similar songs")
    let sent = try String(contentsOf: prompt, encoding: .utf8)
    precondition(sent.contains("更安静") && !sent.contains("private.example") && sent.contains("Iris · Song7") && !sent.contains("secret note") && !sent.contains("music.apple.com") && !sent.contains(folder.path))
    precondition(model.results.map(\.query) == ["Iris Song32", "Leo Song33"])
    model.options.forgetSong()

    // A moment in a video. Its public text names the song, so nobody is asked.
    asked = lines(requests)
    model.note = "https://www.bilibili.com/video/BV12g4y137UA/"
    precondition(model.action == "搜索" && model.hasVideo && !model.hasClues)
    model.options.position = "03:42"
    precondition(model.action == "按线索找歌")
    model.submit()
    finish("moment")
    precondition(reads == 1 && lines(requests) == asked && model.results.map(\.query) == ["Song42"] && model.status.contains("03:42"), model.status)
    model.keep(model.results[0].songs[0])
    precondition(library.items[0].sources.first?.seconds == 222 && library.items[0].sources.first?.link?.host == "www.bilibili.com")
    model.options.position = "3点"
    model.submit()
    finish("bad time")
    precondition(reads == 1 && model.entries.first?.text.contains("时间点格式") == true)
    // Without a name in the text the agent gets the clues, without the link.
    submit("")
    model.options.forgetSong()
    model.options.evidence = "片尾字幕 Music by Iris"
    try Data(#"{"songs":[{"artist":"Iris","title":"Song44","reason":"字幕写了 Iris"}]}"#.utf8).write(to: answer)
    model.submit()
    finish("clues")
    precondition(lines(requests) == asked + 1 && model.results.map(\.query) == ["Iris Song44"] && model.status.contains("认为是「Iris Song44」") && model.status.contains("字幕写了 Iris"))
    try Data(#"{"songs":[],"question":"是哪一年的演出？"}"#.utf8).write(to: answer)
    model.submit()
    finish("question")
    precondition(model.entries.first?.text == "是哪一年的演出？" && model.results.isEmpty)
    model.options.forgetSong()
    print("PASS: the agent suggests songs with reasons, references and clues stay private, a known moment needs no agent")

    // Conditions that need no agent.
    model.options.short = true
    model.options.version = .live
    submit("Song45")
    precondition(model.results[0].songs.count == 8 && !model.results[0].songs.contains { $0.id == "vid0045___1" } && model.results[0].query == "Song45")
    let lastSearch = try String(contentsOf: searches, encoding: .utf8)
    precondition(lastSearch.hasSuffix("ytsearch20:Song45 live\n"))
    model.options = SearchOptions(sites: [.youtube])

    // Another version takes the place of the one a song has. Its name, notes and old file stay.
    let current = library.items.first { $0.id == apple }!, oldFile = library.audio(current)!
    model.change(current)
    finish("other versions")
    precondition(model.results.first?.item == apple && model.results[0].replacing && model.note == "Iris Song7")
    model.download(model.results[0].songs[3])
    finish("replacement")
    var replaced = library.items.first { $0.id == apple }!
    precondition(replaced.recording?.absoluteString.hasSuffix("vid0007___3") == true && library.audio(replaced) != oldFile && replaced.files?.last == oldFile)
    precondition(replaced.note == "secret note" && replaced.title == "Song7" && fm.fileExists(atPath: oldFile.path))
    pump { await library.sync() }
    precondition(library.items.first { $0.id == apple } == replaced, "The next scan keeps the order")
    let total = library.items.count
    model.change(replaced)
    finish("other versions again")
    model.keep(model.results[0].songs[4])
    replaced = library.items.first { $0.id == apple }!
    precondition(replaced.recording?.absoluteString.hasSuffix("vid0007___4") == true && library.items.count == total)
    // The version of another song is refused before anything is downloaded or changed.
    let other = library.items.first { $0.id != apple && Engine.videoID($0.recording ?? URL(string: "https://example.com")!) != nil && library.audio($0) != nil }!
    model.change(replaced)
    finish("a version that is taken")
    model.results[0].songs.append(Song(id: Engine.videoID(other.recording!)!, title: "Taken", channel: "C"))
    model.download(model.results[0].songs.last!)
    finish("taken version")
    precondition(library.items.first { $0.id == apple } == replaced && library.items.first { $0.id == other.id } == other)
    precondition(model.failures.values.contains { $0.contains(other.title) })
    // A song that is only known as a moment in a video can be found by it.
    let moment = try library.add([.bookmark(Discovery(link: URL(string: "https://www.bilibili.com/video/BV12g4y137UA/"), seconds: 370, caption: ""))])
    model.fetch(library.items.first { $0.id == moment }!)
    finish("noted moment")
    precondition(model.results.map(\.query) == ["Song43"] && model.results[0].item == moment)
    model.download(model.results[0].songs[0])
    finish("noted moment downloaded")
    let named = library.items.first { $0.id == moment }!
    precondition(library.audio(named) != nil && !named.isUntitled && named.sources.count == 1 && model.options == SearchOptions(sites: [.youtube]))
    print("PASS: length and version filters, replacing a version and naming a noted moment")

    // The song a version is wanted for isn't forgotten when the search is changed or fails.
    settings.autoClearInput = true
    let wanted = library.items.first { $0.id == apple }!, songCount = library.items.count
    model.change(wanted)
    finish("change again")
    precondition(model.target == Downloader.Target(item: apple, title: "Song7", replacing: true))
    model.options.version = .live
    model.note = "Iris Song7 Tokyo"
    model.submit()
    finish("changed words")
    precondition(model.results[0].item == apple && model.results[0].replacing)
    model.keep(model.results[0].songs[5])
    let relinked = library.items.first { $0.id == apple }!
    precondition(library.items.count == songCount && relinked.recording?.absoluteString.hasSuffix("vid0007___5") == true && relinked.title == "Song7")
    // The file is of the version before, so this one can be downloaded, and it goes first.
    let heard = library.audio(relinked)!
    precondition(library.needsDownload(relinked))
    model.fetch(relinked)
    finish("the new version")
    let current7 = library.items.first { $0.id == apple }!
    precondition(!library.needsDownload(current7) && library.audio(current7) != heard && current7.files?.contains(heard) == true && library.items.count == songCount)
    model.dropTarget()
    model.submit()
    finish("an ordinary search")
    precondition(model.results[0].item == nil && !model.results[0].replacing)
    model.change(current7)
    finish("change, then start over")
    model.note = ""
    precondition(model.target == nil && model.results.isEmpty)
    // Asked for a preferred version, the agent is told which.
    submit("Song46")
    try Data(#"{"songs":[{"id":"S1","picks":["vid0046___2"],"certain":true}]}"#.utf8).write(to: answer)
    model.recommend()
    finish("live version")
    let question = try String(contentsOf: prompt, encoding: .utf8)
    precondition(question.contains("Song46 live") && model.results[0].songs[0].id == "vid0046___2")
    model.options = SearchOptions(sites: [.youtube])

    // Several guesses for one moment. Only one of them can be the song.
    let puzzle = try library.add([.bookmark(Discovery(link: URL(string: "https://youtu.be/ABC12345678"), seconds: 95, caption: ""))])
    model.fetch(library.items.first { $0.id == puzzle }!)
    finish("unreadable video")
    precondition(model.target?.item == puzzle && model.results.isEmpty)
    model.options.evidence = "弦乐开头，女声"
    try Data(#"{"songs":[{"artist":"Iris","title":"Song47","reason":"弦乐"},{"artist":"Leo","title":"Song48"}],"suggested":false}"#.utf8).write(to: answer)
    model.submit()
    finish("guesses")
    precondition(model.choosesOne && model.selected.isEmpty && model.status.contains("试听后勾选"))
    model.toggle(0)
    model.toggle(1)
    precondition(model.selected == [1] && model.action == "下载 1 首")
    let sofar = library.items.count
    model.keepInput()
    let solved = library.items.first { $0.id == puzzle }!
    precondition(library.items.count == sofar && solved.title == "Leo Song48" && Engine.videoID(solved.recording!) == "vid0048___0" && solved.sources.count == 1)
    // A song that was removed in the meantime comes back as a new one instead of getting lost.
    try library.remove(puzzle)
    model.toggle(0)
    model.keepInput()
    precondition(library.items.count == sofar && library.items[0].id != puzzle && library.items[0].title == "Iris Song47")
    model.note = ""

    // Guesses for a moment that isn't in the catalog aren't ticked either.
    model.forget()
    model.options.evidence = "弦乐开头，女声"
    model.submit()
    finish("free guesses")
    precondition(model.results.count == 2 && model.selected.isEmpty && !model.choosesOne)
    model.clear()

    // The time belongs to the video. Without one it isn't used, with one it is saved along.
    model.options.position = "3点"
    model.options.evidence = "00:10 Song49"
    model.submit()
    finish("time without a video")
    precondition(model.results.map(\.query) == ["Song49"], model.entries.first?.text ?? "")
    model.note = "https://www.bilibili.com/video/BV12g4y137UA/?p=3"
    model.keepInput()
    precondition(model.collectionError.contains("时间点格式") && library.items.count == sofar)
    model.collectionError = ""
    model.options.evidence = ""
    model.options.position = "01:23"
    model.keepInput()
    precondition(library.items.count == sofar + 1 && library.items[0].sources[0].seconds == 83)
    model.note = ""

    // Text from a screenshot arrives late. It is for the song that was looked for when it was opened.
    model.forget()
    model.readClues { try await Task.sleep(for: .milliseconds(80)); return "late" }
    precondition(model.reading)
    model.forget()
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    precondition(model.options.evidence.isEmpty && !model.reading)
    model.note = "https://youtu.be/ABC12345678\n片尾字幕\n00:10 Song49"
    precondition(model.hasClues && !model.submitsDownload)
    model.submit()
    finish("typed clues in main editor")
    precondition(model.results.map(\.query) == ["Song49"])
    model.note = "海边的歌"
    model.readClues { "字幕" }
    while model.reading { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(model.options.evidence == "字幕" && model.note == "海边的歌" && model.hasClues)
    model.readClues { "  " }
    while model.reading { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(!model.clueProblem.isEmpty && model.options.evidence == "字幕")
    model.readClues { "https://youtu.be/ABC12345678" }
    while model.reading { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(model.options.evidence == "https://youtu.be/ABC12345678" && !model.submitsDownload)
    model.removeImage()
    precondition(!model.hasClues && model.note == "海边的歌" && model.clueProblem.isEmpty)
    model.note = ""
    model.forget()

    // Without an agent the button doesn't promise one.
    model.note = "晴天"
    model.options.agent = true
    precondition(model.asksAgent)
    model.backend = ""
    precondition(!model.asksAgent && model.action == "搜索")
    model.backend = "codex"
    model.options = SearchOptions(sites: [.youtube])
    model.note = ""
    print("PASS: a wanted version survives a changed search, one guess per song, late text and hidden conditions stay out")

    let addresses = try Engine(tools: model.tools, backend: "", root: temp, report: { _ in }).streams(Video(known: "vid0001___0", on: .youtube))
    precondition(addresses.compactMap(\.url?.lastPathComponent) == ["audio", "both", "file"], "Streamed sound first, never a picture without sound")

    // A playlist on YouTube becomes a playlist here. A link to one video in it is only about that video.
    let list = "https://www.youtube.com/playlist?list=PLabcdefghij1234"
    precondition(Engine.playlistID("https://www.youtube.com/watch?v=vid0061___0&list=PLabcdefghij1234") == nil && Engine.playlistID(list) != nil)
    precondition(Engine.playlistID("https://example.com/playlist?list=PLabcdefghij1234") == nil && Engine.playlistID("https://www.youtube.com/playlist?list=--exec") == nil)
    settings.autoClearInput = false
    settings.maxBatchSize = 20
    model.forget()
    model.note = list
    precondition(model.action == "读取歌单")
    let already = try library.add([Favorite(title: "Mine", recording: URL(string: youtube + "vid0061___0"))])
    model.fetch(library.items.first { $0.id == already }!)
    finish("a song of the list that is here already")
    submit(list)
    precondition(model.results.map(\.query) == ["One", "Two", "Three"] && model.selected == [1, 2], "What is here isn't downloaded again")
    precondition(model.destination == .new("Road Trip") && library.playlists.isEmpty)
    model.submit()
    finish("playlist download")
    let trip = library.playlists.first!
    func names(_ list: Playlist) -> [String] { list.songs.compactMap { id in library.items.first { $0.id == id }?.title } }
    precondition(library.playlists.count == 1 && trip.name == "Road Trip" && names(trip) == ["Mine", "Video vid0063___0"], "In the order of the list, with the song that was here")
    precondition(model.failures.keys.first == "vid0064___9" && model.destination == .playlist(trip.id))
    model.destination = nil
    model.selected = [2]
    model.keepInput()
    precondition(library.playlists[0].songs.count == 2, "Only into a playlist when asked to")
    model.destination = .playlist(trip.id)
    model.keepInput()
    precondition(library.playlists.count == 1 && library.playlists[0].songs.count == 3)
    settings.autoClearInput = true
    submit("00:00 Song71\n01:00 Song72\n02:00 Song73")
    precondition(model.results.count == 3 && model.destination == nil && model.suggestedName.hasPrefix("歌单 "))
    model.destination = .new("Road Trip")
    model.submit()
    finish("a pasted list into a new playlist")
    precondition(library.playlists.map(\.name) == ["Road Trip", "Road Trip 2"] && library.playlists[1].songs.count == 3)
    precondition(model.results.isEmpty && model.destination == nil && model.note.isEmpty, "The next list starts without a playlist")
    // Several noted songs whose links say what to download need no search.
    let soFar = lines(searches)
    try library.add([Favorite(title: "N1", recording: URL(string: youtube + "vid0081___0")), Favorite(title: "N2", recording: URL(string: youtube + "vid0082___0")), Favorite(title: "N3")])
    let missing = library.items.filter { library.audio($0) == nil && ["N1", "N2", "N3"].contains($0.title) }
    model.fetch(missing)
    finish("several noted songs")
    precondition(lines(searches) == soFar && missing.filter { item in library.items.first { $0.id == item.id }.flatMap(library.audio) == nil }.map(\.title) == ["N3"])
    precondition(model.tune(library.items.first { $0.title == "N3" }!) == nil && model.tune(library.items.first { $0.title == "N1" }!)?.picture == URL(string: "https://i.ytimg.com/vi/vid0081___0/mqdefault.jpg"))
    precondition(model.tune(Song(id: "vid0081___0", title: "N1", channel: "")).isPreview == false && model.tune(Song(id: "vid0081___1", title: "N1", channel: "")).isPreview)

    // A song that fails at first gets its place in the list when it is tried again.
    settings.autoClearInput = false
    submit("https://www.youtube.com/playlist?list=PLorder12345")
    model.submit()
    finish("a list with a failure")
    let ordered = library.playlists.last!.id
    func titles(_ id: UUID) -> [String] { library.playlists.first { $0.id == id }.map(names) ?? [] }
    precondition(titles(ordered) == ["Video vid0091___0", "Video vid0093___0"] && model.selected == [1])
    try Data().write(to: fixed)
    model.submit()
    finish("the one that failed")
    try fm.removeItem(at: fixed)
    precondition(titles(ordered) == ["Video vid0091___0", "Video vid0092___9", "Video vid0093___0"], "\(titles(ordered))")
    // A playlist the user had before only gets what is ticked, at its end.
    let calm = try library.makePlaylist("Calm", songs: [already])
    submit("https://www.youtube.com/playlist?list=PLorder12345")
    precondition(model.selected.isEmpty)
    model.destination = .playlist(calm)
    model.selected = [2]
    model.submit()
    finish("one song into an older playlist")
    precondition(titles(calm) == ["Mine", "Video vid0093___0"], "\(titles(calm))")
    model.destination = .playlist(calm)
    try library.removePlaylist(calm)
    precondition(model.destination == nil, "A playlist that is gone isn't a place any more")
    // Without a new song there is no new playlist.
    let lists = library.playlists.count
    submit("https://www.youtube.com/playlist?list=PLfails12345")
    precondition(model.selected == [1])
    model.submit()
    finish("nothing but a failure")
    precondition(library.playlists.count == lists && model.failures.count == 1)
    // A playlist with a single song is one too.
    submit("https://www.youtube.com/playlist?list=PLsingle1234")
    precondition(model.isBatch && model.results.count == 1 && model.action == "下载 1 首" && model.destination == .new("Lone"))
    model.submit()
    finish("a playlist with one song")
    precondition(library.playlists.last?.name == "Lone" && library.playlists.last?.songs.count == 1)
    // The library window says why its download failed, whatever the panel shows.
    try library.add([Favorite(title: "N4", recording: URL(string: youtube + "vid0097___9"))])
    precondition(!model.results.isEmpty)
    model.fetch(library.items[0])
    finish("a noted song that fails")
    precondition(model.fetchProblem.hasPrefix("N4") && !model.results.isEmpty, model.fetchProblem)
    // Songs that are removed while they are played, or before their turn.
    let turn = ["N1", "N2"].map { title in library.items.first { $0.title == title }! }
    model.play(turn[0], in: turn)
    precondition(model.player.tune?.song == turn[0].id && model.player.hasNext)
    try library.remove(turn[1].id)
    precondition(model.player.tune != nil && !model.player.hasNext)
    try library.remove(turn[0].id)
    precondition(model.player.tune == nil)

    // Two songs with the same file are two songs, for a click as well as when one of them is removed.
    try library.add([Favorite(title: "T1"), Favorite(title: "T2"), Favorite(title: "T3")])
    let shared = library.download(of: URL(string: youtube + "vid0091___0"))!
    func attach(_ title: String) throws -> Favorite {
        var song = library.items.first { $0.title == title }!
        song.files = [shared]
        try library.edit(song)
        return song
    }
    let twins = [try attach("T1"), try attach("T2")]
    model.play(twins[0], in: twins)
    precondition(model.player.state(of: .file(shared), song: twins[0].id).isOn && model.player.state(of: .file(shared), song: twins[1].id) == .idle)
    model.play(twins[1], in: twins)
    precondition(model.player.tune?.song == twins[1].id && model.player.playing)
    model.play(twins[1], in: twins)
    precondition(!model.player.playing)
    model.play(twins[0], in: twins)
    try library.remove(twins[1].id)
    precondition(model.player.tune?.song == twins[0].id && !model.player.hasNext)
    try library.remove(twins[0].id)
    precondition(model.player.tune == nil)

    // What was filed in one playlist says nothing about another one.
    let extra = library.items.first { $0.title == "T3" }!.id
    let firstPlace = try library.makePlaylist("First place"), secondPlace = try library.makePlaylist("Second place", songs: [library.item(for: shared)!.id, extra])
    submit("https://www.youtube.com/playlist?list=PLorder12345")
    model.destination = .playlist(firstPlace)
    model.selected = [0, 2]
    model.submit()
    // Changes after the click must not redirect the batch already submitted.
    model.destination = .playlist(secondPlace)
    finish("two songs in one place")
    model.destination = .playlist(secondPlace)
    model.selected = [1]
    model.keepInput()
    precondition(titles(secondPlace) == [titles(firstPlace)[0], "T3", "Video vid0092___9"], "\(titles(secondPlace))")
    model.destination = .playlist(firstPlace)
    model.selected = [1]
    model.keepInput()
    precondition(titles(firstPlace) == ["Video vid0091___0", "Video vid0092___9", "Video vid0093___0"], "\(titles(firstPlace))")
    // What the user took out of the list's own playlist stays out when the rest is tried again.
    submit("https://www.youtube.com/playlist?list=PLorder12345")
    model.selected = [0]
    model.submit()
    finish("a playlist for the list")
    guard case .playlist(let own) = model.destination else { preconditionFailure("No playlist") }
    let taken = library.playlists.last!.songs[0], stays = Array(titles(own).dropFirst())
    try library.take([taken], from: own)
    model.selected = [2]
    model.submit()
    finish("the rest of it")
    precondition(titles(own) == stays, "\(titles(own))")
    // The playlist is deleted while songs for it are downloaded. That is no failure.
    let brief = try library.makePlaylist("Brief")
    model.destination = .playlist(brief)
    model.selected = [0]
    model.submit()
    try library.removePlaylist(brief)
    finish("a playlist that is gone")
    precondition(model.collectionError.isEmpty && !library.playlists.contains { $0.id == brief }, model.collectionError)

    // Another catalog knows nothing of this list, or of what went wrong before.
    try library.add([Favorite(title: "N5", recording: URL(string: youtube + "vid0098___9"))])
    model.fetch(library.items[0])
    finish("another one that fails")
    precondition(!model.fetchProblem.isEmpty)
    let elsewhere = temp.appendingPathComponent("elsewhere.tccatalog"), here = library.file.url
    _ = try CatalogFile.create(at: elsewhere, folder: temp.appendingPathComponent("elsewhere"))
    try library.open(elsewhere)
    model.catalogChanged()
    precondition(model.fetchProblem.isEmpty && model.destination == nil && model.isBatch)
    model.destination = .new("Elsewhere")
    model.selected = [2]
    model.submit()
    finish("the same list in another catalog")
    precondition(library.playlists.map(names) == [["Video vid0093___0"]], "\(library.playlists.map(names))")
    try library.open(here)
    model.catalogChanged()
    print("PASS: a list keeps its order over a retry, older playlists only get what is ticked, and removed songs stop")
    print("PASS: YouTube playlists, saving a list into a new or existing playlist, several noted songs at once")

    // Use the same fake yt-dlp and local silence. No real media or Agent requests.
    let suite = UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    let ipc = "/private/tmp/TrackCrate-" + suite
    let mcp = MCPService(model,defaults:prefs,endpoint:ipc + "/service.sock",confirm:{ _,_ in false })
    defer {
        mcp.shutdown()
        prefs.removePersistentDomain(forName:suite)
        try? fm.removeItem(atPath:ipc)
    }
    mcp.setEnabled(true)
    mcp.access = .direct
    settings.maxBatchSize = 10
    let beforeCalls = lines(requests)
    let oldCount = model.downloads.count
    model.note = (0...10).map { youtube + String(format: "vid%04d___0", 400+$0) }.joined(separator:"\n")
    model.submit()
    precondition(!model.working && model.downloads.count == oldCount && model.status.contains("请分批添加"))
    model.note = "draft to preserve"
    let item = try library.add([Favorite(title:"Offline sample", recording:URL(string:youtube+"vid0311___0"))])
    pump {
        let songs = try! await mcp.execute(.searchMusic,["site":"youtube","query":"Song312","limit":2])
        let hits = songs["items"] as! [Object]
        precondition(hits.count == 2)
        let link = hits[0]["url"] as! String
        model.fetch(library.song(item)!)
        let running = try! await mcp.execute(.download,["track_id":item.uuidString])
        precondition(running["source"] as? String == "app" && running["state"] as? String == "running")
        let byURL = try! await mcp.execute(.download,["url":"https://youtu.be/vid0311___0"])
        precondition(byURL["job_id"] as? String == running["job_id"] as? String)
        let next = try! await mcp.execute(.download,["url":link])
        let same = try! await mcp.execute(.download,["url":link])
        let job = next["job_id"] as! String
        precondition(next["state"] as? String == "queued" && same["job_id"] as? String == job)
        let skip = try! await mcp.execute(.download,["url":youtube+"vid0313___0"])
        let cancelled = try! await mcp.execute(.cancel,["job_id":skip["job_id"]!])
        precondition(cancelled["state"] as? String == "cancelled" && model.pendingDownloads.count == 2)
        let deadline = Date().addingTimeInterval(12)
        while model.working && Date() < deadline { try? await Task.sleep(for:.milliseconds(20)) }
        let ready = try! await mcp.execute(.status,["job_id":job])
        precondition(ready["state"] as? String == "completed" && (ready["track_ids"] as? [String])?.count == 1)
        precondition(model.pendingDownloads.isEmpty && library.audio(library.song(item)!) != nil)
        precondition(model.note == "draft to preserve" && lines(requests) == beforeCalls)
        let slow = try! await mcp.execute(.download,["url":youtube+"vid0314WAIT"])
        _ = try! await mcp.execute(.cancel,["job_id":slow["job_id"]!])
    }
    finish("MCP cancellation")
    precondition(model.downloads.last?.state == .cancelled)
    print("PASS: MCP search, shared App downloads, deduplication, queued and active cancellation without an Agent")
}

/// Songs from several sites, with fake tools that answer like the sites do.
@MainActor
func checkSites(settings: AppSettings) throws {
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let bin = temp.appendingPathComponent("bin"), folder = temp.appendingPathComponent("BGM")
    try fm.createDirectory(at: bin, withIntermediateDirectories: true)
    let clears = settings.autoClearInput
    defer {
        settings.autoClearInput = clears
        try? fm.removeItem(at: temp)
    }
    let calls = temp.appendingPathComponent("calls"), refuses = temp.appendingPathComponent("refuses")
    let blocked = temp.appendingPathComponent("blocked"), slow = temp.appendingPathComponent("slow")
    let prompt = temp.appendingPathComponent("prompt"), answer = temp.appendingPathComponent("answer"), sound = temp.appendingPathComponent("sound.m4a")
    let real = Tools()
    _ = try Engine(tools: real, backend: "", root: temp, report: { _ in })
        .run("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "color=s=64x36:d=2", "-f", "lavfi", "-i", "anullsrc=d=2", "-shortest", "-f", "mp4", sound.path])
    func script(_ name: String, _ body: String) throws {
        let file = bin.appendingPathComponent(name)
        try Data(("#!/bin/sh\necho \"\(name) $*\" >> '\(calls.path)'\n" + body).utf8).write(to: file)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
    let one = "7369787872284511493", two = "7154382037573438747", gone = "7000000000000000001", clip = "7540627736889691431"
    try script("yt-dlp", """
    for last; do :; done
    case " $* " in *" -o "*) [ -f '\(slow.path)' ] && sleep 1.5;; esac
    case " $* " in
    *" --print "*) [ -f '\(blocked.path)' ] && { echo 'ERROR: blocked' >&2; exit 1; }
       printf '%s\\n' '{"id":"\(one)","title":"Song1 on\\nTikTok","channel":"T","duration":34}'; echo 'ERROR: blocked' >&2; exit 1;;
    *ytsearch*) case "$last" in *NoTube*) echo '{"entries":[]}';; *) echo '{"entries":[{"id":"vid0001___0","title":"Song1 A","channel":"C","duration":200},{"id":"vid0001___1","title":"Song1 B","channel":"C","duration":201},{"id":"vid0001___2","title":"Song1 C","channel":"C","duration":202}]}';; esac;;
    *douyin.com/video/\(clip)" ")
       case " $* " in *cookie*) exit 81;; esac
       echo '{"id":"\(clip)","formats":[{"acodec":"aac","url":"https://f.zjcdn.com/audio.m4a"}]}';;
    *bilibili.com*) exit 90;;
    *tiktok.com*) cp '\(sound.path)' source.m4a; echo '{"id":"\(one)","title":"Song1 on TikTok #x","track":"original sound - T","artist":"T","album":"T"}';;
    *) exit 1;;
    esac
    """)
    try script("bili", "exit 80")
    try script("python", """
    [ "$1" = -I ] && [ "$2" = -B ] && [ -f "$3" ] || exit 82
    if [ "$4" = search ]; then
    [ "$HOME" != '\(home.path)' ] || exit 81
    case "$*" in *FirstSource*) sleep 0.6;; esac
    [ -f '\(refuses.path)' ] && { echo '{"ok":false,"error":{"code":"rate_limited","retry_after_seconds":45}}'; exit 1; }
    echo '{"ok":true,"data":[{"bvid":"BV1gb4y127eg","title":"<em>Song1</em> &amp; more","author":"U","duration":"3:26","pic":"//i1.hdslb.com/a.jpg"},{"bvid":"BV1iR4y127wd","title":"Long","author":"U","duration":"100:8"},{"bvid":"bad","title":"x"}]}'
    exit
    fi
    if [ "$5" = BV1iR4y127wd ]; then
    case "$4" in
    info) echo '{"ok":true,"data":{"bvid":"BV1iR4y127wd","title":"Four parts","pages":[{"page":1,"cid":11,"part":"Part 1"},{"page":2,"cid":12,"part":"Part 2"},{"page":3,"cid":13,"part":"Part 3"},{"page":4,"cid":14,"part":"Part 4"}]}}';;
    audio) cp '\(sound.path)' source.m4a; printf '{"ok":true,"data":{"bvid":"%s","id":"%s-p%s","title":"Part %s"}}' "$5" "$5" "$7" "$7";;
    streams) printf '{"ok":true,"data":{"bvid":"%s","id":"%s-p%s","urls":["https://h/%s.m4s"]}}' "$5" "$5" "$7" "$7";;
    *) exit 83;;
    esac
    exit
    fi
    [ "$5" = BV1gb4y127eg ] || exit 83
    case "$4" in
    audio) cp '\(sound.path)' source.m4a; echo '{"ok":true,"data":{"bvid":"BV1gb4y127eg","id":"BV1gb4y127eg","title":"Song1 on Bili","uploader":"U"}}';;
    streams) echo '{"ok":true,"data":{"bvid":"BV1gb4y127eg","urls":["https://h/low.m4s","https://h/high.m4s"]}}';;
    info) echo '{"ok":true,"data":{"bvid":"BV1gb4y127eg","title":"One part","pages":[{}]}}';;
    subtitles) echo '{"ok":true,"data":{"bvid":"BV1gb4y127eg","items":[{"from":216,"to":220,"content":"Iris discusses Meadow"}]}}';;
    comments) echo '{"ok":true,"data":{"bvid":"BV1gb4y127eg","comments":{}}}';;
    *) exit 83;;
    esac
    """)
    try script("curl", """
    out=; next=; for a; do [ "$next" = o ] && out="$a"; next=; [ "$a" = -o ] && next=o; last="$a"; done
    case "$last" in
    *get_iframe_by_video?video_id=\(clip)) echo '{"data":{"video_title":"Song1 live #十年"},"err_no":0}';;
    *get_iframe_by_video*) echo '{"data":{},"err_msg":"非公开视频","err_no":28003004}';;
    https://f.zjcdn.com/*) cp '\(sound.path)' "$out";;
    *) exit 6;;
    esac
    """)
    try script("codex", """
    if [ "$1" = login ]; then echo 'Logged in using ChatGPT' >&2; exit 0; fi
    cat > '\(prompt.path)'; [ -f '\(slow.path)' ] && sleep 0.4; cat '\(answer.path)'
    """)
    try Data("""
    {"videos":[{"url":"https://www.douyin.com/video/\(clip)","title":"made up","author":""},{"url":"https://www.douyin.com/video/\(gone)"},{"url":"https://www.tiktok.com/@t/video/\(one)?x=1"},
    {"url":"https://www.tiktok.com/@t/video/\(two)"},{"url":"https://www.tiktok.com/@t"},{"url":"https://evil.example/video/\(two)"},{"url":"https://youtu.be/ABC12345678"}]}
    """.utf8).write(to: answer)
    func called(_ text: String) -> Int { ((try? String(contentsOf: calls, encoding: .utf8)) ?? "").components(separatedBy: "\n").count { $0.contains(text) } }

    let library = TrackCollection(at: temp.appendingPathComponent("sites.tccatalog"), folder: folder)
    var questions = 0, opened = 0, usePublicMetadata = false
    var list = TrackList(source: "视频标题", rows: [])
    var now = 0.0
    let session = SiteSession(now: { now })
    let model = Downloader(settings: settings, collection: library, player: Player(silent: true), session: session, review: {
        { _, _ in
            questions += 1
            return false
        }
    }, readVideo: { _ in throw Failure("offline") }, readList: { _, _ in list }, douyinFile: { id in
        opened += 1
        guard id == clip else { throw Failure("offline") }
        if usePublicMetadata { throw DouyinPage.ResolveError.noSource }
        return URL(string: "https://f.zjcdn.com/v?mime_type=video_mp4")!
    }, followLink: { url in
        switch url.absoluteString {
        case "https://v.douyin.com/abc/", "https://v.douyin.com/abc/?from=%E5%88%86%E4%BA%AB": URL(string: "https://www.douyin.com/video/\(clip)")!
        case "https://vm.tiktok.com/xyz/": URL(string: "https://www.tiktok.com/@/video/\(one)")!
        case "https://b23.tv/part": URL(string: "https://www.bilibili.com/video/BV1gb4y127eg/?p=2")!
        default: throw Failure("打不开这个短链接")
        }
    })
    let provider = model.backend, sites = model.options.sites
    defer {
        model.backend = provider
        model.options.sites = sites
    }
    model.tools.dirs = [bin.path] + real.dirs
    model.backend = ""
    model.options.sites = Set(Site.allCases)
    settings.autoClearInput = false
    func wait(_ label: String, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(20)
        while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(done(), label)
    }
    func submit(_ note: String) {
        model.note = note
        model.submit()
        wait(note) { !model.working }
    }

    model.note = "FirstSource"
    model.submit()
    wait("early YouTube results") { model.working && model.results.first?.songs.count == 3 }
    let partial = model.results[0]
    precondition(partial.songs.allSatisfy { $0.site == .youtube })
    wait("Bilibili results") { !model.working }
    precondition(model.results[0].id == partial.id && model.results[0].songs.count == 5)
    let searches = called("ytsearch"), lookups = called("bili_media.py search")
    submit("Iris - A\nIris - B\nIris - A\nIris - C")
    precondition(model.results.count == 4 && called("ytsearch") == searches + 3 && called("bili_media.py search") == lookups + 3)
    submit("Iris - A")
    precondition(called("ytsearch") == searches + 3 && called("bili_media.py search") == lookups + 3)
    now += 121
    submit("Iris - A")
    precondition(called("ytsearch") == searches + 4 && called("bili_media.py search") == lookups + 4)
    print("PASS: first source is visible early, duplicate lines share requests, successful results expire")

    // Both open sites are searched, and the results are mixed. Nobody is asked without an agent.
    submit("Song1")
    let ids = model.results[0].songs.map(\.id)
    precondition(ids == ["vid0001___0", "BV1gb4y127eg", "vid0001___1", "BV1iR4y127wd", "vid0001___2"], "\(ids)")
    let bili = model.results[0].songs[1]
    precondition(bili.title == "Song1 & more" && bili.duration == 206 && bili.site == .bilibili && bili.link?.absoluteString == "https://www.bilibili.com/video/BV1gb4y127eg/")
    precondition(bili.picture?.absoluteString == "https://i1.hdslb.com/a.jpg@336w_190h_1c.jpg" && model.results[0].songs[3].duration == 6008)
    precondition(model.status == "5 个版本" && model.webSearch == nil && questions == 0)
    model.options.short = true
    submit("Song1")
    precondition(!model.results[0].songs.contains { $0.id == "BV1iR4y127wd" })
    model.options.short = false

    // A site that refuses is named, and isn't asked again for the rest of a list.
    now += 121
    try Data().write(to: refuses)
    submit("Song1")
    precondition(model.results[0].songs.count == 3 && model.status == "3 个版本 · B 站：请求过于频繁，请稍后再试", model.status)
    let before = called("bili_media.py search")
    submit("Song1 - A\nSong1 - B\nSong1 - C")
    precondition(model.results.count == 3 && called("bili_media.py search") == before && model.status.contains("B 站：请求过于频繁"), model.status)
    submit("NoTube")
    precondition(model.results.isEmpty && model.entries.first?.text.contains("频繁") == true)
    try fm.removeItem(at: refuses)
    now += 46

    // One site only.
    let tube = called("ytsearch")
    for site in [Site.youtube, .douyin, .tiktok] { model.options.toggle(site) }
    model.options.toggle(.bilibili)
    precondition(model.options.sites == [.bilibili], "One site always stays")
    submit("Song1")
    precondition(model.results[0].songs.allSatisfy { $0.site == .bilibili } && called("ytsearch") == tube)
    model.options.forgetSong()
    precondition(model.options.sites == [.bilibili] && model.options.count(video: false) == 1)
    print("PASS: YouTube and Bilibili are searched together, a refusal is named, sites can be left out")

    // The agent looks for the others on the web. Every link is looked up, and only those of the ticked sites count.
    model.options.sites = Set(Site.allCases)
    model.backend = "codex"
    submit("Song1")
    precondition(model.results[0].songs.count == 5 && model.webSearch?.sites == [.douyin, .tiktok], "The first results are there already")
    wait("web search") { model.webSearch?.state != .searching }
    precondition(model.webSearch?.state == .found(2) && questions == 0, "\(String(describing: model.webSearch))")
    let found = Array(model.results[0].songs.suffix(2))
    precondition(found.map(\.id) == [clip, one] && found.map(\.title) == ["Song1 live #十年", "Song1 on TikTok"] && found[1].duration == 34)
    let sent = try String(contentsOf: prompt, encoding: .utf8)
    precondition(sent.contains(#""query":"Song1""#) && sent.contains("douyin.com") && called("--web-search live") == 1)
    precondition(sent.contains("site:douyin.com/video/") && sent.contains("blocked"))
    precondition(called("https://www.tiktok.com/@t/video/\(one)") == 1 && called("/\(one)?x=1") == 0)
    precondition(model.webSearch?.label(.tiktok) == "TikTok 1 个" && model.webSearch?.canRetry == false)
    model.searchWeb()
    wait("same verified links twice") { model.webSearch?.state != .searching }
    precondition(model.webSearch?.state == .found(2) && model.results[0].songs.count == 7 && model.status == "7 个版本")

    let firstReply = try Data(contentsOf: answer)
    func webReply(_ json: String) throws {
        try Data(json.utf8).write(to: answer)
        submit("王力宏")
        wait("web report") { model.webSearch?.state != .searching }
    }
    model.options.sites = [.douyin, .tiktok]
    try webReply("""
    {"videos":[{"url":" https://www.douyin.com/video/\(clip) "},{"url":"https://www.douyin.com/video/\(clip)"}],"blocked":["tiktok.com"]}
    """)
    precondition(model.results[0].songs.map(\.id) == [clip] && model.webSearch?.state == .found(1))
    precondition(model.webSearch?.issues[.tiktok] == .restricted && model.webSearch?.canRetry == true)
    try webReply("""
    {"videos":[{"url":"https://www.douyin.com/video/\(gone)"},{"url":"https://www.tiktok.com/@t"}]}
    """)
    precondition(model.results[0].songs.isEmpty && model.webSearch?.issues[.douyin] == .unverified(1))
    precondition(model.webSearch?.issues[.tiktok] == .invalid && model.status == "暂无可用版本")
    try webReply(#"{"videos":[],"blocked":[]}"#)
    precondition(model.webSearch?.state == .found(0) && model.webSearch?.label(.douyin) == "抖音 未返回链接")
    try webReply(#"{"other":[]}"#)
    guard case .failed(let reason) = model.webSearch?.state, reason.contains("格式") else { preconditionFailure("Malformed results should be retryable") }
    let phrase = "王力宏 / A+B & c?#"
    let tt = URLComponents(url: Site.tiktok.searchPage(phrase)!, resolvingAgainstBaseURL: false)!
    precondition(tt.queryItems?.first?.value == phrase && tt.host == "www.tiktok.com")
    let dy = Site.douyin.searchPage(phrase)!
    precondition(dy.host == "www.douyin.com" && dy.absoluteString.contains("%2F") && dy.query == nil && dy.fragment == nil)
    try firstReply.write(to: answer)
    print("PASS: web search distinguishes restricted sites, rejected links, retries, empty and malformed replies")
    model.options.sites = [.douyin]
    submit("Song1")
    wait("one automatic site") { model.webSearch?.state == .found(1) }
    precondition(model.status == "1 个版本" && questions == 0, model.status)
    // Why another site didn't answer is still said when the web had something.
    now += 121
    try Data().write(to: refuses)
    model.options.sites = [.bilibili, .douyin]
    submit("Song1")
    wait("the web only") { model.webSearch?.state == .found(1) }
    precondition(model.status.hasPrefix("1 个版本 · ") && model.status.contains("频繁"), model.status)
    try fm.removeItem(at: refuses)
    now += 46
    model.options.sites = Set(Site.allCases)
    submit("Song1")
    wait("automatic web search") { model.webSearch?.state == .found(2) }
    precondition(questions == 0)
    // None of TikTok's videos opens here. What was found on Douyin stays.
    try Data().write(to: blocked)
    submit("Song1")
    wait("TikTok is blocked") { model.webSearch?.state != .searching }
    precondition(model.webSearch?.state == .found(1) && model.results[0].songs.last?.id == clip && model.status == "6 个版本", model.status)
    precondition(model.webSearch?.issues[.tiktok] == .unverified(2) && model.webSearch?.canRetry == true)
    // Without anything else that is why there is nothing, and it can be tried again.
    model.options.sites = [.tiktok]
    submit("Song1")
    wait("nothing but TikTok") { model.webSearch?.state != .searching }
    if case .failed = model.webSearch?.state {} else { preconditionFailure("\(String(describing: model.webSearch))") }
    model.options.sites = Set(Site.allCases)
    try fm.removeItem(at: blocked)
    // The search goes on beside a download and leaves the status line to it.
    try Data().write(to: slow)
    var said = [String]()
    submit("Song1")
    let watch = model.$status.sink { said.append($0) }
    model.download(model.results[0].songs[1])
    wait("both") { !model.working && model.webSearch?.state == .found(2) }
    watch.cancel()
    precondition(!said.contains { $0.contains("核对") } && said.contains { $0.hasPrefix("正在下载") } && model.results[0].songs.count == 7, "\(said)")
    // Another list ends it.
    submit("Song1")
    list = TrackList(source: "画面", rows: ["Song1 - A", "Song1 - B"])
    model.readPlaylist()
    precondition(model.webSearch == nil)
    wait("not a list") { !model.working }
    // Giving it up leaves nothing to show when there is nothing else.
    model.options.sites = [.douyin]
    submit("Song1")
    precondition(model.status == "由 Codex 上网找" && model.results[0].songs.isEmpty, model.status)
    model.giveUpWebSearch()
    precondition(model.webSearch == nil && model.results.isEmpty && model.status == "已停止")
    // Also beside a download from the library, which keeps the status line.
    submit("Song1")
    let noted = try library.add([Favorite(title: "Noted", recording: found[1].link)])
    model.fetch(library.items.first { $0.id == noted }!)
    precondition(model.working && model.webSearch != nil)
    model.giveUpWebSearch()
    precondition(model.results.isEmpty && model.status.contains("下载"), model.status)
    wait("the download") { !model.working }
    precondition(model.status.hasPrefix("已下载 1 首"), model.status)
    try library.remove(noted)
    try fm.removeItem(at: slow)
    // Only these two, and a search that is given up.
    model.options.sites = [.douyin, .tiktok]
    submit("Song1")
    wait("web only") { model.webSearch?.state == .found(2) }
    precondition(model.results[0].songs.map(\.id) == [clip, one] && model.status == "2 个版本", model.status)
    submit("Song1 - A\nSong1 - B")
    precondition(model.results.isEmpty && model.entries.first?.text.contains("至少勾上一个") == true)
    submit("Song1")
    model.note = "Something else"
    precondition(model.webSearch == nil && model.results.isEmpty)
    model.backend = "dsh"
    precondition(!model.canSearchWeb && model.hasNoSite)
    model.backend = "manual/grokbot"
    precondition(model.manualAgent && model.hasNoSite && model.agentTitle.contains("Grok Bot"))
    model.backend = ""
    submit("Song1")
    precondition(model.entries.first?.text.contains("请先安装并登录") == true && model.hasNoSite)
    // Without an agent one of the sites that work without it stays.
    model.options.sites = Set(Site.allCases)
    model.toggle(.youtube)
    model.toggle(.bilibili)
    precondition(model.options.sites.contains(.bilibili) && !model.options.sites.contains(.youtube) && !model.hasNoSite)
    // Nobody is asked about a search that was stopped.
    var config = EngineConfig()
    config.review = { _, _ in
        questions += 1
        return true
    }
    let stopped = Engine(tools: model.tools, backend: "codex", root: folder, config: config, report: { _ in }), asked = questions
    stopped.cancellation.cancel()
    precondition((try? stopped.searchWeb("Song1", sites: [.tiktok])) == nil && questions == asked)
    // Versions of every site can be downloaded and are known by their link afterwards.
    model.options.sites = Set(Site.allCases)
    model.backend = "codex"
    submit("Song1")
    wait("all versions") { model.webSearch?.state == .found(2) }
    precondition(questions == 0)
    print("PASS: automatic web search before and after switching agents, unverified links excluded")
    var preview: URLRequest?
    Task {
        do { preview = try await model.player.resolve(found[0].video).first }
        catch { preconditionFailure(error.localizedDescription) }
    }
    wait("public Douyin embed") { preview != nil }
    precondition(preview?.url?.host == "f.zjcdn.com")
    preview = nil
    usePublicMetadata = true
    Task {
        do { preview = try await model.player.resolve(found[0].video).first }
        catch { preconditionFailure(error.localizedDescription) }
    }
    wait("public metadata when the player has no source") { preview != nil }
    precondition(preview?.url?.lastPathComponent == "audio.m4a" && preview?.value(forHTTPHeaderField: "Referer") == "https://www.douyin.com/")
    let publicLookups = called("--no-plugin-dirs --no-playlist --skip-download")
    for song in [bili] + found {
        model.download(song)
        wait("download " + song.site.name) { !model.working }
        precondition(model.failures.isEmpty && library.contains(song.link) && library.download(of: song.link) != nil, "\(model.failures)")
        precondition(!model.tune(song).isPreview && library.items.first?.recording == song.link)
    }
    precondition(called("--no-plugin-dirs --no-playlist --skip-download") == publicLookups + 1)
    usePublicMetadata = false
    print("PASS: Douyin embedded preview and public metadata fallback for both preview and archive")
    precondition(called("bili_media.py audio BV1gb4y127eg") == 1 && called("www.bilibili.com/video/") == 0)
    let douyin = library.items.first { $0.recording == found[0].link }!, tiktok = library.items.first { $0.recording == found[1].link }!
    precondition(tiktok.title == "Song1 on TikTok #x" && tiktok.artist.isEmpty && douyin.title == "Song1 live #十年", "\(tiktok) \(douyin)")
    precondition(library.picture(douyin)?.lastPathComponent == "cover.jpg" && library.audio(douyin)?.pathExtension == "m4a" && !library.needsDownload(douyin))
    let engine = Engine(tools: model.tools, backend: "", root: folder, report: { _ in })
    // Sounds that were fetched to listen to don't pile up.
    try fm.createDirectory(at: Engine.samples, withIntermediateDirectories: true)
    let old = Engine.samples.appendingPathComponent("old-test.m4a")
    try Data("x".utf8).write(to: old)
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-5 * 3600)], ofItemAtPath: old.path)
    _ = try? engine.streams(found[1].video)
    precondition(!fm.fileExists(atPath: old.path))
    var clues: VideoClues?
    Task { clues = try? await VideoSource.bili(bili.id, page: 1).read(engine: engine, at: 222) }
    wait("Bilibili captions") { clues != nil }
    precondition(clues?.captions == ["03:36 Iris discusses Meadow"] && clues?.rows.isEmpty == true)
    let streams = try engine.streams(bili.video)
    precondition(streams.map(\.url) == ["https://h/low.m4s", "https://h/high.m4s"].map(URL.init(string:)) && streams[0].value(forHTTPHeaderField: "Referer") == bili.link?.absoluteString)

    // Links: of each site, short ones, and the text the apps put around them.
    try library.remove(douyin.id)
    try library.remove(tiktok.id)
    let looked = opened
    for (note, id) in [("https://v.douyin.com/abc/?from=分享", clip), ("https://www.tiktok.com/@t/video/\(one)?lang=en", one), ("7.92 复制打开抖音，看看【某人的作品】十年 https://v.douyin.com/abc/ 05/12", clip), ("https://vm.tiktok.com/xyz/", one)] {
        model.note = note
        precondition(model.action == "下载" && model.submitsDownload && !model.asksAgent && !model.choosesSites, note)
        submit(note)
        precondition(model.entries.first?.failed == false && library.download(of: Site.allCases.compactMap { Video($0, id)?.link }.first { library.download(of: $0) != nil }) != nil, "\(model.entries)")
    }
    precondition(opened == looked, "A file that is here already is used, without asking Douyin")
    model.note = "https://v.douyin.com/abc/\nhttps://www.tiktok.com/@t/video/\(one)\nhttps://vm.tiktok.com/xyz/"
    precondition(model.action == "下载" && !model.asksAgent && !model.choosesSites)
    submit(model.note)
    precondition(model.entries.count == 3 && model.entries.allSatisfy { !$0.failed }, "\(model.entries)")
    // One of several is a part of a longer video. The others aren't dropped without a word.
    let mixed = "https://b23.tv/part\nhttps://v.douyin.com/abc/"
    model.note = mixed
    precondition(model.action == "下载")
    submit(mixed)
    precondition(model.note == mixed && model.results.isEmpty && model.playlist.isEmpty && model.entries.first?.text.contains("单独") == true, "\(model.entries)")
    for note in ["https://v.douyin.com/abc/这首是什么", "https://v.douyin.com/abc/（这首是什么）", "这首是什么 https://v.douyin.com/abc/", "https://v.douyin.com/abc/ 这首是什么", "https://www.tiktok.com/@t/video/\(one) 这首是什么"] {
        model.note = note
        precondition(model.asksAgent && model.action == "请 Codex 找歌", note)
    }
    for note in ["3:42 https://b23.tv/abc", "https://b23.tv/abc（3:42）", "https://b23.tv/abc：3:42"] {
        model.note = note
        precondition(model.action == "按线索找歌" && model.hasVideo, note)
    }
    model.note = "https://b23.tv/abc"
    precondition(model.action == "搜索")
    // Whose link it is doesn't depend on the ticked sites, those are for searches.
    model.options.sites = [.youtube]
    try library.remove(library.items.first { $0.recording == found[1].link }!.id)
    submit("https://www.tiktok.com/@t/video/\(one)")
    precondition(model.entries.first?.failed == false && library.contains(found[1].link))
    for note in ["Song1", "", "https://b23.tv/abc", "https://www.bilibili.com/video/BV1gb4y127eg"] {
        model.note = note
        precondition(model.choosesSites, note)
    }
    model.note = "https://www.youtube.com/playlist?list=PL1234567890"
    precondition(!model.choosesSites)
    // A video on Bilibili about one song is a version of it, also when nothing else is found.
    model.backend = ""
    model.options.sites = [.youtube]
    list = TrackList(source: "视频标题", rows: ["NoTube — Iris"], videoTitle: "《NoTube》- Iris", video: bili)
    submit("https://www.bilibili.com/video/BV1gb4y127eg/")
    precondition(model.results.count == 1 && model.results[0].songs == [bili] && model.status == "1 个版本 · 第一个是链接里的视频", model.status)
    list = TrackList(source: "视频标题", rows: ["Song1 — Iris"], video: bili)
    submit("https://www.bilibili.com/video/BV1gb4y127eg/")
    precondition(model.results[0].songs.map(\.id) == ["BV1gb4y127eg", "vid0001___0", "vid0001___1", "vid0001___2"])
    // Nobody can name its songs, and the tools for downloading aren't there. It can still be noted.
    list = TrackList(source: "视频标题", rows: [], video: bili)
    model.tools.dirs = [bin.path]
    precondition(!model.tools.missing.isEmpty)
    submit("https://www.bilibili.com/video/BV1gb4y127eg/")
    precondition(model.results.count == 1 && model.results[0].songs == [bili] && model.status.hasPrefix("没有读出歌名，可以先记下。下载需要 "), model.status)
    list.video = nil
    list.problem = "读不出来"
    submit("https://www.bilibili.com/video/BV1gb4y127eg/")
    precondition(model.results.isEmpty && model.entries.first?.text == "读不出来")
    let reader = Engine(tools: model.tools, backend: "", root: folder, report: { _ in })
    var read: TrackList?
    Task { read = try? await Bili.fetch("BV1gb4y127eg", engine: reader, view: ["title": "Some video", "duration": 200, "owner": ["name": "U"]]) }
    wait("a video without names") { read != nil }
    precondition(read?.rows == [] && read?.video?.title == "Some video" && read?.video?.link == bili.link && read?.problem?.isEmpty == false)
    Task { read = try? await Bili.fetch("BV1gb4y127eg", engine: reader, view: ["title": "《Song1》- Iris", "duration": 200, "pages": [["page": 2, "cid": 22], ["page": 1, "cid": 11]]]) }
    wait("a multipart playlist") { read?.parts.map(\.title) == ["P1", "P2"] }
    precondition(read?.video == nil, "Several parts are not one recording")
    model.tools.dirs = [bin.path] + real.dirs
    submit("https://vm.tiktok.com/unknown/")
    precondition(model.entries.first?.text == "打不开这个短链接" && !model.working)
    model.note = "https://v.douyin.com/abc/"
    model.keepInput()
    wait("noted link") { !model.working && model.note.hasSuffix(clip) }
    precondition(library.items.contains { $0.sources.first?.link?.absoluteString == "https://www.douyin.com/video/\(clip)" || $0.recording?.absoluteString.hasSuffix(clip) == true })
    model.note = "Four parts"
    let group = Song(id: "BV1iR4y127wd", title: "Four parts", channel: "U", site: .bilibili)
    model.results = [SongResult(query: "collection", songs: [group])]
    model.listen(group)
    wait("expand on preview") { !model.working }
    precondition(model.partTitle == group.title && model.results.count == 4 && model.selected.count == 4, model.status)
    list = TrackList(source: "Parts", rows: [], videoTitle: group.title, parts: model.results.compactMap(\.picked))
    let stream = try engine.streams(list.parts[3].video)
    precondition(stream.first?.url?.path == "/4.m4s")
    model.toggle(1)
    precondition(model.selected == [0, 2, 3])
    model.backFromParts()
    precondition(model.results.first?.songs == [group] && !model.isBatch)
    model.download(group)
    wait("expand on download") { !model.working }
    precondition(model.isBatch && called("audio BV1iR4y127wd") == 0)
    model.backFromParts()
    submit("https://www.bilibili.com/video/BV1iR4y127wd/?p=3")
    precondition(model.selected == [2])
    let oldLimit = settings.maxBatchSize
    defer { settings.maxBatchSize = oldLimit }
    settings.maxBatchSize = 2
    model.selected = Set(model.selectable)
    precondition(model.canSubmit && model.selected.count == 4)
    model.submit()
    wait("download all across two batches") { !model.working && model.pendingDownloads.isEmpty }
    let files = list.parts.compactMap { library.download(of: $0.link) }
    precondition(Set(files).count == 4 && called("audio BV1iR4y127wd") == 4, "\(model.failures) \(model.status) \(files)")
    let partIDs = files.compactMap { library.item(for: $0)?.id }
    precondition(Set(partIDs).count == 4 && library.playlists.contains { $0.songs == partIDs })
    precondition(model.selected.isEmpty && model.selectable.isEmpty)
    print("PASS: multipart preview, back, preferred part, selection, ordered playlist and independent archives")
    print("PASS: versions and links from Bilibili, Douyin and TikTok are downloaded, short links are followed")
}

@MainActor
func checkLinks() {
    func video(_ text: String) -> String? { URL(string: text).flatMap(Video.init).map { $0.site.rawValue + " " + $0.id } }
    let id = "7369787872284511493"
    for text in ["https://www.douyin.com/video/\(id)", "https://www.iesdouyin.com/share/video/\(id)/?a=1", "https://www.douyin.com/jingxuan?modal_id=\(id)"] { precondition(video(text) == "douyin " + id, text) }
    for text in ["https://www.tiktok.com/@a.b/video/\(id)?q=1", "https://m.tiktok.com/v/\(id).html", "https://www.tiktok.com/embed/v2/\(id)"] { precondition(video(text) == "tiktok " + id, text) }
    precondition(video("https://m.bilibili.com/video/BV1gb4y127eg?p=1") == "bilibili BV1gb4y127eg" && video("https://www.bilibili.com/video/BV1gb4y127eg?p=2") == "bilibili BV1gb4y127eg")
    for p in ["0", "-1", "x", "1&p=2"] { precondition(video("https://www.bilibili.com/video/BV1gb4y127eg?p=\(p)") == nil) }
    let first = Video(.bilibili, "BV1gb4y127eg", part: 1)!
    precondition(first.key == "BV1gb4y127eg-p1" && Video(first.link) == first && Discovery.from(first.link.absoluteString)?.link == first.link)
    for text in ["https://nottiktok.com/@a/video/\(id)", "https://www.douyin.com/user/\(id)", "ftp://www.douyin.com/video/\(id)", "https://www.tiktok.com/@a", "https://evil.com/?u=https://www.douyin.com/video/\(id)"] { precondition(video(text) == nil, text) }
    precondition(Engine.links("https://youtu.be/ABC12345678\nhttps://www.tiktok.com/@a/video/\(id)")?.map(\.site) == [.youtube, .tiktok])
    precondition(Engine.links("https://www.bilibili.com/video/BV1gb4y127eg/") == nil && Engine.links("Song https://youtu.be/ABC12345678") == nil)
    precondition(ShortLink.bare("Check out Ann's video! #TikTok https://www.tiktok.com/@a/video/\(id)").hasPrefix("https://"))
    precondition(ShortLink.bare("3:42 这首是什么 https://v.douyin.com/abc/").hasPrefix("3:42"))
    let kept = Favorite.bookmark(Discovery.from("https://www.iesdouyin.com/share/video/\(id)/?a=1")!)
    precondition(kept.title == "抖音 · " + id && kept.isUntitled && kept.sources[0].link?.absoluteString == "https://www.douyin.com/video/" + id)
    // Run the exact isolated-world script against a local mock document. No network or playback.
    let js = JSContext()!
    js.evaluateScript("""
    var calls = [], played = 0, interval;
    var player = {currentSrc:'blob:sample', src:'', muted:false, paused:true,
                  querySelectorAll(){return []}, play(){played++; return Promise.resolve()}};
    var document = {querySelectorAll(selector){return selector.includes('audio') ? [player] : []}};
    var window = {webkit:{messageHandlers:{media:{postMessage(s){calls.push(s)}}}}};
    var performance = {getEntriesByType(){return [
        {initiatorType:'script', name:'https://f.zjcdn.com/unrelated.mp4'},
        {initiatorType:'audio', name:'https://f.zjcdn.com/track.m4a'}]}};
    function addEventListener(){}
    function setInterval(fn){interval=fn}
    """)
    js.evaluateScript(DouyinPage.observe)
    precondition(js.exception == nil)
    precondition(js.evaluateScript("interval();interval();played===1 && player.muted && calls[0].join() === 'https://f.zjcdn.com/track.m4a'").toBool())
    precondition(js.evaluateScript("player.currentSrc='https://f.zjcdn.com/direct.mp4';interval();calls[2][0]===player.currentSrc").toBool())
    precondition(js.evaluateScript("player.mediaKeys={};interval();calls.length===3").toBool())
    let audio = "https://v3.douyinvod.com/audio/?mime_type=audio%2Fmp4"
    let movie = "https://v.douyincdn.com/movie.mp4?token=fixture"
    let fake = "https://v.zjcdn.com.evil.com/movie.mp4"
    for url in [audio, movie, "https://v.zjcdn.com/a/video/tos/demo"] { precondition(DouyinPage.isFile(URL(string: url)!)) }
    for url in [fake, "https://user@v.zjcdn.com/a.mp4", "https://v.zjcdn.com/a?x=mime_type=video", "https://v.zjcdn.com/a.mp4?mime_type=image"] {
        precondition(!DouyinPage.isFile(URL(string: url)!))
    }
    let formats: [Object] = [["url": audio], ["url": movie, "acodec": "none"], ["url": fake], ["url": movie, "has_drm": true]]
    precondition(Engine.douyinSource(["id": "123", "formats": formats], id: "123")?.absoluteString == audio)
    precondition(Engine.douyinSource(["id": "456", "formats": formats], id: "123") == nil)
    precondition(DouyinPage.allows(URL(string: "https://open.douyin.com/x")) && !DouyinPage.allows(URL(string: "bitbrowser://cc/")) && !DouyinPage.allows(nil))
    precondition(DouyinPage.isFile(URL(string: "https://v5.zjcdn.com/a/?mime_type=video_mp4")!) && !DouyinPage.isFile(URL(string: "https://zjcdn.com.evil.com/?mime_type=video_mp4")!)
                 && !DouyinPage.isFile(URL(string: "https://lf-douyin-pc-web.douyinstatic.com/obj/uuu_265.mp4")!))
    precondition(Video(.douyin, id + "\n") == nil && Video(.tiktok, id + "/..") == nil && video("https://www.douyin.com/jingxuan?modal_id=\(id)%0A") == nil)
    for text in ["（很好听）", "很好听", "(很好听)", ",", "复制此链接，打开Dou音搜索", "：3:42"] {
        precondition(ShortLink.links(in: "https://v.douyin.com/abc/" + text).map(\.url.absoluteString) == ["https://v.douyin.com/abc/"], text)
        precondition(ShortLink.only("https://v.douyin.com/abc/" + text)?.count == ([",", "复制此链接，打开Dou音搜索"].contains(text) ? 1 : nil), text)
    }
    precondition(ShortLink.only("(https://v.douyin.com/abc/)") != nil && ShortLink.first(in: "https://v.douyin.com/abc/?from=分享")?.query() == "from=%E5%88%86%E4%BA%AB")
    precondition(ShortLink.links(in: "https://example.com/歌/1。好听").map(\.url) == [URL(string: "https://example.com/歌/1")!], "Other sites may have such addresses")
    let moment = Discovery.from("https://www.bilibili.com/video/BV1gb4y127eg/（3:42）"), praised = Discovery.from("https://youtu.be/ABC12345678很好听")
    precondition(moment?.seconds == 222 && moment?.link?.absoluteString == "https://www.bilibili.com/video/BV1gb4y127eg/")
    precondition(praised?.caption == "很好听" && praised?.link?.absoluteString == youtube + "ABC12345678")
    // Only the site itself says where a short link leads.
    func place(_ text: String, _ site: Site) -> String? { ShortLink.place(URL(string: text)!, on: site)?.absoluteString }
    precondition(place("https://www.bilibili.com/video/BV1gb4y127eg?p=3&spm=1", .bilibili) == "https://www.bilibili.com/video/BV1gb4y127eg/?p=3")
    precondition(place("https://www.iesdouyin.com/share/video/\(id)/", .douyin) == "https://www.douyin.com/video/" + id && place("https://www.douyin.com/video/" + id, .tiktok) == nil)
    for text in ["https://passport.bilibili.com/login?gourl=https://www.bilibili.com/video/BV1gb4y127eg/", "https://evil.example/?r=bilibili.com/video/BV1gb4y127eg", "https://evil.example/video/BV1gb4y127eg", "https://www.bilibili.com/video/other?gourl=https://www.bilibili.com/video/BV1gb4y127eg/"] { precondition(place(text, .bilibili) == nil, text) }
    precondition(ShortLink.stays(URL(string: "https://www.iesdouyin.com/a")!, on: .douyin) && !ShortLink.stays(URL(string: "https://evil.example/")!, on: .douyin)
                 && !ShortLink.stays(URL(string: "http://www.douyin.com/")!, on: .douyin) && !ShortLink.stays(URL(string: "https://nottiktok.com/")!, on: .tiktok))
    precondition(DouyinPage.isHome(URL(string: "https://open.douyin.com/player")) && !DouyinPage.isHome(URL(string: "https://evil.example/")) && !DouyinPage.isHome(URL(string: "snssdk1128://x")))
    precondition(!DouyinPage.isFailure(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)) && DouyinPage.isFailure(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)))
    precondition(Engine.seconds("59:21") == 3561 && Engine.seconds("1:00:01") == 3601 && Engine.seconds("") == nil && Engine.seconds("a:1") == nil)
    print("PASS: links of four sites are told apart, other addresses are refused")
}
