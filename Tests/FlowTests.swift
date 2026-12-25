import AppKit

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
    let prompt = temp.appendingPathComponent("prompt")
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
    *playlist?list=*) echo '{"title":"Road Trip","entries":[{"id":"vid0061___0","title":"One","channel":"C","duration":200},{"id":"vid0061___0","title":"Again"},{"id":"vid0062___0","title":"[Private video]"},{"id":"vid0063___0","title":"Two","duration":210},{"id":"vid0064___9","title":"Three"},{"id":"bad"}]}';;
    ytsearch*:*Slow*) sleep 20;;
    ytsearch*:*Broken*) echo '{"entries":[]}';;
    ytsearch*:*) echo "$last" >> '\(searches.path)'
       k=$(printf '%s' "$last" | sed 's/.*Song\\([0-9]*\\).*/\\1/'); printf '{"entries":['
       for i in 0 1 2 3 4 5 6 7 8 9; do [ $i = 0 ] || printf ,; printf '{"id":"vid%04d___%d","title":"Song%s take %d","channel":"C","duration":%d}' "$k" $i "$k" $i $((205 + (i == 1) * 1500)); done; printf ']}';;
    *9) echo 'blocked' >&2; exit 1;;
    *WAIT*) sleep 20;;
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
    finish("last download")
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
    precondition(lines(searches) == count + 2 && model.results.map(\.query) == ["Song1", "Song2"] && model.status.contains("未经 Agent 核对"))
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
    model.options = SearchOptions()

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
    precondition(library.audio(named) != nil && !named.isUntitled && named.sources.count == 1 && model.options == SearchOptions())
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
    model.options = SearchOptions()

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
    model.readClues { "字幕" }
    while model.reading { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    precondition(model.options.evidence == "字幕")
    model.forget()

    // Without an agent the button doesn't promise one.
    model.note = "晴天"
    model.options.agent = true
    precondition(model.asksAgent)
    model.backend = ""
    precondition(!model.asksAgent && model.action == "搜索")
    model.backend = "codex"
    model.options = SearchOptions()
    model.note = ""
    print("PASS: a wanted version survives a changed search, one guess per song, late text and hidden conditions stay out")

    let addresses = try Engine(tools: model.tools, backend: "", root: temp, report: { _ in }).streams("vid0001___0")
    precondition(addresses.map(\.lastPathComponent) == ["audio", "both", "file"], "Streamed sound first, never a picture without sound")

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
    precondition(model.tune(library.items.first { $0.title == "N3" }!) == nil && model.tune(library.items.first { $0.title == "N1" }!)?.video == "vid0081___0")
    precondition(model.tune(Song(id: "vid0081___0", title: "N1", channel: "")).isPreview == false && model.tune(Song(id: "vid0081___1", title: "N1", channel: "")).isPreview)
    print("PASS: YouTube playlists, saving a list into a new or existing playlist, several noted songs at once")
}
