import SwiftUI
import AppKit

struct MainPanelRoot: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var settings: AppSettings
    @ObservedObject var wm: WindowManager

    var body: some View {
        Group {
            if settings.windowMode == .notch {
                NotchContainer(
                    lib: lib,
                    settings: settings,
                    geo: wm.notchGeometry,
                    expanded: wm.notchExpanded,
                    onOpenSettings: { wm.openSettings() },
                    onDismiss: { wm.hideMainWindow() },
                    onHoverChanged: { wm.handleNotchHover($0) },
                    onTapCollapsed: { wm.showMainWindow() }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .themed()
                .preferredColorScheme(.dark)
            } else {
                Inbox(
                    lib: lib,
                    player: lib.player,
                    settings: settings,
                    isNotchMode: false,
                    notchHeight: wm.notchGeometry.notchHeight,
                    onOpenSettings: { wm.openSettings() },
                    onDismiss: { wm.hideMainWindow() }
                )
            }
        }
        .environmentObject(wm)
    }
}

private struct NotchContainer: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var settings: AppSettings
    let geo: NotchGeometry
    let expanded: Bool
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void
    let onHoverChanged: (Bool) -> Void
    let onTapCollapsed: () -> Void

    private var collapsedWidth: CGFloat {
        geo.hasNotch ? (lib.working ? geo.notchWidth + 68 : geo.notchWidth) : 184
    }

    var body: some View {
        let shape = NotchShape(
            topCornerRadius: expanded ? 16 : 6,
            bottomCornerRadius: expanded ? 24 : 12
        )
        ZStack(alignment: .top) {
            if expanded {
                Inbox(
                    lib: lib,
                    player: lib.player,
                    settings: settings,
                    isNotchMode: true,
                    notchHeight: geo.notchHeight,
                    onOpenSettings: onOpenSettings,
                    onDismiss: onDismiss
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else {
                NotchCollapsedContent(lib: lib, geo: geo, width: collapsedWidth, onTap: onTapCollapsed)
                    .transition(.opacity)
            }
        }
        .frame(width: expanded ? 644 : collapsedWidth, alignment: .top)
        .frame(minHeight: geo.notchHeight, alignment: .top)
        .background(Color.black, in: shape)
        .clipShape(shape)
        .overlay(shape.stroke(Color.white.opacity(expanded ? 0.09 : 0), lineWidth: 0.5).allowsHitTesting(false))
        .shadow(color: Color.black.opacity(expanded ? 0.48 : 0), radius: expanded ? 22 : 0, x: 0, y: 10)
        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: expanded)
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: lib.working)
        .onHover { hovering in
            onHoverChanged(hovering)
        }
    }
}

private struct NotchCollapsedContent: View {
    @ObservedObject var lib: Downloader
    let geo: NotchGeometry
    let width: CGFloat
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            if geo.hasNotch {
                if lib.working {
                    HStack(spacing: 0) {
                        HStack(spacing: 2) {
                            ForEach(Array(zip([5, 10, 14, 8], [Color.pastelRed, .pastelYellow, .pastelGreen, .pastelCyan]).enumerated()), id: \.offset) { _, bar in
                                let (h, color) = bar
                                Capsule()
                                    .fill(color)
                                    .frame(width: 2, height: CGFloat(h))
                            }
                        }
                        .frame(width: 26)

                        Spacer(minLength: geo.notchWidth)

                        Group {
                            if lib.total > 1 {
                                Text("\(lib.current)/\(lib.total)")
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)
                            } else {
                                Circle()
                                    .fill(Color.pastelOrange)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .frame(width: 26)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: width, height: geo.notchHeight)
                } else {
                    Color.clear
                        .frame(width: width, height: geo.notchHeight)
                }
            } else {
                HStack(spacing: 8) {
                    BrandIcon(size: 22)
                    if lib.working {
                        Text(lib.total > 1 ? "\(lib.current)/\(lib.total)" : "处理中…")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white)
                    } else {
                        Text("TrackCrate")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                }
                .frame(width: width, height: geo.notchHeight)
            }
        }
        .buttonStyle(.plain)
    }
}

struct GhostButton: View {
    let title: String
    var symbol: String? = nil
    var expanded: Bool?
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false

    init(_ title: String, symbol: String? = nil, expanded: Bool? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.expanded = expanded
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .regular))
                if let expanded {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: expanded)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 28)
            .foregroundStyle(hover ? .primary : .secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(isEnabled ? .link : .default)
        .onHover { hover = $0 }
    }
}

struct GhostIconButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 15
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .frame(width: 28, height: 28)
                .foregroundStyle(hover ? .primary : .secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(isEnabled ? .link : .default)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hover = $0 }
    }
}

private struct BrandIcon: View {
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Use the bundled artwork before macOS adds highlights to the icon tile.
        let artwork = Image(nsImage: NSImage(named: "TrackCrate") ?? NSApp.applicationIconImage)
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .scaleEffect(1.7)
            .clipped()

        // Drop the blackboard while keeping the soft edges of the chalk strokes.
        artwork
            .mask {
                artwork.saturation(0).brightness(0.25).contrast(3).luminanceToAlpha()
            }
            .shadow(color: scheme == .light ? .black.opacity(0.38) : .clear, radius: 0.55)
            .accessibilityHidden(true)
    }
}

/// The name at the left end of a panel. Presses fall through to the drag area behind it.
struct Brand: View {
    var body: some View {
        HStack(spacing: 10) {
            BrandIcon(size: 28)

            HStack(spacing: 0) {
                Text("Track")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text("Crate")
                    .font(.system(size: 15, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The filled buttons of the library window, like 下载 in the floating panel.
struct PanelButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, prominent: prominent) }

    private struct Face: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var size
        @State private var hover = false

        var body: some View {
            let filled = prominent && isEnabled
            configuration.label
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(filled ? Color.onInk : isEnabled ? .ink : .inkSecondary)
                .padding(.horizontal, size == .small ? 11 : 14)
                .frame(height: size == .small ? 26 : 30)
                .background(Color.ink.opacity(filled ? (hover ? 0.9 : 1) : hover && isEnabled ? 0.12 : 0.07), in: .capsule)
                .contentShape(.capsule)
                .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.6)
                .pointerStyle(isEnabled ? .link : .default)
                .onHover { hover = $0 }
        }
    }
}

extension View {
    /// A one-line text field without the system's frame.
    func panelField() -> some View {
        textFieldStyle(.plain).padding(.horizontal, 11).frame(height: 30)
            .background(Color.ink.opacity(0.05), in: .rect(cornerRadius: 10))
    }
}

/// A text field whose prompt can't be taken for text. On the panel's glass the system draws prompts as bright as text.
struct PromptField: View {
    let prompt: String
    @Binding var text: String
    var axis = Axis.horizontal
    @State private var composing = false

    var body: some View {
        TextField("", text: $text, axis: axis)
            .textFieldStyle(.plain)
            .background { CompositionReader(composing: $composing) }
            .background(alignment: .topLeading) {
                if text.isEmpty && !composing { Text(prompt).foregroundStyle(.inkMuted).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .accessibilityLabel(prompt)
    }
}

/// Background for a text field that says whether an input method is composing in it.
/// The field's binding stays empty until that text is committed, so a prompt would be drawn under it.
struct CompositionReader: NSViewRepresentable {
    @Binding var composing: Bool

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ reader: Reader, context: Context) {
        reader.changed = { if composing != $0 { composing = $0 } }
    }

    final class Reader: NSView {
        var changed: (Bool) -> Void = { _ in }

        override init(frame: NSRect) {
            super.init(frame: frame)
            // Unlike a change of the text, this is sent for every key while composing.
            NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged),
                                                   name: NSTextView.didChangeSelectionNotification, object: nil)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        @objc private func selectionChanged(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView, let window, editor.window === window else { return }
            let place = editor.convert(editor.visibleRect, to: self)
            guard bounds.contains(NSPoint(x: place.midX, y: place.midY)) else { return }
            // Text that is deleted again still counts as marked while this is sent.
            changed(editor.hasMarkedText() && !editor.string.isEmpty)
        }
    }
}

/// Closes a panel, a list or a notice. It is at the right end of what it closes.
struct CloseButton: View {
    let help: String
    let action: () -> Void

    var body: some View { GhostIconButton(symbol: "xmark.circle", help: help, action: action).imageScale(.small) }
}

/// Empties a text field.
struct ClearButton: View {
    let help: String
    let action: () -> Void

    var body: some View { GhostIconButton(symbol: "xmark.circle.fill", help: help, size: 12, action: action) }
}

struct WhisperActionButton: View {
    let title: String
    var shortcutHint: String? = nil
    var enabled: Bool = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                if let shortcutHint {
                    Text(shortcutHint)
                        .font(.system(size: 11, design: .monospaced))
                        .opacity(0.65)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            .contentShape(Rectangle())
            .foregroundStyle(enabled ? Color.onInk : .inkSecondary)
            .background(Color.ink.opacity(!enabled ? 0.07 : hover ? 0.9 : 1), in: .capsule)
        }
        .buttonStyle(.plain)
        .pointerStyle(enabled ? .link : .default)
        .disabled(!enabled)
        .onHover { hover = $0 }
    }
}

struct Inbox: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var player: Player
    @ObservedObject var settings: AppSettings
    let isNotchMode: Bool
    var notchHeight: CGFloat = 32
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void
    @EnvironmentObject private var wm: WindowManager
    @FocusState private var focused: Bool
    @State private var editingLink = false
    @State private var composing = false

    private var bv: String? { Bili.id(lib.note.trimmingCharacters(in: .whitespacesAndNewlines)) }
    /// Songs to tick are on screen, instead of the text they came from.
    private var listing: Bool { !lib.playlist.isEmpty || lib.isBatch }
    private var canSubmit: Bool {
        guard !lib.testing, !lib.working, !lib.reading, lib.isReady else { return false }
        if listing { return lib.tools.missing.isEmpty && !lib.selected.isEmpty && lib.selected.count <= settings.maxBatchSize }
        // A playlist can be read and noted without them.
        return lib.tools.missing.isEmpty || lib.isPlaylist && !lib.hasClues && lib.options.references.isEmpty
    }

    var body: some View {
        let hasDrawer = !lib.results.isEmpty || (!lib.playlist.isEmpty && !lib.working) || !lib.entries.isEmpty
        let content = VStack(spacing: 0) {
            header
            editor
                .padding(.leading, 22)
                .padding(.trailing, 20)
                .padding(.top, 2)
                .padding(.bottom, 3)
            if let target = lib.target {
                TargetChip(target: target) { lib.dropTarget() }
                    .disabled(lib.working)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 5)
            }
            if wm.optionsExpanded && !listing {
                OptionsView(lib: lib, library: lib.collection)
                    .padding(.horizontal, 22)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
            }
            if !lib.status.isEmpty || !lib.tools.missing.isEmpty || hasDrawer {
                if lib.entries.count == 1 && lib.entries[0].failed && lib.results.isEmpty && lib.playlist.isEmpty && !lib.working {
                    ErrorBanner(text: lib.entries[0].text) {
                        lib.entries = []
                        lib.status = ""
                        focused = true
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 2)
                } else {
                    statusRow
                        .padding(.horizontal, 22)
                        .padding(.bottom, hasDrawer ? 3 : 0)
                    results
                }
            }
            footerActions
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 12)
            SongList(
                library: lib.collection,
                expanded: wm.localTracksExpanded,
                maxRows: hasDrawer ? 3 : 5,
                query: listing || !wm.localTracksExpanded ? "" : lib.note,
                busy: lib.working || lib.testing || !lib.tools.missing.isEmpty,
                download: lib.fetch,
                similar: { song in
                    lib.similar(to: song)
                    wm.localTracksExpanded = false
                    wm.optionsExpanded = true
                },
                play: lib.play,
                openFolder: lib.reveal,
                player: player
            )
            if player.tune != nil || player.error != nil {
                PlayerBar(player: player).padding(.leading, 20).padding(.trailing, 16)
            }
        }
        .padding(.horizontal, isNotchMode ? 12 : 0)
        .frame(
            minWidth: isNotchMode ? 644 : 480,
            maxWidth: isNotchMode ? 644 : 960,
            alignment: .top
        )
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            wm.fitContent(height: height, notch: isNotchMode)
        }

        Group {
            if isNotchMode {
                content
            } else {
                content
                    .panelGlass(depth: settings.depth)
            }
        }
        .alert("操作没有完成", isPresented: Binding(get: { !lib.collectionError.isEmpty }, set: { if !$0 { lib.collectionError = "" } })) {
            Button("好") { lib.collectionError = "" }
        } message: { Text(lib.collectionError) }
        .onAppear { focused = !lib.working }
        .onExitCommand(perform: wm.localTracksExpanded ? { wm.localTracksExpanded = false } : nil)
        .onChange(of: lib.working) { _, busy in
            if busy { editingLink = false }
            focused = !busy && !listing
        }
        .onChange(of: lib.note) { _, note in
            if note.isEmpty { editingLink = false }
        }
        .onChange(of: settings.maxBatchSize) { _, cap in
            if lib.selected.count > cap { lib.selected = Set(lib.selected.sorted().prefix(cap)) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Brand()

            Spacer(minLength: 0)

            HStack(spacing: 2) {
                GhostButton("歌曲", expanded: wm.localTracksExpanded) {
                    wm.localTracksExpanded.toggle()
                }
                .fixedSize()
                .keyboardShortcut("l", modifiers: .command)
                .help((wm.localTracksExpanded ? "收起歌曲" : "查看曲库里的歌曲") + " (⌘L)")
                .accessibilityValue(wm.localTracksExpanded ? "已展开" : "已收起")
                CatalogMenu(library: lib.collection, busy: lib.working) { wm.openCollection() }

                GhostIconButton(symbol: "gearshape", help: "设置 (⌘,)", action: onOpenSettings)
                if isNotchMode {
                    GhostIconButton(symbol: "chevron.up.circle", help: "收起到顶部", action: onDismiss)
                } else {
                    CloseButton(help: "隐藏窗口", action: onDismiss)
                }
            }
            .imageScale(.small)
        }
        .padding(.horizontal, 20)
        .padding(.top, isNotchMode ? notchHeight + 6 : 16)
        .padding(.bottom, 8)
        .background { if !isNotchMode { WindowDragArea() } }
    }

    private var editor: some View {
        HStack(alignment: .top, spacing: 10) {
            if listing {
                GhostButton("编辑原文", symbol: "pencil") {
                    lib.clear()
                    editingLink = true
                }
                Spacer()
            } else if let bv, !lib.note.contains("\n"), !editingLink {
                Button { editingLink = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Site.bilibili.color)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("哔哩哔哩视频")
                                    .font(.system(size: 15, weight: .medium))
                                Text(bv)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Text(lib.note)
                                .font(.system(size: 12))
                                .foregroundStyle(.inkMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerStyle(lib.working ? .default : .link)
                .help("编辑链接")
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $lib.note)
                        .focused($focused)
                        .onAppear { focused = !lib.working }
                        .scrollContentBackground(.hidden)
                        .tint(Color.ink)
                        .font(.system(size: 16, weight: .regular))
                        .lineSpacing(4)
                        .disabled(lib.working)
                        .accessibilityLabel("音乐描述、链接或歌单")
                        .background { CompositionReader(composing: $composing) }
                    if lib.note.isEmpty && !composing {
                        Text(wm.localTracksExpanded ? "输入歌名、歌手、来源或标签，在曲库里找…"
                             : lib.options.references.isEmpty ? "输入歌名、描述，或粘贴链接、歌单…" : "可以补充想要的感觉，例如更安静一点…")
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 5)
                            .padding(.top, 1)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: lib.note.contains("\n") ? 94 : (lib.note.count > 44 ? 52 : 30))
            }

            if !lib.note.isEmpty {
                ClearButton(help: "清空") {
                    lib.note = ""
                    lib.forget()
                    focused = true
                }
            }
        }
        .disabled(lib.working)
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            if lib.working {
                ProgressView().controlSize(.small)
            }
            if !lib.tools.missing.isEmpty && lib.status.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.warning)
                Text("搜索和下载需要 " + lib.tools.missing.joined(separator: "、"))
                    .foregroundStyle(.warning)
            } else if !lib.status.isEmpty {
                Text(lib.status)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(lib.status)
            }
            Spacer()
            DownloadQueueMenu(lib: lib)
            if lib.working && lib.total > 1 {
                Text("\(lib.current) / \(lib.total)")
                    .monospacedDigit()
                    .foregroundStyle(.inkMuted)
            }
            if listing && !lib.working {
                let cap = settings.maxBatchSize
                let choices = lib.isBatch ? lib.results.indices.filter { lib.results[$0].pick != nil } : Array(lib.playlist.indices)
                if !lib.choosesOne {
                    Text("\(lib.selected.count) / \(min(cap, choices.count))").monospacedDigit().foregroundStyle(.secondary)
                    GhostButton(lib.selected.isEmpty ? (choices.count > cap ? "选择前 \(cap) 首" : "全选") : "取消全选") {
                        lib.selected = lib.selected.isEmpty ? Set(choices.prefix(cap)) : []
                    }
                }
            }
            if !lib.working && !listing && lib.results.count == 1 && !lib.results[0].songs.isEmpty && !lib.results[0].recommended && !lib.backend.isEmpty {
                GhostButton("请 \(lib.agentName) 推荐", symbol: "sparkles") { lib.recommend() }
                    .fixedSize()
                    .help("把这些候选交给 Agent 比较，发送前会先让你确认")
            }
            if !lib.working && !listing && !lib.status.isEmpty {
                CloseButton(help: "关闭结果") {
                    lib.clear()
                    focused = true
                }
                .padding(.trailing, -2)
            }
        }
        .font(.system(size: 12))
    }

    @ViewBuilder
    private var results: some View {
        if lib.isBatch {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(lib.results.enumerated()), id: \.element.id) { index, result in
                        BatchRow(result: result, selected: lib.selected.contains(index),
                                 full: lib.selected.count >= settings.maxBatchSize, state: state(result.picked),
                                 sound: result.picked.map(lib.sound) ?? .idle, listen: lib.listen) {
                            lib.toggle(index)
                        } choose: {
                            lib.choose($0, at: index)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(310, CGFloat(lib.results.count) * 46 - 2))
            .disabled(lib.working)
            .padding(.horizontal, 14)
            .padding(.bottom, 2)
        } else if let result = lib.results.first {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(result.songs.enumerated()), id: \.element.id) { index, song in
                        CandidateRow(song: song, recommended: index == 0 && result.recommended, state: state(song), busy: lib.working, missing: lib.tools.missing(for: song.site),
                                     saved: lib.collection.contains(song.link), sound: lib.sound(song), listen: { lib.listen(song) }) {
                            lib.keep(song)
                        } choose: {
                            lib.download(song)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            // Half a row shows that there is more.
            .frame(height: max(0, min(275, CGFloat(result.songs.count) * 62 - 4)))
            .padding(.horizontal, 16)
            .padding(.bottom, 2)
            if let search = lib.webSearch { webRow(search) }
        } else if !lib.playlist.isEmpty && !lib.working {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(lib.playlist.indices, id: \.self) { index in
                        PlaylistRow(line: lib.playlist[index], selected: lib.selected.contains(index)) {
                            lib.toggle(index)
                        }
                        .disabled(!lib.selected.contains(index) && lib.selected.count >= settings.maxBatchSize)
                    }
                }
            }
            .frame(height: min(264, CGFloat(lib.playlist.count) * 38 - 2))
            .padding(.horizontal, 14)
            .padding(.bottom, 2)
        } else if lib.entries.count == 1 {
            DownloadResultRow(entry: lib.entries[0])
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.bottom, 2)
        } else if !lib.entries.isEmpty {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(lib.entries) { entry in
                        DownloadResultRow(entry: entry)
                    }
                }
            }
            .frame(height: min(240, CGFloat(lib.entries.count) * 44 - 2))
            .padding(.horizontal, 16)
            .padding(.bottom, 2)
        }
    }

    private func state(_ song: Song?) -> SongState {
        guard let song else { return .idle }
        if lib.active == song.id { return .downloading }
        if let reason = lib.failures[song.id] { return .failed(reason) }
        return lib.collection.download(of: song.link).map(SongState.downloaded) ?? .idle
    }

    /// Links and playlists can be noted as they are. A typed name first needs a version, see its "+".
    @ViewBuilder
    private func webRow(_ search: Downloader.WebSearch) -> some View {
        let names = search.sites.map(\.name).joined(separator: "、")
        HStack(spacing: 8) {
            switch search.state {
            case .searching:
                ProgressView().controlSize(.small)
                Text("\(lib.agentName) 正在搜\(names)，要十几秒")
                Spacer(minLength: 0)
                GhostButton("停止") { lib.giveUpWebSearch() }
            case .found(let count):
                Text(count == 0 ? "\(names)没有搜到这首歌" : "\(names)又找到 \(count) 个版本，排在后面")
                Spacer(minLength: 0)
            case .failed(let reason):
                Text("\(names)：\(reason)").foregroundStyle(.warning).lineLimit(1).truncationMode(.tail).help(reason)
                Spacer(minLength: 0)
                GhostButton("再试") { lib.searchWeb() }.disabled(lib.working)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .frame(height: 28)
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private var keepAction: some View {
        if listing || !lib.isPlaylistLink && (lib.isPlaylist || Discovery.from(lib.note) != nil) {
            GhostButton("只记下", symbol: "plus") { lib.keepInput() }
                .keyboardShortcut("d", modifiers: .command)
                .help("记进曲库，标为未下载 (⌘D)")
                .disabled(listing && lib.selected.isEmpty)
        }
    }

    @ViewBuilder
    private var videoActions: some View {
        if bv != nil {
            Menu {
                Button("画面识别") { lib.readPlaylist(frames: true) }
                Button("下载原音轨") { lib.downloadVideo() }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).tint(Color.inkSecondary)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 28)
            .accessibilityLabel("视频操作")
            .help("画面识别与原音轨")
            .disabled(lib.testing || !lib.tools.missing(for: .bilibili).isEmpty)
        }
    }

    private var footerActions: some View {
        HStack(spacing: 6) {
            Menu {
                AgentMenuItems(lib: lib)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.agent)
                    Text(lib.agentTitle)
                        .lineLimit(1).truncationMode(.tail).frame(maxWidth: 155)
                        .font(.system(size: 12.5))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            // The borderless style would draw the symbol in the color of the text.
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .fixedSize()
            .pointerStyle(lib.testing || lib.working ? .default : .link)
            .disabled(lib.testing || lib.working)

            if listing && !lib.choosesOne {
                DestinationMenu(lib: lib, library: lib.collection).disabled(lib.working)
            }
            if !listing {
                let count = lib.options.count(video: lib.hasVideo)
                GhostButton(count > 0 && !wm.optionsExpanded ? "更多条件 · \(count)" : "更多条件", expanded: wm.optionsExpanded) {
                    wm.optionsExpanded.toggle()
                }
                .fixedSize()
                .keyboardShortcut("j", modifiers: .command)
                .help((wm.optionsExpanded ? "收起条件" : "选版本、按参考曲或线索找歌") + " (⌘J)")
                .accessibilityValue(wm.optionsExpanded ? "已展开" : "已收起")
            }

            Spacer()

            if lib.working {
                GhostButton(lib.stopping ? "正在停止…" : "停止任务", symbol: "stop.circle.fill") {
                    lib.stop()
                }
                .disabled(lib.stopping)
            } else {
                keepAction
                videoActions
                WhisperActionButton(title: lib.action, shortcutHint: "⌘↩", enabled: canSubmit) {
                    lib.submit()
                }
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }
}

/// Which song of the catalog the search is for.
private struct TargetChip: View {
    let target: Downloader.Target
    let drop: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: drop) {
                HStack(spacing: 5) {
                    Text(target.replacing ? "给「\(target.title)」换版本" : "给「\(target.title)」找音源").lineLimit(1).truncationMode(.middle)
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
            }
            .buttonStyle(ChipStyle(selected: true))
            .help("选中的版本会存进这首歌。点一下取消，之后搜到的会存成新歌")
            .accessibilityLabel("不再给「\(target.title)」找")
            Spacer(minLength: 0)
        }
    }
}

private struct PlaylistRow: View {
    let line: String
    let selected: Bool
    let toggle: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hover = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 11) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.pastelGreen)
                        .frame(width: 18)
                } else {
                    Circle()
                        .fill(Color.inkSecondary.opacity(hover ? 0.5 : 0.25))
                        .frame(width: 7, height: 7)
                        .frame(width: 18)
                }
                Text(Bili.query(line))
                    .font(.system(size: 13.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                Spacer()
                Text(line.matches(of: /\d{1,3}:\d\d/).map { String($0.output) }.joined(separator: " · "))
                    .monospacedDigit()
                    .font(.system(size: 11.5))
                    .foregroundStyle(.inkMuted)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .contentShape(Rectangle())
            .background(
                Color.ink.opacity(hover ? 0.065 : selected ? 0.035 : 0),
                in: .rect(cornerRadius: 10)
            )
        }
        .buttonStyle(.plain)
        .pointerStyle(isEnabled ? .link : .default)
        .onHover { hover = $0 && isEnabled }
        .help(isEnabled ? line : "已达到单批上限，请先取消其他曲目")
    }
}

/// What has happened to a version on this Mac.
private enum SongState: Equatable {
    case idle, downloading, downloaded(URL), failed(String)
}

private extension Song {
    /// "B 站 · 陈奕迅 · 3:25". Most are on YouTube, so only the others say where they are.
    var summary: String {
        [site == .youtube ? "" : site.name, channel, duration.flatMap(LocalTrack.formatDuration) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// One song of a batch, with the version that will be downloaded.
private struct BatchRow: View {
    let result: SongResult
    let selected: Bool
    let full: Bool
    let state: SongState
    let sound: Player.State
    let listen: (Song) -> Void
    let toggle: () -> Void
    let choose: (Song) -> Void
    @State private var hover = false

    private var detail: (text: String, color: Color) {
        if case .failed(let reason) = state { return (reason, .warning) }
        if let song = result.picked { return (result.reason.isEmpty ? song.title + " · " + song.summary : result.reason, .secondary) }
        return (result.failure ?? "没有合适的版本，可以在右边另选", .warning)
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 11) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14, weight: selected ? .semibold : .regular, design: .rounded))
                        .foregroundStyle(selected ? Color.pastelGreen : Color.inkSecondary.opacity(hover ? 0.8 : 0.45))
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.query)
                            .font(.system(size: 13.5, weight: .medium))
                        Text(detail.text)
                            .font(.system(size: 11.5))
                            .foregroundStyle(detail.color)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(result.pick == nil || full && !selected)
            .help([result.reason, result.picked.map { $0.title + " · " + $0.summary } ?? detail.text].filter { !$0.isEmpty }.joined(separator: "\n"))
            .accessibilityValue(selected ? "已选" : "未选")

            switch state {
            case .downloading: ProgressView().controlSize(.small)
            case .downloaded: Text("已下载").font(.system(size: 11.5)).foregroundStyle(.secondary)
            default:
                if result.recommended && !result.certain {
                    Text("待确认").font(.system(size: 11.5)).foregroundStyle(.warning).help(result.title == nil ? "Agent 不确定这是不是你要的版本" : "搜到的视频标题里没有这首歌名，先试听一下")
                }
            }
            if let song = result.picked {
                ListenButton(sound: sound, title: song.title) { listen(song) }
                    .contextMenu { if let link = song.link { Button("在 \(song.site.name) 打开") { NSWorkspace.shared.open(link) } } }
            }
            if !result.songs.isEmpty {
                Menu {
                    ForEach(result.songs) { song in
                        Toggle(isOn: Binding(get: { song.id == result.pick }, set: { _ in choose(song) })) {
                            Text(song.title)
                            Text(song.summary)
                        }
                    }
                } label: {
                    Text("换版本").font(.system(size: 12))
                }
                .menuStyle(.borderlessButton).tint(Color.inkSecondary)
                .fixedSize()
                .foregroundStyle(.secondary)
                .accessibilityLabel("换版本 " + result.query)
            }
        }
        .padding(.horizontal, 12)
        .background(Color.ink.opacity(hover ? 0.065 : selected ? 0.035 : 0), in: .rect(cornerRadius: 10))
        .onHover { hover = $0 }
    }
}

/// One version of the song that was searched for.
private struct CandidateRow: View {
    let song: Song
    let recommended: Bool
    let state: SongState
    let busy: Bool
    /// Tools that a download needs and that aren't there.
    let missing: [String]
    let saved: Bool
    let sound: Player.State
    let listen: () -> Void
    let keep: () -> Void
    let choose: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            CoverButton(picture: song.picture ?? song.video.picture, width: 84, height: 48, radius: 10, state: sound, label: "试听", action: listen)

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .help(song.title)
                if case .failed(let reason) = state {
                    Text(reason).foregroundStyle(.warning).font(.system(size: 11.5)).help(reason)
                } else {
                    HStack(spacing: 6) {
                        Circle().fill(song.site.color).frame(width: 6, height: 6).accessibilityHidden(true)
                        if recommended { Text("推荐").foregroundStyle(.agent) }
                        Text(song.summary).foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11.5))
                }
            }
            .lineLimit(1)

            Spacer(minLength: 0)

            if let link = song.link {
                GhostIconButton(symbol: "arrow.up.right", help: "在 \(song.site.name) 打开", size: 11) { NSWorkspace.shared.open(link) }
                    .opacity(hover ? 1 : 0)
            }
            ListenButton(sound: sound, title: song.title, named: true, action: listen)

            if case .downloaded(let file) = state {
                Text("已下载").font(.system(size: 12.5)).foregroundStyle(.secondary)
                GhostIconButton(symbol: "folder", help: "在访达中显示", size: 13) {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }
            } else {
                GhostIconButton(symbol: saved ? "checkmark" : "plus", help: saved ? "已记进曲库" : "只记下，不下载", size: 14, action: keep)
                    .disabled(saved || busy)
                let busy = busy || !missing.isEmpty, filled = !busy && (recommended || sound != .idle)
                Button(action: choose) {
                    Group {
                        if state == .downloading {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("下载").font(.system(size: 12.5, weight: .medium))
                        }
                    }
                    .foregroundStyle(busy ? Color.inkSecondary : filled ? .onInk : .ink)
                    .frame(width: 54, height: 30)
                    .background(Color.ink.opacity(filled ? 1 : 0.07), in: Capsule())
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerStyle(busy ? .default : .link)
                .disabled(busy)
                .help(missing.isEmpty ? "下载" : "下载需要 " + missing.joined(separator: "、"))
                .accessibilityLabel("下载 " + song.title)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .background(Color.ink.opacity(sound != .idle ? 0.08 : hover ? 0.05 : 0), in: .rect(cornerRadius: 14))
        .onHover { hover = $0 }
    }
}

/// Plays a version here, before anything is downloaded.
private struct ListenButton: View {
    let sound: Player.State
    let title: String
    /// With a word next to the symbol.
    var named = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let on = sound == .playing || sound == .loading
        Button(action: action) {
            HStack(spacing: 5) {
                Group {
                    if sound == .loading { ProgressView().controlSize(.mini) }
                    else { Image(systemName: on ? "pause.fill" : "play.fill").font(.system(size: 10.5, weight: .semibold)) }
                }
                .frame(width: 12)
                if named { Text(on ? "暂停" : "试听").font(.system(size: 12.5)) }
            }
            .foregroundStyle(sound != .idle ? Color.playing : hover ? .ink : .inkSecondary)
            .padding(.horizontal, 7)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hover = $0 }
        .help(on ? "暂停" : "试听")
        .accessibilityLabel((on ? "暂停 " : "试听 ") + title)
    }
}

/// Which playlist the songs on screen go into as well.
private struct DestinationMenu: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var library: TrackCollection

    private var name: String? {
        switch lib.destination {
        case nil: nil
        case .new(let name): name
        case .playlist(let id): library.playlists.first { $0.id == id }?.name
        }
    }

    var body: some View {
        Menu {
            choice("不加入歌单", nil)
            Divider()
            ForEach(library.playlists) { choice($0.name, .playlist($0.id)) }
            if !library.playlists.isEmpty { Divider() }
            choice("新建「\(lib.suggestedName)」", .new(lib.suggestedName))
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "music.note.list").font(.system(size: 12, weight: .semibold))
                Text(name.map { "存进歌单 · " + $0 } ?? "存进歌单").font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
            }
            .foregroundStyle(name == nil ? Color.inkSecondary : Color.ink)
            .padding(.horizontal, 6)
            .frame(height: 28)
            .frame(maxWidth: 230, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .pointerStyle(.link)
        .help("下载或记下的歌同时放进一个歌单")
    }

    private func choice(_ title: String, _ value: Downloader.Destination?) -> some View {
        Toggle(title, isOn: Binding(get: { lib.destination == value }, set: { _ in lib.destination = value }))
    }
}

private struct ErrorBanner: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.warning)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary.opacity(0.9))
                .lineLimit(2)
                .textSelection(.enabled)
                .help(text)
            Spacer(minLength: 6)
            CloseButton(help: "关闭提示", action: onDismiss)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Color.warning.opacity(0.11), in: .rect(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.warning.opacity(0.24), lineWidth: 0.5)
        )
    }
}

private struct DownloadResultRow: View {
    let entry: Entry
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: entry.failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(entry.failed ? Color.warning : Color.pastelGreen)
            Text(entry.text)
                .font(.system(size: 13))
                .textSelection(.enabled)
                .lineLimit(entry.failed ? 2 : 1)
                .help(entry.text)
                .truncationMode(.middle)
            Spacer()
            if let url = entry.file {
                GhostIconButton(symbol: "folder.fill", help: "在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(hover ? Color.ink.opacity(0.05) : .clear, in: .rect(cornerRadius: 10))
        .onHover { hover = $0 }
    }
}

struct DownloadQueueMenu: View {
    @ObservedObject var lib: Downloader
    var body: some View {
        let jobs = lib.pendingDownloads
        if !jobs.isEmpty {
            Menu {
                ForEach(jobs) { job in
                    let action = job.state == .running ? "停止" : "取消排队"
                    Button("\(action) · \(job.title)") { try? lib.cancelDownload(job.id) }
                }
            } label: {
                Label("队列 \(jobs.count)", systemImage: "list.bullet")
            }
            .menuStyle(.borderlessButton).tint(Color.inkSecondary).fixedSize().controlSize(.small)
            .help("查看或取消来自 App 和 MCP 的下载")
        }
    }
}
