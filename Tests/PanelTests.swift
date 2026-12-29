import SwiftUI
import AppKit

@main
struct PanelTests {
    @MainActor static func main() throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--mcp-fixture" {
            MCPStdio(endpoint: CommandLine.arguments[2]).run()
            return
        }
        _ = NSApplication.shared
        let settings = AppSettings()
        try checkMCP(settings: settings)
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
        let model = Downloader(settings: settings, collection: collection, player: Player(silent: true))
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

        // The prompt goes with the first key of an input method, before there is any text, and comes back when that is deleted.
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        /// What is drawn in a field, right of the first letters.
        func drawn(_ field: NSView) -> Bool {
            let root = panel.contentView!, all = field.convert(field.bounds, to: root)
            let area = NSRect(x: all.minX + 40, y: all.minY, width: 80, height: all.height)
            let image = root.bitmapImageRepForCachingDisplay(in: area)!
            root.cacheDisplay(in: area, to: image)
            let shades = (0..<image.pixelsHigh).flatMap { y in (0..<image.pixelsWide).map { image.colorAt(x: $0, y: y)!.usingColorSpace(.sRGB)!.greenComponent } }
            return shades.max()! - shades.min()! > 0.1
        }
        func compose(in field: NSView, _ name: String, text: () -> String) {
            panel.makeFirstResponder(field)
            _ = settle(name)
            let editor = panel.firstResponder as! NSTextView, end = NSRange(location: NSNotFound, length: 0)
            precondition(drawn(field), "\(name) has a prompt")
            for (typed, prompt) in [("z", false), ("zai", false), ("", true), ("z", false)] {
                editor.setMarkedText(typed, selectedRange: NSRange(location: typed.count, length: 0), replacementRange: end)
                _ = settle("\(name) composing \(typed)")
                precondition(editor.string == typed && editor.hasMarkedText() == !typed.isEmpty && text().isEmpty, "Composing goes on")
                precondition(drawn(field) == prompt, "\(name) \(typed)")
            }
            editor.insertText("在", replacementRange: end)
            _ = settle("\(name) committed")
            precondition(text() == "在" && !drawn(field))
            editor.selectAll(nil)
            editor.insertText("", replacementRange: editor.selectedRange())
            _ = settle("\(name) deleted")
            precondition(text().isEmpty && drawn(field))
        }
        compose(in: views(panel.contentView!).first { $0 is NSTextView }!, "input") { model.note }
        manager.optionsExpanded = true
        _ = settle("conditions for composing")
        compose(in: views(panel.contentView!).first { $0 is NSTextField }!, "clues") { model.options.evidence }
        manager.optionsExpanded = false
        precondition(settle("composed") == empty)
        print("PASS: prompts make room for an input method")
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
        // The panel folds into the notch while the library is open. Closing the library doesn't unfold it.
        manager.openCollection()
        settings.windowMode = .notch
        _ = settle("folded beside the library")
        window.close()
        _ = settle("library closed")
        precondition(!manager.notchExpanded && !window.isVisible)
        settings.windowMode = .floating
        _ = settle("unfolded")
        precondition(panel.isVisible)

        // Text stays readable at both ends of the setting, whatever is behind the panel.
        func luminance(_ parts: [Double]) -> Double {
            zip([0.2126, 0.7152, 0.0722], parts).map { $0 * ($1 <= 0.04045 ? $1 / 12.92 : pow(($1 + 0.055) / 1.055, 2.4)) }.reduce(0, +)
        }
        func contrast(_ a: [Double], _ b: [Double]) -> Double {
            let (one, two) = (luminance(a), luminance(b))
            return (max(one, two) + 0.05) / (min(one, two) + 0.05)
        }
        func parts(_ color: Color, dark: Bool) -> [Double] {
            var found = [Double]()
            NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                let color = NSColor(color).usingColorSpace(.sRGB)!
                found = [color.redComponent, color.greenComponent, color.blueComponent]
            }
            return found
        }
        for dark in [true, false] {
            var last = 2.0
            for depth in [-1, -0.5, 0, 0.5, 1] {
                let surface = Surface(depth: depth, dark: dark), own = [surface.red, surface.green, surface.blue]
                precondition(luminance(own) < last, "Every step is darker")
                last = luminance(own)
                // A white page behind the dark panel and a black one behind the light panel are the hardest.
                let seen = own.map { $0 * Surface.opacity + (dark ? 1 - Surface.opacity : 0) }
                for (name, color) in [("ink", Color.ink), ("secondary", .inkSecondary), ("warning", .warning)] {
                    precondition(contrast(parts(color, dark: dark), seen) >= 4.5, "\(name) \(dark) \(depth) \(contrast(parts(color, dark: dark), seen))")
                }
                if depth >= 0 && dark || depth <= 0 && !dark {
                    for color in [Color.playing, .agent] { precondition(contrast(parts(color, dark: dark), seen) >= 4.5, "mark \(dark) \(depth) \(contrast(parts(color, dark: dark), seen))") }
                }
            }
            precondition(contrast(parts(.onInk, dark: dark), parts(.ink, dark: dark)) >= 4.5)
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

        if model.tools.missing.isEmpty { try checkFlow(settings: settings) }
        checkLinks()
        if model.tools.find("ffmpeg") != nil { try checkSites(settings: settings) }
        if model.tools.find("ffmpeg") != nil { try testPlayer(folder: folder, tools: model.tools) }
    }

    /// Silent files and a muted player, also when the machine has speakers.
    @MainActor static func testPlayer(folder: URL, tools: Tools) throws {
        let engine = Engine(tools: tools, backend: "", root: folder, report: { _ in })
        func silence(_ name: String, _ seconds: Double) throws -> URL {
            let file = folder.appendingPathComponent(name)
            let codec = file.pathExtension == "opus" ? "libopus" : "aac"
            _ = try engine.run("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "anullsrc=d=\(seconds)", "-c:a", codec, file.path])
            return file
        }
        let a = Tune(source: .file(try silence("a.opus", 30)), title: "A"), b = Tune(source: .file(try silence("b.m4a", 1.2)), title: "B")
        let c = Tune(source: .file(try silence("c.opus", 1.2)), title: "C"), stream = try silence("stream.m4a", 30)
        let player = Player(silent: true)
        defer { player.stop() }
        var converted = [URL](), asked = [String]()
        player.convert = { file in
            let other = try? await Task.detached { try engine.playable(file) }.value
            if let other { converted.append(other) }
            return other
        }
        func video(_ id: String) -> Tune.Source { .video(Video(known: id, on: .youtube)) }
        player.resolve = { video in
            asked.append(video.id)
            if video.id == "SLOW" { try await Task.sleep(for: .seconds(5)) }
            if video.id == "GONE" { throw Failure("offline") }
            // The first address is refused, like YouTube does with some.
            return [URLRequest(url: folder.appendingPathComponent("refused.m4a")), URLRequest(url: stream)]
        }
        func wait(_ label: String, _ limit: Double = 8, until done: () -> Bool) {
            let deadline = Date().addingTimeInterval(limit)
            while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            precondition(done(), label)
        }

        // Opus gets a container with an exact length, so progress and seeking are right.
        player.toggle(a)
        precondition(player.state(of: a.source) == .loading && player.state(of: b.source) == .idle && player.state(of: nil) == .idle)
        wait("playing") { player.state(of: a.source) == .playing && player.clock.time > 0 }
        wait("length") { abs(player.clock.length - 30) < 0.2 }
        precondition(converted.count == 1 && converted[0].pathExtension == "mp4")
        player.toggle(a)
        precondition(player.state(of: a.source) == .paused)
        player.seek(to: 20)
        wait("seeked") { abs(player.clock.time - 20) < 0.1 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        precondition(abs(player.clock.time - 20) < 0.1 && !player.playing, "A pause stays a pause")
        player.toggle()
        wait("resumed") { player.clock.time > 20.2 }
        player.seek(to: 500)
        precondition(player.clock.time < 30 && player.clock.time > 29)

        // One after the other. The last one ends it, and nothing is left behind.
        player.stop()
        precondition(player.tune == nil && !fm.fileExists(atPath: converted[0].path))
        player.toggle(b, in: [a, b, c])
        precondition(player.hasPrevious && player.hasNext)
        wait("the next one follows") { player.tune == c }
        precondition(!player.hasNext && player.hasPrevious)
        wait("the end") { player.tune == nil }
        precondition(!player.playing && player.error == nil && converted.count == 2 && !fm.fileExists(atPath: converted[1].path))
        player.play(a, in: [a, b, c])
        player.previous()
        precondition(player.tune == a, "There is nothing before the first")
        player.next()
        precondition(player.tune == b)
        player.previous()
        precondition(player.tune == a)

        // A version on YouTube: its address is asked for once, and the length comes from the search.
        let clip = Tune(source: video("VIDEO"), title: "V", seconds: 12)
        player.toggle(clip)
        precondition(player.clock.length == 12 && player.tune?.isPreview == true)
        wait("streaming") { player.state(of: clip.source) == .playing && player.clock.time > 0 }
        precondition(player.clock.length == 12)
        player.seek(to: 11.5)
        wait("the end of the version") { player.tune == nil }
        player.toggle(clip)
        wait("streaming again") { player.state(of: clip.source) == .playing }
        precondition(asked == ["VIDEO"])
        player.stopPreview()
        precondition(player.tune == nil)
        // Moved before it is open, and its first address is refused. It starts from there at the next one.
        let moved = Tune(source: video("MOVED"), title: "M", seconds: 12)
        player.toggle(moved)
        player.seek(to: 5)
        precondition(player.clock.time == 5)
        wait("streaming from the middle") { player.state(of: moved.source) == .playing && player.clock.time > 5.3 }
        precondition(player.clock.time < 8 && player.error == nil)
        player.stop()

        // Two songs with the same file. Songs that are removed aren't played any more.
        let songs = (0..<3).map { Tune(source: $0 < 2 ? a.source : c.source, title: "\($0)", song: UUID()) }
        player.play(songs[0], in: songs)
        player.next()
        precondition(player.tune == songs[1])
        player.next()
        precondition(player.tune == songs[2] && !player.hasNext)
        player.play(songs[0], in: songs)
        player.update { $0 == songs[1] ? nil : $0 }
        precondition(player.tune == songs[0] && player.hasNext)
        player.next()
        precondition(player.tune == songs[2])
        player.update { $0 == songs[2] ? nil : $0 }
        precondition(player.tune == nil)
        // A song became part of another one. It goes on as that one.
        let merged = UUID()
        player.play(songs[0], in: songs)
        player.update { tune in
            var tune = tune
            if tune == songs[0] { tune.song = merged }
            return tune
        }
        precondition(player.tune?.song == merged && player.playing && player.hasNext)
        player.stop()

        // Choosing another one while the first is still being looked up.
        player.toggle(Tune(source: video("SLOW"), title: "S"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        player.toggle()
        precondition(player.state(of: video("SLOW")) == .paused)
        player.toggle(a)
        player.stopPreview()
        wait("the other one") { player.state(of: a.source) == .playing }
        player.toggle(Tune(source: video("GONE"), title: "Lost"))
        wait("a reason") { player.error != nil }
        precondition(player.tune == nil && player.error == "Lost · offline")
        player.toggle(Tune(source: .file(folder.appendingPathComponent("missing.mp3")), title: "Gone"))
        wait("missing file") { player.error?.hasPrefix("Gone") == true }
        let broken = folder.appendingPathComponent("broken.mp3")
        try Data("not music".utf8).write(to: broken)
        player.toggle(Tune(source: .file(broken), title: "Broken"))
        wait("unreadable file") { player.error?.hasPrefix("Broken") == true }
        player.toggle(b)
        precondition(player.error == nil)
        print("PASS: one silent player for Opus, AAC and streams: progress, seeking, queue, switching, end and errors")
    }
}
