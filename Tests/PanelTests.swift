import SwiftUI
import AppKit

/// SwiftUI takes part in sizing the windows only in an app it has started, so this one runs in a process of its own.
private struct StartedApp: App {
    private let manager: WindowManager

    init() {
        let place = URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent("started", isDirectory: true)
        let settings = AppSettings()
        let library = TrackCollection(at: place.appendingPathComponent("started.tccatalog"), folder: place.appendingPathComponent("Audio"))
        let manager = WindowManager(settings: settings, downloader: Downloader(settings: settings, collection: library, player: Player(silent: true)))
        self.manager = manager
        Task { @MainActor in
            let key = "NSWindow Frame TrackCrateCollection", saved = UserDefaults.standard.object(forKey: key)
            @MainActor func size(_ title: String) async -> NSSize {
                try? await Task.sleep(for: .seconds(0.7))
                return NSApp.windows.first { $0.isVisible && $0.title.hasPrefix(title) }!.frame.size
            }
            manager.setupMainWindow()
            UserDefaults.standard.set("280 -13377 1087 14273 0 0 2560 1410 ", forKey: key)
            manager.openCollection()
            let first = await size("TrackCrate · ")
            // On another screen than the one it was saved on, AppKit fits the window to the screen by itself.
            let screen = NSScreen.main!, saver = NSRect(x: 0, y: 0, width: 2560, height: 1410)
            precondition(screen.visibleFrame == saver ? first == NSSize(width: 960, height: 640)
                         : first.width <= screen.frame.width && first.height <= screen.frame.height, "Library \(first) on \(screen.frame.size)")
            let window = NSApp.windows.first { $0.title.hasPrefix("TrackCrate · ") }!
            window.setContentSize(NSSize(width: 800, height: 500))
            let resized = await size("TrackCrate · ")
            window.close()
            manager.openCollection()
            let again = await size("TrackCrate · ")
            precondition(resized == NSSize(width: 800, height: 500) && again == resized, "Library \(resized) \(again)")
            manager.openSettings()
            let options = await size("TrackCrate 设置")
            precondition(options == NSSize(width: 720, height: 556), "Settings \(options)")
            window.setFrameAutosaveName("")
            UserDefaults.standard.set(saved, forKey: key)
            exit(0)
        }
    }

    var body: some Scene { MenuBarExtra("TrackCrate", systemImage: "waveform") { EmptyView() } }
}

@main
struct PanelTests {
    @MainActor static func main() throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--mcp-fixture" {
            MCPStdio(endpoint: CommandLine.arguments[2]).run()
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--app-fixture" { return StartedApp.main() }
        _ = NSApplication.shared
        Motion.still = true
        let settings = AppSettings()
        // Only the test of the tags asks for them.
        let tags = settings.autoTags
        settings.autoTags = false
        defer { settings.autoTags = tags }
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
        func hasControls(_ window: NSWindow) -> Bool {
            [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].allSatisfy {
                guard let button = window.standardWindowButton($0) else { return false }
                return button.isEnabled && !button.isHidden
            }
        }
        precondition(hasControls(panel))
        let quick = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "l", charactersIgnoringModifiers: "l", isARepeat: false, keyCode: 37)!
        precondition(!panel.performKeyEquivalent(with: quick))
        model.note = "Local"
        for number in 1...12 {
            try Data().write(to: folder.appendingPathComponent("Local \(number).m4a"))
        }
        var scanned = false
        Task { await collection.sync(); scanned = true }
        while !scanned { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try collection.create(at: temp.appendingPathComponent("second"))
        precondition(settle("another catalog") == empty && model.note == "Local")
        try collection.open(place)
        precondition(settle("return to the first") == empty && collection.items.count == 12)
        precondition(panel.minSize.height == empty && panel.maxSize.height == empty)
        manager.hideMainWindow()
        manager.showMainWindow()
        precondition(settle("reopened compact") == empty && model.note == "Local")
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
        // Songs the agent came up with are shown exactly like the versions of one song.
        model.results = versions.map { SongResult(query: $0.id, songs: [$0], pick: $0.id) }
        model.offered = true
        model.selected = []
        precondition(settle("suggestions") == choices + 93 && model.candidates.map(\.song) == versions && model.action == "搜索")
        model.clear()
        precondition(settle("cleared results") == empty && !model.offered)

        // The completion message and its file share one row. Dismissing it leaves the player alone.
        let resolve = model.player.resolve
        model.player.resolve = { _ in
            try await Task.sleep(for: .seconds(10))
            throw CancellationError()
        }
        checkCovers(in: panel, of: model)
        let preview = Tune(source: .video(Video(known: "test", on: .youtube)), title: "Preview")
        model.player.toggle(preview)
        model.player.toggle()
        let withBar = settle("floating player")
        precondition(withBar > empty && withBar - empty == PlayerBar(player: model.player).reservedHeight)
        model.entries = [Entry(text: "Local 1.m4a", file: folder.appendingPathComponent("Local 1.m4a"), failed: false)]
        model.status = "已下载 1 首"
        let withResult = settle("one result and player")
        precondition(withResult > withBar && withResult <= withBar + 66)
        model.clear()
        precondition(settle("dismissed result") == withBar && model.player.tune == preview && !model.player.playing)
        model.player.stop()
        model.player.resolve = resolve
        precondition(settle("stopped player") == empty)
        print("PASS: compact download result and independent floating player")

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
        // Use the real TextEditor and key routing without starting an external search.
        let editor = panel.firstResponder as! NSTextView
        func enter(_ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: false, keyCode: 36)!
        }
        let submit = panel.submitSearch
        var submissions: [String] = []
        panel.submitSearch = { submissions.append(model.note) }
        editor.insertText("海岸", replacementRange: editor.selectedRange())
        _ = settle("typed")
        panel.sendEvent(enter())
        precondition(submissions == ["海岸"] && model.note == "海岸")
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        precondition(panel.performKeyEquivalent(with: enter(.command)))
        _ = settle("newline")
        precondition(model.note == "海\n岸" && submissions.count == 1)
        editor.setMarkedText("an", selectedRange: NSRange(location: 2, length: 0), replacementRange: editor.selectedRange())
        _ = panel.performKeyEquivalent(with: enter())
        precondition(submissions.count == 1)
        editor.unmarkText()
        editor.selectAll(nil)
        editor.insertText("", replacementRange: editor.selectedRange())
        panel.submitSearch = submit
        _ = settle("editor reset")
        print("PASS: Return submits, Command-Return inserts at the caret, IME keeps Return")
        manager.optionsExpanded = true
        _ = settle("conditions for composing")
        precondition(!views(panel.contentView!).contains { ($0 as? NSTextField)?.isEditable == true }, "One editor for text hints")
        model.note = "https://youtu.be/ABC12345678"
        _ = settle("video conditions")
        precondition(views(panel.contentView!).contains { ($0 as? NSTextField)?.isEditable == true }, "Video time remains editable")
        model.note = ""
        manager.optionsExpanded = false
        precondition(settle("composed", duration: 0.4) == empty)
        print("PASS: prompts make room for an input method")
        settings.windowMode = .notch
        let collapsed = settle("collapsed")
        manager.expandNotch()
        let expanded = settle("expanded")
        precondition(!panel.styleMask.contains(.titled))
        manager.collapseNotch()
        let again = settle("again")
        settings.windowMode = .floating
        let restored = settle("restored")
        // With the line below the versions that links to TikTok.
        precondition(choices > empty + 202 && choices < empty + 290, "\(choices) \(empty)")
        precondition(playlist > choices && playlist < 470, "\(playlist) \(choices)")
        precondition(reset == empty && restored == empty)
        precondition(collapsed == again && expanded > collapsed && expanded < 220)
        precondition(hasControls(panel))
        print("PASS: draft, candidate, playlist, resize, reopen, multiline, reset and notch layouts")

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
        precondition(window.isVisible && !panel.isVisible && hasControls(window))
        // It looks like the floating panel, without staying in front of other apps.
        precondition(window is LiquidPanel && window.level == .normal && !window.isOpaque)
        manager.reopen()
        precondition(!panel.isVisible)

        // The edge of the sidebar can be dragged, keeps its place, and goes back with a double click.
        let kept = ["librarySidebar", "libraryInfo"].map { ($0, UserDefaults.standard.object(forKey: $0)) }, frame = window.frame
        kept.forEach { UserDefaults.standard.removeObject(forKey: $0.0) }
        window.setContentSize(NSSize(width: 960, height: 600))
        _ = settle("library for dragging")
        func press(_ kind: NSEvent.EventType, _ x: Double, clicks: Int = 1) {
            window.sendEvent(NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: 300), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!)
        }
        func width() -> Double { UserDefaults.standard.object(forKey: "librarySidebar") as? Double ?? CollectionView.usualSidebar }
        func drag(from: Double, to: Double) {
            press(.leftMouseDown, from)
            for step in 1...8 {
                press(.leftMouseDragged, from + (to - from) * Double(step) / 8)
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            press(.leftMouseUp, to)
            _ = settle("sidebar \(to)")
        }
        drag(from: 200, to: 260)
        precondition(width() == 260, "Sidebar \(width())")
        drag(from: 260, to: 700)
        precondition(width() == 340, "The songs keep their place, \(width())")
        drag(from: 340, to: 20)
        precondition(width() == 164, "The names stay readable, \(width())")
        for clicks in 1...2 {
            press(.leftMouseDown, 164, clicks: clicks)
            press(.leftMouseUp, 164, clicks: clicks)
        }
        _ = settle("sidebar as usual")
        precondition(width() == CollectionView.usualSidebar, "Sidebar \(width())")
        UserDefaults.standard.set(true, forKey: "libraryInfo")
        _ = settle("details")
        try checkTagField(in: window, of: collection)
        for (key, value) in kept { UserDefaults.standard.set(value, forKey: key) }
        window.setFrame(frame, display: true)
        print("PASS: the sidebar's width follows the pointer within its limits")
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
            let linear = parts.map { component in
                component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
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
                func over(_ cover: Double) -> [Double] { own.map { $0 * cover + Surface.glass(dark: dark) * (1 - cover) } }
                let seen = over(Surface.opacity), side = over(Surface.side), ink = parts(.ink, dark: dark)
                for thin in [1, 0.76, 0.7] {
                    let mixed = zip(ink, side).map { $0 * thin + $1 * (1 - thin) }
                    precondition(contrast(mixed, side) >= 4.5, "Side panel \(thin) \(dark) \(depth) \(contrast(mixed, side))")
                }
                for (name, color) in [("ink", Color.ink), ("secondary", .inkSecondary), ("warning", .warning)] {
                    precondition(contrast(parts(color, dark: dark), seen) >= 4.5, "\(name) \(dark) \(depth) \(contrast(parts(color, dark: dark), seen))")
                }
                if depth >= 0 && dark || depth <= 0 && !dark {
                    precondition(contrast(parts(.success, dark: dark), seen) >= 3, "Settings status indicator")
                }
            }
            precondition(contrast(parts(.onInk, dark: dark), parts(.ink, dark: dark)) >= 4.5)
        }
        let depth = settings.depth
        settings.depth = 0.5
        precondition(AppSettings().depth == 0.5)
        settings.depth = depth
        manager.openSettings()
        _ = settle("settings window")
        let settingsWindow = NSApp.windows.first { $0.title == "TrackCrate 设置" }!
        precondition(hasControls(settingsWindow))
        settingsWindow.performClose(nil)
        precondition(!settingsWindow.isVisible)
        print("PASS: system window controls, library close shortcut and readable contrast")
        let started = Process()
        started.executableURL = Bundle.main.executableURL!
        started.arguments = ["--app-fixture", temp.path]
        try started.run()
        started.waitUntilExit()
        precondition(started.terminationReason == .exit && started.terminationStatus == 0, "Windows in the started app")
        print("PASS: library and settings windows keep their size in the started app, an impossible size is left behind")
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
        /// The heights of the panel on its way to the last one, which it must not pass.
        func travel(_ name: String, _ change: () -> Void) -> CGFloat {
            let start = panel.frame.height
            var heights = [CGFloat]()
            Motion.still = false
            change()
            for _ in 0..<60 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                heights.append(panel.frame.height)
            }
            Motion.still = true
            let end = panel.frame.height, up = end > start
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                precondition(heights.contains { $0 != end && $0 != start }, "\(name) moves gradually")
                precondition(zip([start] + heights, heights).allSatisfy { up ? $0 <= $1 : $0 >= $1 }, "\(name) goes one way \(heights)")
            }
            return end
        }
        let shown = travel("Results") {
            model.results = [SongResult(query: "q", songs: [Song(id: "ABC12345679", title: "Local", channel: "Offline")])]
            model.status = "1 个版本"
        }
        precondition(shown > folded + 90)
        let away = travel("Putting away") { model.folded = true }
        precondition(away > folded + 20 && away < shown - 50, "One line stays, \(folded) \(away) \(shown)")
        precondition(travel("Coming back") { model.folded = false } == shown)
        precondition(travel("Clearing") { model.clear() } == folded, "Nothing stays of the results")
        let unfolded = travel("Conditions") { manager.optionsExpanded = true }
        precondition(unfolded > folded + 90 && unfolded < 420)
        // Three long names fit into the narrowest panel.
        panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.minY, width: 480, height: panel.frame.height), display: true)
        model.options.references = (1...3).compactMap { SavedReference(Favorite(title: "A very long name of a song, part \($0)", artist: "An orchestra with a long name")) }
        _ = settle("three references")
        precondition(panel.minSize.width == 480 && panel.frame.width == 480)
        model.options.references = []
        // A question of the agent is shown whole, however many lines it needs.
        let asked = "Which artist or album is this? I only see a portrait and some text that looks like a watermark. "
        let heights = [1, 2, 4].map { times in
            model.entries = [Entry(text: String(repeating: asked, count: times), file: nil, failed: true)]
            return settle("a question", duration: 0.6)
        }
        precondition(heights[1] >= heights[0] + 15 && heights[2] >= heights[1] + 45, "\(heights)")
        model.entries = []
        manager.optionsExpanded = false
        precondition(settle("conditions folded again", duration: 0.4) == folded)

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
        model.options.picture = try CluePicture(at: URL(fileURLWithPath: "docs/TrackCrate-Icons.png"))
        precondition(leave())
        model.options.picture = nil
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
        if model.tools.missing.isEmpty { try checkTagging(settings: settings) }
        checkLinks()
        if model.tools.find("ffmpeg") != nil { try checkSites(settings: settings) }
        if model.tools.find("ffmpeg") != nil { try testPlayer(folder: folder, tools: model.tools) }
        if model.tools.find("ffmpeg") != nil { try testPieces(folder: folder, tools: model.tools) }
    }

    /// A server like Bilibili's: it wants to know the page, and only hands out small parts of a file.
    @MainActor static func testPieces(folder: URL, tools: Tools) throws {
        let engine = Engine(tools: tools, backend: "", root: folder, report: { _ in })
        let sound = folder.appendingPathComponent("pieces.m4s"), log = folder.appendingPathComponent("pieces.log")
        _ = try engine.run("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "anoisesrc=d=90:a=0.1", "-c:a", "aac", "-b:a", "128k",
                                      "-frag_duration", "5000000", "-movflags", "+dash+global_sidx", "-f", "mp4", sound.path])
        let whole = try Data(contentsOf: sound), place = URL(string: "https://h/a.m4s?x=1,2&y=%22")!
        let list = PieceList(whole.prefix(PieceList.head), of: place)!
        let rows = list.text.components(separatedBy: "\n")
        let pieces = rows.filter { $0.hasPrefix("#EXT-X-BYTERANGE:") }.map { $0.dropFirst(17).split(separator: "@").compactMap { Int($0) } }
        precondition(pieces.count > 15 && rows.count { $0 == place.absoluteString } == pieces.count && rows.contains("#EXT-X-TARGETDURATION:6"), list.text)
        precondition(zip(pieces, pieces.dropFirst()).allSatisfy { $0[0] + $0[1] == $1[1] }, "One follows the other")
        precondition(pieces.allSatisfy { whole[($0[1] + 4)..<($0[1] + 8)] == Data("moof".utf8) }, "Each begins where a piece begins")
        let seconds = rows.filter { $0.hasPrefix("#EXTINF:") }.compactMap { Double($0.dropFirst(8).dropLast()) }.reduce(0, +)
        precondition(abs(seconds - 90) < 0.2 && pieces.last![0] + pieces.last![1] <= whole.count)
        for broken in [Data(), Data("not a sound".utf8), Data(whole.prefix(40)), Data(whole.prefix(760)), try Data(contentsOf: folder.appendingPathComponent("stream.m4a"))] {
            precondition(PieceList(broken.prefix(PieceList.head), of: place) == nil, "\(broken.count)")
        }

        let server = Process(), output = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["python3", "-I", "-c", """
        import http.server, re, sys
        sound = open(sys.argv[1], "rb").read()
        class Handler(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            def do_GET(self):
                part = re.fullmatch(r"bytes=(\\d+)-(\\d+)", self.headers.get("Range", ""))
                fine = part and self.headers.get("Referer") == "https://page/" and int(part[2]) - int(part[1]) < 300000
                with open(sys.argv[2], "a") as log: log.write(("fine " if fine else "refused ") + self.headers.get("Range", "-") + "\\n")
                body = sound[int(part[1]):int(part[2]) + 1] if fine else b""
                self.send_response(206 if fine else 403)
                if fine: self.send_header("Content-Range", f"bytes {part[1]}-{int(part[1]) + len(body) - 1}/{len(sound)}")
                self.send_header("Content-Type", "video/mp4")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            def log_message(self, *rest): pass
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        print(server.server_port, flush=True)
        server.serve_forever()
        """, sound.path, log.path]
        server.standardOutput = output
        try server.run()
        defer { server.terminate() }
        let port = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        func asked() -> [String] { ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

        let player = Player(silent: true)
        defer { player.stop() }
        player.resolve = { video in
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(video.id).m4s")!)
            request.setValue("https://page/", forHTTPHeaderField: "Referer")
            return [request]
        }
        func wait(_ label: String, until done: () -> Bool) {
            let deadline = Date().addingTimeInterval(10)
            while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            precondition(done(), "\(label) \(player.error ?? "") \(asked())")
        }
        let tune = Tune(source: .video(Video(.bilibili, "BV1gb4y127eg")!), title: "Long", seconds: 90)
        player.toggle(tune)
        wait("plays piece by piece") { player.state(of: tune.source) == .playing && player.clock.time > 0 }
        precondition(player.clock.length == 90 && player.error == nil && asked().allSatisfy { $0.hasPrefix("fine") }, "\(asked())")
        player.seek(to: 70)
        wait("goes on from any place") { player.state(of: tune.source) == .playing && player.clock.time > 70.2 }
        player.toggle()
        precondition(player.state(of: tune.source) == .paused)
        player.toggle()
        player.seek(to: 89)
        wait("ends") { player.tune == nil }
        precondition(player.error == nil)
        // A pause while the table is still being read stays a pause.
        player.toggle(tune)
        player.toggle()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        precondition(player.state(of: tune.source) == .paused && !player.loading && player.clock.time == 0)
        player.toggle()
        wait("starts after all") { player.clock.time > 0 }
        player.stop()
        // Without the table it is opened as before, which this server refuses.
        player.pieces = { _ in nil }
        player.toggle(tune)
        wait("refused") { player.error != nil }
        precondition(player.tune == nil && asked().contains { $0.hasPrefix("refused") })
        print("PASS: long sounds from Bilibili play piece by piece, from any place")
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

        // One song again and again, until the user picks the next one.
        player.mode = .one
        player.play(b, in: [a, b, c])
        wait("once") { player.clock.time > 0.7 }
        wait("again") { player.tune == b && player.clock.time < 0.5 }
        wait("still playing") { player.playing && player.clock.time > 0.7 }
        precondition(player.hasNext && player.error == nil)
        player.next()
        precondition(player.tune == c && !player.hasNext)

        // At random: every song once in a round, no end, and never the same one twice in a row.
        let many = (0..<6).map { Tune(source: a.source, title: "\($0)", song: UUID()) }
        player.mode = .shuffle
        player.play(many)
        precondition(player.mode == .shuffle && player.hasNext && !player.hasPrevious)
        var heard = [player.tune!.song!]
        for _ in 0..<40 {
            player.next()
            heard.append(player.tune!.song!)
        }
        precondition(Set(heard[0..<6]).count == 6 && zip(heard, heard.dropFirst()).allSatisfy { $0 != $1 })
        precondition((0..<6).allSatisfy { start in Set(heard[(start * 5)...(start * 5 + 5)]).count == 6 }, "Everything has its turn in each round")
        player.previous()
        precondition(player.tune!.song == heard[39])
        // A song that is removed isn't in any order any more. In order it goes on from where it is.
        let now = player.tune!, gone = many.first { $0 != now }!
        player.update { $0 == gone ? nil : $0 }
        player.mode = .order
        let left = many.filter { $0 != gone }, place = left.firstIndex(of: now)!
        precondition(player.tune == now && player.hasNext == (place < 4) && player.hasPrevious == (place > 0))
        // The button above a list plays it the way that is chosen, and leaves that as it is.
        player.play(many)
        precondition(player.tune == many[0] && player.mode == .order)
        player.mode = .one
        player.play(many)
        precondition(player.tune == many[0] && player.mode == .one)
        player.mode = .shuffle
        let firsts = Set((0..<40).map { _ in player.play(many); return player.tune!.song! })
        precondition(player.mode == .shuffle && player.hasNext && firsts.count > 1, "At random it starts anywhere")

        // A version on YouTube: its address is asked for once, and the length comes from the search.
        let clip = Tune(source: video("VIDEO"), title: "V", seconds: 12)
        // One song again is for the library. Nothing by a preview says so, or turns it off.
        player.mode = .one
        player.toggle(clip)
        precondition(player.clock.length == 12 && player.tune?.isPreview == true)
        wait("streaming") { player.state(of: clip.source) == .playing && player.clock.time > 0 }
        precondition(player.clock.length == 12)
        player.seek(to: 11.5)
        wait("the end of the version") { player.tune == nil }
        player.mode = .order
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
