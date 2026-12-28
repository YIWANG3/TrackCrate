import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var windowManager: WindowManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? fm.removeItem(at: Engine.samples)
        windowManager?.setupMainWindow()
        windowManager?.downloader.collection.load()
        windowManager?.downloader.mcp.restore()
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowManager?.downloader.mcp.shutdown()
        try? windowManager?.downloader.collection.saveDrafts()
    }

    /// A catalog opened from the Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let manager = windowManager, let url = urls.first(where: { $0.pathExtension == CatalogFile.pathExtension }) else { return }
        manager.openCatalog(url)
        manager.showMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowManager?.reopen()
        return true
    }

    func applicationDidResignActive(_ notification: Notification) {
        windowManager?.enforceAlwaysOnTop()
    }
}

#if !PANEL_TESTS
@main enum TrackCrateEntry {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == "--mcp" {
            MCPStdio().run()
        } else { TrackCrateApp.main() }
    }
}

struct TrackCrateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var settings: AppSettings
    @StateObject private var downloader: Downloader
    @StateObject private var windowManager: WindowManager
    @StateObject private var player: Player

    init() {
        let appSettings = AppSettings()
        let appDownloader = Downloader(settings: appSettings)
        let manager = WindowManager(settings: appSettings, downloader: appDownloader)
        _settings = StateObject(wrappedValue: appSettings)
        _downloader = StateObject(wrappedValue: appDownloader)
        _windowManager = StateObject(wrappedValue: manager)
        _player = StateObject(wrappedValue: appDownloader.player)
        delegate.windowManager = manager
    }

    var body: some Scene {
        MenuBarExtra("TrackCrate", systemImage: "waveform") {
            Button("打开 TrackCrate") {
                windowManager.showMainWindow()
            }
            Button("整理曲库") {
                windowManager.openCollection()
            }
            Button("打开音乐文件夹") {
                downloader.reveal()
            }
            if let tune = player.tune {
                Divider()
                // Music goes on when the windows are closed.
                Button((player.playing ? "暂停 " : "继续播放 ") + String(tune.title.prefix(40))) { player.toggle() }
                Button("停止播放") { player.stop() }
            }
            Divider()
            Button(settings.windowMode == .notch ? "切换为页面悬浮" : "切换为顶部刘海吸顶") {
                settings.windowMode = settings.windowMode == .notch ? .floating : .notch
            }
            Button("设置…") {
                windowManager.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
            Divider()
            Button("退出") {
                NSApp.terminate(nil)
            }
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") {
                    windowManager.openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
#endif
