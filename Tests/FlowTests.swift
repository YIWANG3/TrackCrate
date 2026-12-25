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
    case "$last" in
    ytsearch10:*Slow*) sleep 20;;
    ytsearch10:*Broken*) echo '{"entries":[]}';;
    ytsearch10:*) echo "$last" >> '\(searches.path)'
       k=$(printf '%s' "$last" | sed 's/.*Song\\([0-9]*\\).*/\\1/'); printf '{"entries":['
       for i in 0 1 2 3 4 5 6 7 8 9; do [ $i = 0 ] || printf ,; printf '{"id":"vid%04d___%d","title":"Song%s take %d","channel":"C","duration":205}' "$k" $i "$k" $i; done; printf ']}';;
    *9) echo 'blocked' >&2; exit 1;;
    *WAIT*) sleep 20;;
    *DOTS*) cp '\(sound.path)' "$(dirname "$out")/source.opus"; printf '{"id":"%s","title":"...Ready/For It? ","channel":"C"}' "${last##*v=}";;
    *) cp '\(sound.path)' "$(dirname "$out")/source.opus"; printf '{"id":"%s","title":"Video %s","channel":"C"}' "${last##*v=}" "${last##*v=}";;
    esac
    """)
    try script("codex", """
    if [ "$1" = login ]; then echo 'Logged in using ChatGPT' >&2; exit 0; fi
    cat > /dev/null; echo asked >> '\(requests.path)'; cat '\(answer.path)'
    """)
    func lines(_ file: URL) -> Int { ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").count }

    let library = TrackCollection(at: temp.appendingPathComponent("flow.tccatalog"), folder: folder)
    let model = Downloader(settings: settings, collection: library, review: { { _, _ in true } })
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
    precondition(!model.working && !model.collectionError.isEmpty, "A moment in an unnamed video says nothing about the song")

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
}
