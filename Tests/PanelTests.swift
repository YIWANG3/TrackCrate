import AppKit

@main
struct PanelTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let settings = AppSettings()
        settings.windowMode = .floating
        let model = Downloader(settings: settings)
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
    }
}
