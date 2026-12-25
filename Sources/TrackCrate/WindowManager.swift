import SwiftUI
import AppKit
import Combine

final class LiquidPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovable = true
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

}

private final class PanelHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// Background for a strip of window chrome: pressing anywhere on it that no control covers
/// drags the window. Put it behind the strip and mark decorative content on top of it
/// `.allowsHitTesting(false)` so presses fall through to it.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window, window.isMovable else { return }
            window.performDrag(with: event)
        }
    }
}

struct NotchGeometry: Equatable {
    let hasNotch: Bool
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let notchMidX: CGFloat
    let screenMaxY: CGFloat

    static func current() -> NotchGeometry {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            return NotchGeometry(hasNotch: false, notchWidth: 190, notchHeight: 32, notchMidX: 720, screenMaxY: 900)
        }
        if let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea,
           screen.safeAreaInsets.top > 0 {
            let width = max(140, screen.frame.width - left.width - right.width)
            let height = screen.safeAreaInsets.top
            let midX = screen.frame.minX + left.width + width / 2
            return NotchGeometry(
                hasNotch: true,
                notchWidth: width,
                notchHeight: height,
                notchMidX: midX,
                screenMaxY: screen.frame.maxY
            )
        }
        let barHeight = max(28, screen.frame.maxY - screen.visibleFrame.maxY)
        return NotchGeometry(
            hasNotch: false,
            notchWidth: 180,
            notchHeight: min(36, barHeight),
            notchMidX: screen.frame.midX,
            screenMaxY: screen.frame.maxY
        )
    }
}

struct NotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let t = topCornerRadius
        let b = bottomCornerRadius
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + t, y: rect.minY + t),
            control: CGPoint(x: rect.minX + t, y: rect.minY)
        )
        p.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + t + b, y: rect.maxY),
            control: CGPoint(x: rect.minX + t, y: rect.maxY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - t, y: rect.maxY - b),
            control: CGPoint(x: rect.maxX - t, y: rect.maxY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - t, y: rect.minY)
        )
        p.closeSubpath()
        return p
    }
}

@MainActor
final class WindowManager: ObservableObject {
    let settings: AppSettings
    let downloader: Downloader

    @Published var notchExpanded = false
    @Published var localTracksExpanded = false
    @Published var notchGeometry = NotchGeometry.current()
    private var mainPanel: LiquidPanel?
    private var settingsPanel: LiquidPanel?
    private var collectionWindow: NSWindow?
    let catalog = CatalogSearch()
    let finder = FinderSession()
    private var restoreInbox = false
    private var cancellables = Set<AnyCancellable>()
    private var retractTask: Task<Void, Never>?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var notchHeight: CGFloat = 180
    private var floatingHeight: CGFloat = 134

    init(settings: AppSettings, downloader: Downloader) {
        self.settings = settings
        self.downloader = downloader

        settings.$windowMode
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] mode in
                self?.applyWindowMode(mode, reposition: true)
            }
            .store(in: &cancellables)

        settings.$appearance
            .receive(on: RunLoop.main)
            .sink { [weak self] mode in
                self?.applyAppearance(mode)
            }
            .store(in: &cancellables)

        // What was being matched or found belongs to the other catalog, also while the window is closed.
        downloader.collection.$file
            .removeDuplicates()
            .dropFirst()
            .sink { [catalog, finder, weak library = downloader.collection] _ in
                catalog.prepare("")
                finder.prepare("")
                if library?.section == .match { library?.section = .songs }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.notchGeometry = NotchGeometry.current()
                if self.settings.windowMode == .notch {
                    self.positionNotchCanvas()
                }
            }
            .store(in: &cancellables)
    }

    deinit {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m) }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m) }
    }

    func setupMainWindow() {
        guard mainPanel == nil else {
            showMainWindow()
            return
        }
        let panel = LiquidPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: floatingHeight))
        let host = PanelHost(
            rootView: MainPanelRoot(
                lib: downloader,
                settings: settings,
                wm: self
            )
        )
        // Let Inbox's width range and content height constrain the panel on every layout.
        host.sizingOptions = [.minSize, .maxSize]
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        self.mainPanel = panel
        applyWindowMode(settings.windowMode, reposition: true)
        showMainWindow()
    }

    func reopen() {
        if let window = collectionWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
        } else {
            showMainWindow()
        }
    }

    func showMainWindow() {
        if mainPanel == nil {
            setupMainWindow()
            return
        }
        guard let panel = mainPanel else { return }
        if settings.windowMode == .notch {
            expandNotch()
        } else {
            fitContent(height: floatingHeight, notch: false)
            panel.ignoresMouseEvents = false
            panel.orderFrontRegardless()
            panel.makeKey()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func hideMainWindow() {
        if settings.windowMode == .notch {
            collapseNotch()
        } else {
            localTracksExpanded = false
            mainPanel?.orderOut(nil)
        }
    }

    func expandNotch() {
        guard settings.windowMode == .notch, let panel = mainPanel else { return }
        retractTask?.cancel()
        panel.ignoresMouseEvents = false
        if !notchExpanded {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                notchExpanded = true
            }
        }
        positionNotchCanvas()
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func collapseNotch() {
        guard settings.windowMode == .notch, let panel = mainPanel else { return }
        retractTask?.cancel()
        localTracksExpanded = false
        if notchExpanded {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                notchExpanded = false
            }
        }
        panel.ignoresMouseEvents = true
        positionNotchCanvas()
    }

    func enforceAlwaysOnTop() {
        guard let panel = mainPanel, panel.isVisible else { return }
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = settings.windowMode == .notch ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3) : .floating
        panel.orderFrontRegardless()
    }

    /// Another catalog, unless a download is still going into the open one.
    func openCatalog(_ url: URL) {
        if downloader.working {
            downloader.collectionError = "下载完成后再打开其他曲库。"
        } else { CatalogPanels.open(url, in: downloader.collection) }
    }

    func openCollection() {
        let library = downloader.collection
        if library.selection == nil && library.section == .songs { library.selection = library.items.first?.id }
        Task { await library.sync() }
        if collectionWindow == nil {
            // Looks like the other panels, but stays among the ordinary windows.
            let window = LiquidPanel(contentRect: NSRect(x: 0, y: 0, width: 830, height: 560))
            window.isFloatingPanel = false
            window.level = .normal
            window.collectionBehavior = [.managed, .participatesInCycle]
            library.$file.sink { [weak window] in window?.title = "TrackCrate · " + $0.name }.store(in: &cancellables)
            window.minSize = NSSize(width: 680, height: 400)
            let host = PanelHost(rootView: CollectionView(
                library: library, search: catalog, finder: finder, model: downloader, settings: settings,
                onInbox: { [weak self] in self?.showMainWindow() },
                onSettings: { [weak self] in self?.openSettings() },
                onClose: { [weak self] in self?.collectionWindow?.close() }
            ))
            host.sizingOptions = []
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            window.contentView = host
            window.center()
            window.setFrameAutosaveName("TrackCrateCollection")
            collectionWindow = window
            NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window)
                .sink { [weak self] _ in
                    guard let self else { return }
                    self.finder.cancel()
                    if self.restoreInbox { self.showMainWindow() }
                    self.restoreInbox = false
                }
                .store(in: &cancellables)
        }
        if !downloader.working && mainPanel?.isVisible == true {
            restoreInbox = settings.windowMode == .floating
            hideMainWindow()
        }
        applyAppearance(settings.appearance)
        collectionWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openSettings() {
        if let existing = settingsPanel {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let panel = LiquidPanel(contentRect: NSRect(x: 0, y: 0, width: 550, height: 556))
        panel.title = "TrackCrate 设置"
        panel.minSize = NSSize(width: 500, height: 420)
        panel.maxSize = NSSize(width: 720, height: 640)
        panel.level = .floating
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = PanelHost(
            rootView: SettingsView(lib: downloader, library: downloader.collection, settings: settings) { [weak self] in
                self?.settingsPanel?.orderOut(nil)
            }
        )
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        panel.center()
        self.settingsPanel = panel
        panel.makeKeyAndOrderFront(nil)
        applyAppearance(settings.appearance)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func applyAppearance(_ mode: AppAppearance) {
        let nsAppearance: NSAppearance?
        switch mode {
        case .system: nsAppearance = nil
        case .light: nsAppearance = NSAppearance(named: .aqua)
        case .dark: nsAppearance = NSAppearance(named: .darkAqua)
        }
        settingsPanel?.appearance = nsAppearance
        collectionWindow?.appearance = nsAppearance
        if settings.windowMode == .floating {
            mainPanel?.appearance = nsAppearance
        } else {
            mainPanel?.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func handleNotchHover(_ hovering: Bool) {
        guard settings.windowMode == .notch else { return }
        retractTask?.cancel()
        if hovering {
            expandNotch()
        } else {
            let shouldStayOpen = !downloader.results.isEmpty
                || !downloader.playlist.isEmpty
                || !downloader.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard !shouldStayOpen else { return }
            retractTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(360))
                guard !Task.isCancelled, let self else { return }
                let stillClean = self.downloader.results.isEmpty
                    && self.downloader.playlist.isEmpty
                    && self.downloader.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if stillClean {
                    self.collapseNotch()
                }
            }
        }
    }

    private func startNotchMouseMonitors() {
        stopNotchMouseMonitors()
        let handler: (NSEvent) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkNotchCursor()
            }
        }
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: handler)
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { event in
            handler(event)
            return event
        }
    }

    private func stopNotchMouseMonitors() {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m); globalMouseMonitor = nil }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m); localMouseMonitor = nil }
    }

    private func checkNotchCursor() {
        guard settings.windowMode == .notch, !notchExpanded else { return }
        let loc = NSEvent.mouseLocation
        let geo = notchGeometry
        let triggerWidth = max(geo.notchWidth + (downloader.working ? 68 : 24), 210)
        let triggerRect = NSRect(
            x: geo.notchMidX - triggerWidth / 2,
            y: geo.screenMaxY - geo.notchHeight - 4,
            width: triggerWidth,
            height: geo.notchHeight + 6
        )
        if triggerRect.contains(loc) {
            expandNotch()
        }
    }

    func applyWindowMode(_ mode: WindowMode, reposition: Bool) {
        guard let panel = mainPanel else { return }
        panel.isMovable = mode == .floating
        retractTask?.cancel()
        localTracksExpanded = false
        switch mode {
        case .floating:
            stopNotchMouseMonitors()
            panel.styleMask.insert(.resizable)
            panel.level = .floating
            panel.isMovableByWindowBackground = false
            panel.ignoresMouseEvents = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            notchExpanded = false
            if reposition {
                let targetSize = CGSize(width: 620, height: floatingHeight)
                if let screen = NSScreen.main ?? NSScreen.screens.first {
                    let x = round(screen.visibleFrame.midX - targetSize.width / 2)
                    let y = round(screen.visibleFrame.midY - targetSize.height / 2 + 80)
                    panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: targetSize), display: true, animate: false)
                }
            }
            panel.orderFrontRegardless()
            applyAppearance(settings.appearance)
        case .notch:
            notchGeometry = NotchGeometry.current()
            panel.minSize = .zero
            panel.styleMask.remove(.resizable)
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
            panel.isMovableByWindowBackground = false
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            notchExpanded = false
            panel.ignoresMouseEvents = true
            positionNotchCanvas()
            applyAppearance(settings.appearance)
            startNotchMouseMonitors()
            panel.orderFrontRegardless()
        }
    }

    // Measure the intrinsic stack independently of the current window proposal.
    func fitContent(height: CGFloat, notch: Bool) {
        guard let panel = mainPanel, height > 0, notch == (settings.windowMode == .notch) else { return }
        let height = ceil(height)
        if notch {
            notchHeight = height
            if notchExpanded { positionNotchCanvas() }
            return
        }
        floatingHeight = height
        guard panel.frame.height != height else { return }
        var frame = panel.frame
        let top = frame.maxY
        frame.size.height = height
        frame.origin.y = top - height
        if let visible = panel.screen?.visibleFrame {
            frame.origin.y = max(visible.minY, min(frame.origin.y, visible.maxY - height))
        }
        panel.setFrame(frame, display: true)
    }

    private func positionNotchCanvas() {
        guard let panel = mainPanel else { return }
        let geo = notchGeometry
        let notchCanvasSize = CGSize(width: 644, height: notchExpanded ? notchHeight : geo.notchHeight)
        let target = NSRect(
            x: round(geo.notchMidX - notchCanvasSize.width / 2),
            y: geo.screenMaxY - notchCanvasSize.height,
            width: notchCanvasSize.width,
            height: notchCanvasSize.height
        )
        if panel.frame != target { panel.setFrame(target, display: true, animate: false) }
    }
}
