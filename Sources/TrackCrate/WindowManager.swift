import SwiftUI
import AppKit
import Combine

final class LiquidPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    // The notch uses a borderless canvas. Every free-standing window uses AppKit's
    // actual close, minimize and zoom buttons and their system accessibility actions.
    private static let standard: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]

    func setWindowControls(_ visible: Bool) {
        if visible {
            styleMask = Self.standard
            titleVisibility = .hidden
            titlebarAppearsTransparent = true
            titlebarSeparatorStyle = .none
            toolbarStyle = .unified
            // A transparent unified titlebar centers the native controls in our 52 pt header.
            if toolbar == nil { toolbar = NSToolbar() }
        } else {
            toolbar = nil
            styleMask = [.borderless, .fullSizeContentView]
        }
    }

    // Only the main panel owns a multiline search editor. Field editors (filter,
    // playlist name, etc.) and input methods must keep their own Return behavior.
    var submitSearch: (() -> Void)?

    private func handleReturn(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.keyCode == 36 || event.keyCode == 76,
              let submitSearch, attachedSheet == nil,
              let editor = firstResponder as? NSTextView, !editor.isFieldEditor,
              editor.isEditable, !editor.hasMarkedText() else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command {
            editor.insertNewline(nil)
        } else if modifiers.isEmpty {
            if !event.isARepeat { submitSearch() }
        } else { return false }
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleReturn(event) { return true }
        if styleMask.contains(.closable), attachedSheet == nil,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        // Plain Return can arrive directly as a keyDown without menu dispatch.
        if !handleReturn(event) { super.sendEvent(event) }
    }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: Self.standard,
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        setWindowControls(true)
        isMovable = true
        ignoresMouseEvents = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    /// Where a window can still be dragged by its header: below the menu bar, on a screen that is there.
    static func reachable(_ frame: NSRect, in areas: [NSRect]) -> NSRect {
        func shared(_ area: NSRect) -> CGFloat {
            let part = area.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let area = areas.max(by: { shared($0) < shared($1) }) else { return frame }
        var frame = frame
        let grip: CGFloat = 120, header: CGFloat = 54
        frame.origin.x = min(max(frame.minX, area.minX + grip - frame.width), area.maxX - grip)
        frame.origin.y = min(max(frame.maxY, area.minY + header), area.maxY) - frame.height
        return frame
    }

    /// Shows a view in a window that keeps the size the user gives it.
    func hold(_ view: some View) {
        let host = PanelHost(rootView: view)
        host.safeAreaRegions = []
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        // As the content view itself, SwiftUI's host sizes the window. It added the height of the
        // title bar on every layout, until AppKit gave up and ended the app.
        let box = NSView(frame: NSRect(origin: .zero, size: frame.size))
        host.frame = box.bounds
        host.autoresizingMask = [.width, .height]
        box.addSubview(host)
        contentView = box
    }

    func bringWithinReach() {
        let place = Self.reachable(frame, in: NSScreen.screens.map(\.visibleFrame))
        if place != frame { setFrame(place, display: true) }
    }
}

/// Runs a dialog with the notch panel below it. That panel is above everything else, dialogs too.
@MainActor func inFront(_ dialog: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse {
    let panels = NSApp.windows.filter { $0 is LiquidPanel && $0.level > .floating }
    let levels = panels.map(\.level)
    for panel in panels { panel.level = .floating }
    defer { for (panel, level) in zip(panels, levels) { panel.level = level } }
    return dialog()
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
    @Published var optionsExpanded = false
    @Published var notchGeometry = NotchGeometry.current()
    private var mainPanel: LiquidPanel?
    private var settingsPanel: LiquidPanel?
    private var collectionWindow: LiquidPanel?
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

        downloader.collection.$file
            .removeDuplicates()
            .dropFirst()
            .sink { [weak downloader] _ in downloader?.catalogChanged() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.notchGeometry = NotchGeometry.current()
                if self.settings.windowMode == .notch {
                    self.positionNotchCanvas()
                }
                self.collectionWindow?.bringWithinReach()
                self.settingsPanel?.bringWithinReach()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification)
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                Task {
                    while NSEvent.pressedMouseButtons != 0 { try? await Task.sleep(for: .milliseconds(100)) }
                    self?.collectionWindow?.bringWithinReach()
                    self?.settingsPanel?.bringWithinReach()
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
        panel.submitSearch = { [weak downloader] in
            if let downloader, downloader.canSubmit { downloader.submit() }
        }
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: panel)
            .sink { [weak self] _ in
                self?.downloader.player.stopPreview()
            }
            .store(in: &cancellables)
        host.safeAreaRegions = []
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
        if let window = collectionWindow, window.isVisible || window.isMiniaturized {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            showMainWindow()
        }
    }

    func showMainWindow() {
        // From here on the user opens and closes it.
        restoreInbox = false
        if mainPanel == nil {
            setupMainWindow()
            return
        }
        guard let panel = mainPanel else { return }
        if panel.isMiniaturized { panel.deminiaturize(nil) }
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
        downloader.player.stopPreview()
        if settings.windowMode == .notch {
            collapseNotch()
        } else {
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
        downloader.player.stopPreview()
        optionsExpanded = false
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
        if library.selection.isEmpty, let first = library.visible.first { library.selection = [first.id] }
        Task { await library.sync() }
        if collectionWindow == nil {
            // Looks like the other panels, but stays among the ordinary windows.
            let size = NSSize(width: 960, height: 640)
            let window = LiquidPanel(contentRect: NSRect(origin: .zero, size: size))
            window.isFloatingPanel = false
            window.level = .normal
            window.collectionBehavior = [.managed, .participatesInCycle]
            library.$file.sink { [weak window] in window?.title = "TrackCrate · " + $0.name }.store(in: &cancellables)
            window.minSize = NSSize(width: 720, height: 420)
            window.hold(CollectionView(
                library: library, model: downloader, player: downloader.player, settings: settings,
                onInbox: { [weak self] in self?.showMainWindow() },
                onSimilar: { [weak self] song in
                    guard let self else { return }
                    self.downloader.similar(to: song)
                    self.optionsExpanded = true
                    self.showMainWindow()
                }
            ))
            window.center()
            window.setFrameAutosaveName("TrackCrateCollection")
            // The build that let the window grow also saved its size, taller than any screen.
            if !NSScreen.screens.contains(where: { $0.frame.height >= window.frame.height }) {
                window.setContentSize(size)
                window.center()
            }
            collectionWindow = window
            NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window)
                .sink { [weak self] _ in
                    guard let self else { return }
                    try? library.saveDrafts()
                    if self.restoreInbox { self.showMainWindow() }
                    self.restoreInbox = false
                }
                .store(in: &cancellables)
        }
        if mainPanel?.isVisible == true {
            restoreInbox = settings.windowMode == .floating
            hideMainWindow()
        }
        applyAppearance(settings.appearance)
        collectionWindow?.bringWithinReach()
        if let window = collectionWindow, window.isMiniaturized { window.deminiaturize(nil) }
        collectionWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openSettings() {
        if let existing = settingsPanel {
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let panel = LiquidPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 556))
        panel.title = "TrackCrate 设置"
        panel.minSize = NSSize(width: 670, height: 420)
        panel.maxSize = NSSize(width: 900, height: 680)
        panel.level = .floating
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hold(SettingsView(lib: downloader, library: downloader.collection, settings: settings))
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
            guard !holdsNotchOpen else { return }
            retractTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(360))
                guard !Task.isCancelled, let self else { return }
                if !self.holdsNotchOpen { self.collapseNotch() }
            }
        }
    }

    /// The user has something in the panel that shouldn't go when the pointer leaves it.
    private var holdsNotchOpen: Bool {
        optionsExpanded || downloader.isReady || !downloader.results.isEmpty || downloader.entries.contains(where: \.failed)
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
        // It is shown below, or folds away. Closing the library changes nothing about that.
        restoreInbox = false
        panel.isMovable = mode == .floating
        retractTask?.cancel()
        switch mode {
        case .floating:
            stopNotchMouseMonitors()
            if !panel.styleMask.contains(.titled) { panel.setWindowControls(true) }
            panel.hasShadow = true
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
            // The panel folds away, and with it what stops the sound.
            downloader.player.stopPreview()
            notchGeometry = NotchGeometry.current()
            panel.minSize = .zero
            panel.setWindowControls(false)
            // The panel draws its own once it has unfolded.
            panel.hasShadow = false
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
        panel.invalidateShadow()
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
