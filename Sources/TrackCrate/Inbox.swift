import SwiftUI
import AppKit

let trackAccent = Color(red: 0.28, green: 0.56, blue: 1.0)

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
                .preferredColorScheme(.dark)
            } else {
                Inbox(
                    lib: lib,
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
                            ForEach(Array([5, 10, 14, 8].enumerated()), id: \.offset) { idx, h in
                                Capsule()
                                    .fill(trackAccent.opacity(0.8 + Double(idx % 2) * 0.2))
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
                                    .fill(trackAccent)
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
                    HStack(spacing: 2) {
                        ForEach(Array([5, 10, 14, 8, 12, 6].enumerated()), id: \.offset) { idx, h in
                            Capsule()
                                .fill(trackAccent.opacity(0.75 + Double(idx % 3) * 0.12))
                                .frame(width: 2, height: CGFloat(h))
                        }
                    }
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
            .foregroundStyle(enabled ? Color.primary : Color.secondary)
            .glassEffect(
                enabled
                    ? .regular.tint(trackAccent.opacity(hover ? 0.34 : 0.22)).interactive()
                    : .regular,
                in: .capsule
            )
            .opacity(enabled ? 1 : 0.78)
        }
        .buttonStyle(.plain)
        .pointerStyle(enabled ? .link : .default)
        .disabled(!enabled)
        .onHover { hover = $0 }
    }
}

struct Inbox: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var settings: AppSettings
    let isNotchMode: Bool
    var notchHeight: CGFloat = 32
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void
    @EnvironmentObject private var wm: WindowManager
    @FocusState private var focused: Bool
    @State private var editingLink = false

    private var bv: String? { Bili.id(lib.note.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var canSubmit: Bool {
        !lib.testing && !lib.working && !lib.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (lib.playlist.isEmpty || (!lib.selected.isEmpty && lib.selected.count <= settings.maxBatchSize)) && (lib.tools.missing.isEmpty || (lib.isPlaylist && lib.playlist.isEmpty))
    }

    var body: some View {
        let hasDrawer = !lib.choices.isEmpty || (!lib.playlist.isEmpty && !lib.working) || !lib.entries.isEmpty
        let content = VStack(spacing: 0) {
            header
            editor
                .padding(.leading, 22)
                .padding(.trailing, 20)
                .padding(.top, 2)
                .padding(.bottom, 3)
            if !lib.status.isEmpty || !lib.tools.missing.isEmpty || hasDrawer {
                if lib.entries.count == 1 && lib.entries[0].failed && lib.choices.isEmpty && lib.playlist.isEmpty && !lib.working {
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
                query: lib.playlist.isEmpty ? lib.note : "",
                openFolder: lib.reveal
            )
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
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
        }
        .alert("没能存进曲库", isPresented: Binding(get: { !lib.collectionError.isEmpty }, set: { if !$0 { lib.collectionError = "" } })) {
            Button("好") { lib.collectionError = "" }
        } message: { Text(lib.collectionError) }
        .onAppear { focused = !lib.working }
        .onExitCommand(perform: wm.localTracksExpanded ? { wm.localTracksExpanded = false } : nil)
        .onChange(of: lib.working) { _, busy in
            if busy { editingLink = false }
            focused = !busy && lib.playlist.isEmpty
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
            HStack(spacing: 10) {
                HStack(spacing: 2.5) {
                    ForEach(Array([6, 13, 19, 10, 16, 8].enumerated()), id: \.offset) { idx, h in
                        Capsule()
                            .fill(trackAccent.opacity(0.65 + Double(idx % 3) * 0.14))
                            .frame(width: 2.5, height: CGFloat(h))
                    }
                }
                .accessibilityHidden(true)

                HStack(spacing: 0) {
                    Text("Track")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text("Crate")
                        .font(.system(size: 15, weight: .regular, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .allowsHitTesting(false)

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
                GhostIconButton(
                    symbol: isNotchMode ? "chevron.up.circle" : "xmark.circle",
                    help: isNotchMode ? "收起到顶部" : "隐藏窗口",
                    action: onDismiss
                )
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
            if !lib.playlist.isEmpty {
                GhostButton("编辑原文", symbol: "pencil") {
                    lib.playlist = []
                    lib.selected = []
                    lib.status = ""
                    editingLink = true
                }
                Spacer()
            } else if let bv, !lib.note.contains("\n"), !editingLink {
                Button { editingLink = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(trackAccent)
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
                                .foregroundStyle(.tertiary)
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
                        .font(.system(size: 16, weight: .regular))
                        .lineSpacing(4)
                        .disabled(lib.working)
                        .accessibilityLabel("音乐描述、链接或歌单")
                    if lib.note.isEmpty {
                        Text(wm.localTracksExpanded ? "输入歌名、歌手、来源或标签，在曲库里找…" : "粘贴视频链接、歌单，或直接描述想找的歌…")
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
                GhostIconButton(symbol: "xmark.circle.fill", help: "清空", size: 12) {
                    lib.note = ""
                    focused = true
                }
            }
        }
        .disabled(lib.working)
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            if lib.working && lib.choices.isEmpty {
                ProgressView().controlSize(.small)
            }
            if !lib.tools.missing.isEmpty && lib.status.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.orange)
                Text("下载需要 " + lib.tools.missing.joined(separator: "、"))
                    .foregroundStyle(.orange)
            } else if !lib.status.isEmpty {
                Text(lib.choices.isEmpty ? lib.status : (lib.matchProblem.isEmpty ? "选择音源 · " : "选择音源（未经 Agent 核对） · ") + lib.candidateTitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(lib.status)
            }
            Spacer()
            if lib.working && lib.total > 1 {
                Text("\(lib.current) / \(lib.total)")
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            if !lib.playlist.isEmpty && !lib.working {
                Text("\(lib.selected.count) / \(min(settings.maxBatchSize, lib.playlist.count))").monospacedDigit().foregroundStyle(.secondary)
                let cap = settings.maxBatchSize
                GhostButton(lib.selected.isEmpty ? (lib.playlist.count > cap ? "选择前 \(cap) 首" : "全选") : "取消全选") {
                    lib.selected = lib.selected.isEmpty ? Set(lib.playlist.indices.prefix(cap)) : []
                }
            }
            if !lib.choices.isEmpty {
                GhostButton("跳过") { lib.select(nil) }
            }
            if !lib.working && lib.playlist.isEmpty && !lib.status.isEmpty {
                GhostButton("关闭") {
                    lib.entries = []
                    lib.status = ""
                    focused = true
                }
            }
        }
        .font(.system(size: 12))
    }

    @ViewBuilder
    private var results: some View {
        if !lib.choices.isEmpty {
            VStack(spacing: 4) {
                ForEach(Array(lib.choices.enumerated()), id: \.element.id) { index, song in
                    CandidateRow(song: song, recommended: index == 0, bookmark: {
                        lib.bookmarkChoice(song)
                    }, choose: {
                        lib.select(song)
                    })
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 2)
        } else if !lib.playlist.isEmpty && !lib.working {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(lib.playlist.indices, id: \.self) { index in
                        PlaylistRow(line: lib.playlist[index], selected: lib.selected.contains(index)) {
                            if lib.selected.contains(index) {
                                lib.selected.remove(index)
                            } else if lib.selected.count < settings.maxBatchSize {
                                lib.selected.insert(index)
                            }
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

    @ViewBuilder
    private var collectAction: some View {
        let input = lib.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !lib.playlist.isEmpty || lib.isPlaylist || Discovery.from(input) != nil {
            GhostButton("只记下", symbol: "plus") { lib.bookmarkInput() }
            .keyboardShortcut("d", modifiers: .command)
            .help("记进曲库，标为未下载 (⌘D)")
            .disabled(!lib.playlist.isEmpty && lib.selected.isEmpty)
        }
    }

    @ViewBuilder
    private var videoActions: some View {
        if bv != nil {
            Menu {
                Button("画面识别") { lib.submit(frames: true) }
                Button("保存原音轨") { lib.submit(original: true) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 28)
            .accessibilityLabel("视频操作")
            .help("画面识别与原音轨")
            .disabled(lib.testing || !lib.tools.missing.isEmpty)
        }
    }

    private var footerActions: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(lib.tools.backends, id: \.self) { name in
                    Button(labels[name] ?? name) {
                        lib.backend = name
                        lib.check = ""
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Text(labels[lib.backend] ?? "选择订阅")
                        .font(.system(size: 12.5))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .frame(height: 28)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .pointerStyle(lib.testing || lib.working || lib.tools.backends.isEmpty ? .default : .link)
            .disabled(lib.testing || lib.working || lib.tools.backends.isEmpty)

            Spacer()

            if lib.working {
                GhostButton(lib.stopAfterCurrent ? "正在停止…" : "停止任务", symbol: "stop.circle.fill") {
                    lib.stop()
                }
                .disabled(lib.stopAfterCurrent)
            } else {
                GhostIconButton(symbol: "sparkle.magnifyingglass", help: "智能找歌 (⌘J)", size: 15) { wm.openFinder() }
                    .keyboardShortcut("j", modifiers: .command)
                collectAction
                videoActions
                WhisperActionButton(title: lib.action, shortcutHint: "⌘↩", enabled: canSubmit) {
                    lib.submit()
                }
                .keyboardShortcut(.return, modifiers: .command)
            }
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
                        .foregroundStyle(trackAccent)
                        .frame(width: 18)
                } else {
                    Circle()
                        .fill(Color.secondary.opacity(hover ? 0.5 : 0.25))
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
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .contentShape(Rectangle())
            .background(
                Color.primary.opacity(hover ? 0.065 : selected ? 0.035 : 0),
                in: .rect(cornerRadius: 10)
            )
        }
        .buttonStyle(.plain)
        .pointerStyle(isEnabled ? .link : .default)
        .onHover { hover = $0 && isEnabled }
        .help(isEnabled ? line : "已达到单批上限，请先取消其他曲目")
    }
}

private struct CandidateRow: View {
    let song: Song
    let recommended: Bool
    let bookmark: () -> Void
    let choose: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: Engine.valid(song.id) ? URL(string: "https://i.ytimg.com/vi/" + song.id + "/mqdefault.jpg") : nil) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "music.note")
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 84, height: 48)
            .background(Color.primary.opacity(0.06))
            .clipShape(.rect(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(1)
                    .help(song.title)
                Text(song.channel + (recommended ? " · 推荐" : ""))
                    .foregroundStyle(.secondary)
                    .font(.system(size: 11.5))
                    .lineLimit(1)
            }

            Spacer()

            Link(destination: URL(string: youtube + song.id)!) {
                HStack(spacing: 3) {
                    Text("试听")
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                }
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("在 YouTube 试听")

            GhostIconButton(symbol: "plus", help: "只记下，不下载", size: 14, action: bookmark)

            Button(action: choose) {
                Text("下载")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .frame(width: 54, height: 30)
                    .background(trackAccent.opacity(0.24), in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .accessibilityLabel("下载 " + song.title)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .background(hover ? Color.primary.opacity(0.055) : .clear, in: .rect(cornerRadius: 14))
        .onHover { hover = $0 }
    }
}

private struct ErrorBanner: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.orange)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary.opacity(0.9))
                .lineLimit(2)
                .textSelection(.enabled)
                .help(text)
            Spacer(minLength: 6)
            GhostIconButton(symbol: "xmark", help: "关闭提示", size: 11.5) {
                onDismiss()
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.11), in: .rect(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.orange.opacity(0.24), lineWidth: 0.5)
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
                .foregroundStyle(entry.failed ? Color.orange : Color.mint)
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
        .background(hover ? Color.primary.opacity(0.05) : .clear, in: .rect(cornerRadius: 10))
        .onHover { hover = $0 }
    }
}
