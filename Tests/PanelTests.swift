import AppKit

@main
struct PanelTests {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let settings = AppSettings()
        let originalMode = settings.windowMode
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            settings.windowMode = originalMode
            try? fm.removeItem(at: folder)
        }
        settings.windowMode = .floating
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        let place = temp.appendingPathComponent("test.tccatalog")
        let collection = TrackCollection(at: place, folder: folder)
        let model = Downloader(settings: settings, collection: collection)
        let manager = WindowManager(settings: settings, downloader: model)
        manager.setupMainWindow()
        let panel = NSApp.windows.compactMap { $0 as? LiquidPanel }.first!
        func settle(_ label: String, duration: TimeInterval = 0.25) -> CGFloat {
            RunLoop.main.run(until: Date().addingTimeInterval(duration))
            print(label, panel.frame)
            return panel.frame.height
        }
        let empty = settle("empty")
        model.note = "Local"
        let top = panel.frame.maxY
        manager.localTracksExpanded = true
        let noSongs = settle("empty folder", duration: 0.4)
        precondition(noSongs > empty && noSongs < empty + 60)
        manager.localTracksExpanded = false
        precondition(settle("close empty folder", duration: 0.4) == empty)
        for number in 1...12 {
            try Data().write(to: folder.appendingPathComponent("Local \(number).m4a"))
        }
        manager.localTracksExpanded = true
        var frames: [CGFloat] = []
        for _ in 0..<20 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            frames.append(panel.frame.height)
        }
        let full = panel.frame.height
        precondition(full == empty + 230 && panel.frame.maxY == top)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(frames.contains { $0 > empty && $0 < full }, "Expected animated intermediate heights")
        }
        print("opening local tracks", frames)
        precondition(model.note == "Local" && !model.working)
        try collection.create(at: temp.appendingPathComponent("second"))
        precondition(settle("another catalog", duration: 0.4) == noSongs && model.note == "Local")
        try collection.open(place)
        precondition(settle("return to the first", duration: 0.4) == full)
        model.note = "Local 12"
        precondition(settle("one match", duration: 0.4) == empty + 86)
        model.note = "Not in this catalog"
        precondition(settle("no match", duration: 0.4) == noSongs)
        model.note = "Local"
        precondition(settle("back to full list", duration: 0.4) == full)
        manager.localTracksExpanded = false
        precondition(settle("close local tracks", duration: 0.4) == empty)
        precondition(panel.frame.maxY == top && model.note == "Local")
        manager.localTracksExpanded = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.07))
        manager.localTracksExpanded = false
        precondition(settle("reverse while opening", duration: 0.4) == empty)
        precondition(panel.minSize.height == empty && panel.maxSize.height == empty)
        manager.localTracksExpanded = true
        _ = settle("open before hiding", duration: 0.4)
        manager.hideMainWindow()
        manager.showMainWindow()
        precondition(settle("reopened compact", duration: 0.4) == empty && !manager.localTracksExpanded)
        precondition(model.note == "Local")
        model.status = "3 个版本"
        let versions = (1...8).map { Song(id: "fixture-\($0)", title: "Local", channel: "Offline", duration: 200) }
        model.results = [SongResult(query: "Local", songs: Array(versions.prefix(3)))]
        let choices = settle("choices")
        model.results = [SongResult(query: "Local", songs: versions)]
        precondition(settle("many choices") == choices + 93)
        model.results = (0..<20).map { SongResult(query: "Song \($0)", songs: Array(versions.prefix(3)), pick: versions[0].id) }
        model.selected = Set(0..<20)
        let batch = settle("batch")
        precondition(batch > choices && batch < 520 && model.action == "下载 20 首")
        model.clear()
        precondition(settle("cleared results") == empty)
        model.note = "00:00 One\n03:00 Two\n05:00 Three"
        model.playlist = Array(repeating: "00:00 One", count: 20)
        model.status = "20 首"
        let playlist = settle("playlist")
        model.note = ""
        let reset = settle("reset")
        // An external resize can restore a results-sized window without changing the editor.
        let oversized = NSRect(x: panel.frame.minX, y: panel.frame.maxY - choices, width: 480, height: choices)
        panel.setFrame(oversized, display: true)
        let resized = settle("resized while empty")
        precondition(resized == empty && panel.frame.width == oversized.width)
        precondition(panel.minSize.height == empty && panel.maxSize.height == empty)
        precondition(panel.minSize.width == 480 && panel.maxSize.width == 960)
        manager.hideMainWindow()
        panel.setFrame(oversized, display: false)
        manager.showMainWindow()
        let reopened = settle("reopened")
        precondition(reopened == empty && panel.frame.width == oversized.width)
        model.note = "one\ntwo"
        let multiline = settle("multiline")
        model.note = ""
        let cleared = settle("cleared")
        precondition(multiline > empty && cleared == empty)
        settings.windowMode = .notch
        let collapsed = settle("collapsed")
        manager.expandNotch()
        let expanded = settle("expanded")
        manager.localTracksExpanded = true
        precondition(settle("notch local tracks", duration: 0.4) == expanded + full - empty)
        manager.collapseNotch()
        let again = settle("again")
        precondition(!manager.localTracksExpanded)
        settings.windowMode = .floating
        let restored = settle("restored")
        precondition(choices > empty + 170 && choices < empty + 240)
        precondition(playlist > choices && playlist < 470)
        precondition(reset == empty && restored == empty)
        precondition(collapsed == again && expanded > collapsed && expanded < 220)
        print("PASS: local tracks, draft, candidate, playlist, resize, reopen, multiline, reset and notch layouts")

        model.note = "https://www.bilibili.com/video/BV12g4y137UA/?p=2"
        model.playlist = (0..<10).map { String(format: "%02d:12 Title %d", $0, $0) }
        model.selected = [0, 2, 4]
        model.keepInput()
        model.keepInput()
        precondition(model.collectionError.isEmpty && collection.items.count == 15)
        precondition(collection.items[1].primaryURL?.absoluteString.hasSuffix("?p=2&t=132") == true)
        manager.openCollection()
        _ = settle("catalog window")
        let window = NSApp.windows.first { $0.title == "TrackCrate · test" }!
        precondition(window.isVisible && !panel.isVisible)
        // It looks like the floating panel, without staying in front of other apps.
        precondition(window is LiquidPanel && window.level == .normal && !window.isOpaque)
        manager.reopen()
        precondition(!panel.isVisible)
        let closing = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
                                       context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)!
        precondition(window.performKeyEquivalent(with: closing))
        _ = settle("returned to inbox")
        precondition(!window.isVisible && panel.isVisible)

        // Text stays readable at both ends of the shade setting, on the glass as it was measured over a dark desktop.
        func luminance(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        for (dark, glass) in [(true, 23.0 / 255), (false, 133.0 / 255)] {
            var last = 2.0
            for depth in [-1, -0.5, 0, 0.5, 1] {
                let shade = Shade(depth: depth, dark: dark)
                let level = glass * (1 - shade.opacity) + (shade.color == .white ? shade.opacity : 0)
                let contrast = dark ? 1.05 / (luminance(level) + 0.05) : (luminance(level) + 0.05) / 0.05
                precondition(level < last && contrast >= 4.5, "\(dark) \(depth) \(contrast)")
                precondition(depth != 0 || shade.opacity == 0)
                last = level
            }
        }
        let depth = settings.depth
        settings.depth = 0.5
        precondition(AppSettings().depth == 0.5)
        settings.depth = depth
        print("PASS: library window like the panel, closed with a shortcut, and a readable shade that is kept")
        model.note = "Fixture"
        model.results = [SongResult(query: "Fixture", songs: [Song(id: "ABC12345678", title: "Fixture", channel: "Fixture Artist - Topic")])]
        model.keep(model.results[0].songs[0])
        precondition(collection.items.count == 16 && collection.items[0].artist == "Fixture Artist" && collection.audio(collection.items[0]) == nil)
        let reloaded = TrackCollection(at: place, folder: folder)
        precondition(reloaded.items.count == 16 && reloaded.items.first?.recording?.host == "www.youtube.com")
        // Songs of this catalog can't be asked about in another one.
        model.similar(to: collection.items[0])
        precondition(model.options.references.count == 1 && model.note.isEmpty && model.action.hasPrefix("请 "))
        let foreign = collection.items[0]
        model.note = "Two songs"
        model.results = ["ABC12345679", "ABC12345670"].map { SongResult(query: $0, songs: [Song(id: $0, title: $0, channel: "C")], pick: $0) }
        model.selected = [0, 1]
        model.note = "Two songs"
        try collection.create(at: folder.appendingPathComponent("second.tccatalog"))
        precondition(model.options.references.isEmpty && collection.items.isEmpty)
        precondition(model.isReady && model.action == "下载 2 首", "A list that has nothing to do with the old catalog stays")
        model.results[0].item = foreign.id
        try collection.create(at: folder.appendingPathComponent("third.tccatalog"))
        precondition(model.results.isEmpty && model.target == nil, "Versions for a song of the old catalog go")
        model.note = ""
        let folded = settle("conditions folded")
        manager.optionsExpanded = true
        let unfolded = settle("conditions unfolded")
        precondition(unfolded > folded + 90 && unfolded < 420)
        // Three long names fit into the narrowest panel.
        panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.minY, width: 480, height: panel.frame.height), display: true)
        model.options.references = (1...3).compactMap { SavedReference(Favorite(title: "A very long name of a song, part \($0)", artist: "An orchestra with a long name")) }
        _ = settle("three references")
        precondition(panel.minSize.width == 480 && panel.frame.width == 480)
        model.options.references = []
        manager.optionsExpanded = false
        precondition(settle("conditions folded again") == folded)

        // The notch panel stays while there is something in it, and goes when there isn't.
        settings.windowMode = .notch
        _ = settle("notch")
        func leave() -> Bool {
            manager.expandNotch()
            manager.handleNotchHover(false)
            _ = settle("pointer gone", duration: 0.5)
            return manager.notchExpanded
        }
        precondition(!leave())
        manager.expandNotch()
        manager.optionsExpanded = true
        precondition(leave(), "Conditions are being filled in")
        manager.collapseNotch()
        precondition(!manager.optionsExpanded && !leave())
        model.options.evidence = "Music by Iris"
        precondition(leave())
        model.options.evidence = ""
        model.entries = [Entry(text: "offline", file: nil, failed: true)]
        precondition(leave(), "An error has to be seen")
        model.entries = []
        precondition(!leave())
        let level = panel.level
        var during = NSWindow.Level.normal
        precondition(inFront { during = panel.level; return .OK } == .OK)
        precondition(level > .modalPanel && during < .modalPanel && panel.level == level, "A dialog isn't covered by the notch panel")
        settings.windowMode = .floating
        _ = settle("floating again")

        let screen = NSRect(x: 0, y: 60, width: 1440, height: 800), second = NSRect(x: 1440, y: 0, width: 1920, height: 1050)
        let fine = NSRect(x: 100, y: 200, width: 830, height: 560)
        precondition(LiquidPanel.reachable(fine, in: [screen, second]) == fine)
        precondition(LiquidPanel.reachable(fine.offsetBy(dx: 0, dy: 300), in: [screen]).maxY == screen.maxY, "Not behind the menu bar")
        let lost = LiquidPanel.reachable(fine.offsetBy(dx: 2000, dy: -900), in: [screen])
        precondition(lost.minX == screen.maxX - 120 && lost.maxY == screen.minY + 54, "Back from a screen that is gone")
        print("PASS: three selected cues, no duplicate, collection window, close and a version noted without downloading")

        if model.tools.missing.isEmpty || model.tools.missing == ["yt-dlp"] { try checkFlow(settings: settings) }
        if model.tools.find("ffplay") != nil && model.tools.find("ffmpeg") != nil {
            try testLocalPlayer(folder: folder, tools: model.tools)
        }
    }

    @MainActor static func testLocalPlayer(folder: URL, tools: Tools) throws {
        // Only use silent test files, including when the machine has speakers.
        setenv("SDL_AUDIODRIVER", "dummy", 1)
        let engine = Engine(tools: tools, backend: "", root: folder, report: { _ in })
        let a = folder.appendingPathComponent("test.opus")
        let b = folder.appendingPathComponent("other.opus")
        _ = try engine.run("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "anullsrc=d=1.5", "-c:a", "libopus", a.path])
        try fm.copyItem(at: a, to: b)
        let player = LocalPlayer()
        defer { player.stop() }
        func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        player.toggle(a)
        wait(0.35)
        precondition(player.file == a && player.playing)
        player.toggle(a)
        wait(0.25)
        precondition(player.file == a && !player.playing)
        player.toggle(a)
        precondition(player.file == a && player.playing)
        player.toggle(b)
        wait(0.3)
        precondition(player.file == b && player.playing)
        player.stop()
        precondition(player.file == nil && !player.playing)
        player.toggle(a)
        wait(2.5)
        precondition(player.file == nil && !player.playing && player.error == nil)
        player.toggle(folder.appendingPathComponent("missing.mp3"))
        precondition(!player.playing && player.error != nil)
        print("PASS: silent Opus playback, pause, resume, switching, stop, completion and missing files")
    }
}
