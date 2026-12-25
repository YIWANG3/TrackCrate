import AppKit

@main
struct PanelTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let settings = AppSettings()
        settings.windowMode = .floating
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let collection = TrackCollection(file: temp.appendingPathComponent("test.json"))
        let model = Downloader(settings: settings, collection: collection)
        let manager = WindowManager(settings: settings, downloader: model)
        manager.setupMainWindow()
        let panel = NSApp.windows.compactMap { $0 as? LiquidPanel }.first!
        func settle(_ label: String) -> CGFloat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            print(label, panel.frame)
            return panel.frame.height
        }
        let empty = settle("empty")
        model.note = "Past Life"
        model.working = true
        model.status = "选择音源"
        model.candidateTitle = model.note
        model.choices = (1...3).map { Song(id: "fixture-\($0)", title: "Past Life", channel: "Offline") }
        let choices = settle("choices")
        model.choices = []
        model.working = false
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
        manager.collapseNotch()
        let again = settle("again")
        settings.windowMode = .floating
        let restored = settle("restored")
        precondition(choices > empty + 170 && choices < empty + 240)
        precondition(playlist > choices && playlist < 470)
        precondition(reset == empty && restored == empty)
        precondition(collapsed == again && expanded > collapsed && expanded < 220)
        print("PASS: candidate, playlist, resize, reopen, multiline, reset and notch layouts")

        model.note = "https://www.bilibili.com/video/BV12g4y137UA/?p=2"
        model.playlist = (0..<10).map { String(format: "%02d:12 Title %d", $0, $0) }
        model.selected = [0, 2, 4]
        let id = model.bookmarkInput()
        precondition(id != nil && model.bookmarkInput() == id && collection.items.count == 3)
        precondition(collection.items[1].primaryURL?.absoluteString.hasSuffix("?p=2&t=132") == true)
        manager.openFinder()
        _ = settle("smart search")
        precondition(collection.section == .finder && manager.finder.input.batch.count == 3)
        let window = NSApp.windows.first { $0.title == "TrackCrate · 音乐收藏" }!
        precondition(window.isVisible && !panel.isVisible)
        manager.reopen()
        precondition(!panel.isVisible)
        window.close()
        _ = settle("returned to inbox")
        precondition(panel.isVisible)
        model.note = ""
        model.choices = [Song(id: "ABC12345678", title: "Fixture", channel: "Fixture Artist")]
        model.bookmarkChoice(model.choices[0])
        precondition(model.choices.isEmpty && collection.items.count == 4)
        let reloaded = TrackCollection(file: temp.appendingPathComponent("test.json"))
        precondition(reloaded.items.count == 4 && reloaded.items.first?.recording?.host == "www.youtube.com")
        print("PASS: three selected cues, no duplicate, collection window, close and bookmark-only choice")
    }
}
