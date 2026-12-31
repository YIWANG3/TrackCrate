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
        .moves(Motion.content, with: expanded)
        .moves(with: lib.working)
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
                        Glyph(.waveform)
                            .frame(width: 26)

                        Spacer(minLength: geo.notchWidth)

                        Group {
                            if lib.total > 1 {
                                Text("\(lib.current)/\(lib.total)")
                                    .font(TrackFont.detail).monospacedDigit()
                                    .foregroundStyle(.white)
                            } else {
                                Circle()
                                    .fill(Color.ink)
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
                        Text(lib.total > 1 ? "\(lib.current)/\(lib.total)" : L("处理中…"))
                            .font(TrackFont.detail).monospacedDigit()
                            .foregroundStyle(.white)
                    } else {
                        Text("TrackCrate")
                            .font(TrackFont.detail)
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
    var symbol: CrateIcon? = nil
    var expanded: Bool?
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hover = false

    init(_ title: String, symbol: CrateIcon? = nil, expanded: Bool? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.expanded = expanded
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Glyph(symbol, size: 16)
                }
                Text(title)
                    .font(TrackFont.body)
                if let expanded {
                    Glyph(.expand, size: 12)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .moves(with: expanded)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .foregroundStyle(hover ? .primary : .secondary)
            .background(Color.ink.opacity(hover && isEnabled ? 0.06 : 0), in: .capsule)
            .contentShape(.capsule)
            .moves(Motion.hover, with: hover)
        }
        .buttonStyle(PressStyle())
        .pointerStyle(isEnabled ? .link : .default)
        .onHover { hover = $0 }
        .geometryGroup()
    }
}

/// Gives a little under the pointer.
struct PressStyle: ButtonStyle {
    var scale = 0.95

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduced ? scale : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .moves(Motion.press, with: configuration.isPressed)
    }
}

struct GhostIconButton: View {
    let symbol: CrateIcon
    let help: String
    var size: CGFloat = 14
    /// What the button shows is there now.
    var on = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Glyph(symbol, size: size + 3)
                .moves(Motion.fade, with: symbol)
                .frame(width: 28, height: 28)
                .foregroundStyle(hover || on ? .primary : .secondary)
                // An icon with a circle of its own doesn't get another one around it.
                .background(Color.ink.opacity(hover && isEnabled && !symbol.isRound ? 0.07 : 0), in: .circle)
                .contentShape(.circle)
                .moves(Motion.hover, with: hover)
                .moves(Motion.fade, with: on)
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .pointerStyle(isEnabled ? .link : .default)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
        .onHover { hover = $0 }
        // SwiftUI puts what a clicked button shows straight to its new place. Around the button, the place moves with the rest.
        .geometryGroup()
    }
}

struct BrandIcon: View {
    let size: CGFloat

    var body: some View {
        // The asset catalog switches the actual strokes with the window appearance.
        Image("BrandMark")
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct PanelButtonStyle: ButtonStyle {
    var prominent = false
    /// On a piece of glass of its own, for the controls that float over the content.
    var glass = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, prominent: prominent, glass: glass) }

    private struct Face: View {
        let configuration: Configuration
        let prominent: Bool
        let glass: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var size
        @State private var hover = false

        var body: some View {
            let filled = prominent && isEnabled
            configuration.label
                .font(TrackFont.emphasis)
                .lineLimit(1)
                .foregroundStyle(filled ? Color.onInk : isEnabled ? .ink : .inkSecondary)
                .padding(.horizontal, size == .small ? 9 : 12)
                .frame(height: size == .small ? 26 : 30)
                .background(Color.ink.opacity(filled ? (hover ? 0.88 : 1) : hover && isEnabled ? 0.07 : 0), in: .capsule)
                .contentShape(.capsule)
                .modifier(Pane(shown: glass && !filled))
                .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.96 : 1)
                .opacity(configuration.isPressed ? 0.8 : isEnabled ? 1 : 0.6)
                .moves(Motion.hover, with: hover)
                .moves(Motion.press, with: configuration.isPressed)
                .pointerStyle(isEnabled ? .link : .default)
                .onHover { hover = $0 }
        }
    }

    private struct Pane: ViewModifier {
        let shown: Bool
        @ViewBuilder func body(content: Content) -> some View { if shown { content.controlGlass() } else { content } }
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

struct Inbox: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var player: Player
    @ObservedObject var settings: AppSettings
    let isNotchMode: Bool
    var notchHeight: CGFloat = 32
    let onDismiss: () -> Void
    @EnvironmentObject private var wm: WindowManager
    @Environment(\.displayScale) private var displayScale
    @FocusState private var focused: Bool
    @State private var editingLink = false
    @State private var composing = false

    private var bv: String? { Bili.id(lib.note.trimmingCharacters(in: .whitespacesAndNewlines)) }
    /// Songs to tick are on screen, instead of the text they came from.
    private var listing: Bool { !lib.playlist.isEmpty || lib.isBatch }
    private var showsResults: Bool { !lib.results.isEmpty && !lib.folded }

    var body: some View {
        let hasDrawer = !lib.results.isEmpty || (!lib.playlist.isEmpty && !lib.working) || !lib.entries.isEmpty
        let content = VStack(spacing: 0) {
            header
            editor
                .padding(.leading, 15)
                .padding(.trailing, 16)
                .padding(.vertical, 6)
            // Every part follows its own height, and the panel their sum.
            Growing {
                VStack(spacing: 0) {
                    if !listing, let picture = lib.options.picture { imageChip(picture).transition(.opacity) }
                    if let target = lib.target {
                        TargetChip(target: target) { lib.dropTarget() }
                            .disabled(lib.working)
                            .padding(.horizontal, 22)
                            .padding(.bottom, 5)
                            .transition(.opacity)
                    }
                }
                .moves(Motion.fade, with: lib.options.picture == nil)
                .moves(Motion.fade, with: lib.target == nil)
            }
            OptionsView(lib: lib, library: lib.collection, expanded: wm.optionsExpanded && !listing)
            Growing { ZStack { if !listing { actions.transition(.opacity) } }.moves(Motion.fade, with: listing) }
            Growing {
                VStack(spacing: 0) {
                    if !lib.status.isEmpty || !lib.tools.missing.isEmpty || hasDrawer {
                        VStack(spacing: 0) {
                            Rectangle()
                                .fill(Color.ink.opacity(0.14))
                                .frame(height: 1 / displayScale)
                                .padding(.horizontal, 20)
                                .padding(.bottom, 12)
                            response
                                .padding(.bottom, listing ? 5 : 10)
                        }
                        .transition(.opacity)
                    }
                }
                .moves(with: stage)
            }
            Growing { ZStack { if listing { actions.transition(.opacity) } }.moves(Motion.fade, with: listing) }
            Growing { PlayerBar(player: player) }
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
        .alert(L("操作没有完成"), isPresented: Binding(get: { !lib.collectionError.isEmpty }, set: { if !$0 { lib.collectionError = "" } })) {
            Button(L("好")) { lib.collectionError = "" }
        } message: { Text(lib.collectionError) }
        .onAppear { focused = !lib.working }
        .onExitCommand(perform: !lib.working && (showsResults || lib.results.isEmpty && !lib.entries.isEmpty) ? dismissResults : nil)
        .onChange(of: lib.working) { _, busy in
            if busy { editingLink = false }
            focused = !busy && !listing
        }
        .onChange(of: lib.note) { _, note in
            if note.isEmpty { editingLink = false }
        }
        .onChange(of: settings.maxBatchSize) { _, cap in
            if lib.partTitle == nil && lib.selected.count > cap { lib.selected = Set(lib.selected.sorted().prefix(cap)) }
        }
    }

    /// What the lower half shows. Its parts trade places when this changes.
    private var stage: String {
        let kind = lib.folded ? "folded" : lib.isBatch ? "batch" : !lib.results.isEmpty ? "songs" : !lib.playlist.isEmpty && !lib.working ? "playlist" : !lib.entries.isEmpty ? "entries" : ""
        return kind + (lib.status.isEmpty && lib.tools.missing.isEmpty ? "" : " status")
    }

    private func imageChip(_ picture: CluePicture) -> some View {
        HStack {
            Button(action: lib.removeImage) {
                HStack(spacing: 6) {
                    Image(decorative: picture.preview, scale: 1).resizable().scaledToFill()
                        .frame(width: 18, height: 18).clipShape(.rect(cornerRadius: 4))
                    Text(L("图片"))
                    Glyph(.remove, size: 13)
                }
            }
            .buttonStyle(ChipStyle(selected: true))
            .accessibilityLabel(L("移除图片"))
            .help(L("移除图片"))
            .disabled(lib.working || lib.reading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.bottom, 6)
    }

    private var actions: some View {
        footerActions
            .padding(.leading, 14).padding(.trailing, 18)
            .padding(.bottom, 14)
    }

    @ViewBuilder
    private var response: some View {
        if lib.entries.count == 1, let entry = lib.entries.first, lib.results.isEmpty, lib.playlist.isEmpty,
           !lib.working, lib.collection.problem == nil, lib.collection.scanProblem == nil {
            if entry.failed {
                ErrorBanner(text: entry.text, onDismiss: dismissResults)
                    .padding(.horizontal, 16)
            } else {
                DownloadResultRow(entry: entry, library: lib.collection)
                    .padding(.horizontal, 12)
            }
        } else {
            let direct = lib.active != nil && !showsResults
            statusRow
                .padding(.leading, 8).padding(.trailing, 2)
                .padding(.vertical, direct ? 6 : 0)
                .downloadProgress(direct ? lib.progress : nil)
                .padding(.horizontal, 12)
                .padding(.bottom, showsResults ? 6 : 2)
            if !lib.folded { results }
        }
    }

    /// Results are only put away. An error has nothing to come back for.
    private func dismissResults() {
        if lib.partTitle != nil { lib.backFromParts() } else if lib.results.isEmpty { lib.clear() } else { lib.folded = true }
        focused = !listing
    }

    private var header: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 6)
            DownloadQueueMenu(lib: lib)
            if isNotchMode {
                GhostIconButton(symbol: .collapse, help: L("收起到顶部"), action: onDismiss)
            }
            Button { wm.openCollection() } label: {
                BrandIcon(size: 28)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.92))
            .pointerStyle(.link)
            .help(L("我的曲库"))
            .accessibilityLabel(L("我的曲库"))
        }
        .padding(.leading, isNotchMode ? 18 : 96).padding(.trailing, 14)
        .padding(.top, isNotchMode ? notchHeight + 3 : 9)
        .padding(.bottom, 5)
        .background { if !isNotchMode { WindowDragArea() } }
    }

    private var editor: some View {
        HStack(alignment: .top, spacing: 10) {
            if let title = lib.partTitle {
                GhostButton(L("返回"), action: dismissResults).disabled(lib.working)
                Text(title).font(TrackFont.body).lineLimit(1).help(title).padding(.top, 5)
                Spacer(minLength: 0)
            } else if listing {
                GhostButton(L("编辑原文"), symbol: .edit) {
                    lib.clear()
                    editingLink = true
                }
                Spacer()
            } else if let bv, !lib.note.contains("\n"), !editingLink {
                Button { editingLink = true } label: {
                    HStack(spacing: 12) {
                        Glyph(.playCircle, size: 28)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(L("哔哩哔哩视频"))
                                    .font(TrackFont.emphasis)
                                Text(bv)
                                    .font(TrackFont.detail)
                                    .foregroundStyle(.secondary)
                            }
                            Text(lib.note)
                                .font(TrackFont.detail)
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
                .help(L("编辑链接"))
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $lib.note)
                        .focused($focused)
                        .onAppear { focused = !lib.working }
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.hidden)
                        .tint(Color.ink)
                        .font(TrackFont.input)
                        .lineSpacing(4)
                        .disabled(lib.working)
                        .accessibilityLabel(L("音乐描述、链接或歌单"))
                        .accessibilityHint(L("回车提交，⌘回车换行"))
                        .background { CompositionReader(composing: $composing) }
                    if lib.note.isEmpty && !composing {
                        Text(lib.options.references.isEmpty ? L("输入歌名或描述，粘贴链接或歌单") : L("补充想要的风格或感觉"))
                            .font(TrackFont.input)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 5)
                            .padding(.top, 1)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: inputHeight)
                .moves(with: inputHeight)
            }
        }
        .disabled(lib.working)
    }

    private var inputHeight: CGFloat { lib.note.contains("\n") ? 94 : (lib.note.count > 44 ? 52 : 30) }

    private var statusRow: some View {
        HStack(spacing: 8) {
            if lib.working && lib.active == nil {
                ProgressView().controlSize(.small)
            }
            if !lib.tools.missing.isEmpty && lib.status.isEmpty {
                Glyph(.warning)
                    .foregroundStyle(.warning)
                Text(L("搜索和下载需要 ") + lib.tools.missing.joined(separator: "、"))
                    .foregroundStyle(.warning)
            } else if !lib.status.isEmpty {
                Text(lib.status)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contentTransition(.opacity)
                    .moves(Motion.fade, with: lib.status)
                    .help(lib.status)
            }
            Spacer()
            if lib.active != nil && !showsResults {
                DownloadMeter(progress: lib.progress)
                    .padding(.trailing, 8)
            }
            if lib.working && lib.total > 1 {
                Text("\(lib.current) / \(lib.total)")
                    .monospacedDigit()
                    .foregroundStyle(.inkMuted)
            }
            if listing && !lib.working {
                let cap = lib.selectionLimit, choices = lib.selectable
                if !choices.isEmpty {
                    let all = Set(choices.prefix(cap))
                    let complete = lib.selected == all
                    Text("\(lib.selected.count) / \(all.count)").monospacedDigit().foregroundStyle(.secondary)
                    GhostButton(complete ? L("取消全选") : (choices.count > cap ? L("选择前 \(cap) 首") : L("全选"))) {
                        lib.selected = complete ? [] : all
                    }
                }
            }
            // The parts of a video have their own way back.
            if !lib.working && !lib.results.isEmpty && lib.partTitle == nil {
                GhostButton(lib.folded ? L("展开结果") : L("收起结果"), expanded: !lib.folded) {
                    if lib.folded { lib.folded = false } else { dismissResults() }
                }
                .fixedSize()
                .help(lib.folded ? L("结果还在，不会重新搜索") : L("结果会留着，随时可以展开 (Esc)"))
            }
        }
        .font(TrackFont.detail)
        .frame(minHeight: 24)
    }

    @ViewBuilder
    private var results: some View {
        if lib.isBatch {
            unfolding {
                LazyVStack(spacing: 2) {
                    ForEach(Array(lib.results.enumerated()), id: \.element.id) { index, result in
                        let whole = whole(of: result)
                        BatchRow(result: result, selected: lib.selected.contains(index),
                                 full: lib.selected.count >= lib.selectionLimit, state: state(result.picked),
                                 sound: result.picked.map(lib.sound) ?? .idle, listen: lib.listen,
                                 unfolded: whole.map { lib.unfolded.contains($0.id) }, fold: { if let whole { lib.fold(whole) } }) {
                            lib.toggle(index)
                        } choose: {
                            lib.choose($0, at: index)
                        }
                        if let whole, lib.unfolded.contains(whole.id) {
                            ForEach(lib.parts[whole.id] ?? []) { part in
                                PartRow(song: part, state: state(part), sound: lib.sound(part), listen: { lib.listen(part) },
                                        chosen: result.pick == part.id, choose: { lib.choose(part, at: index) })
                                    .padding(.leading, 50)
                                    .transition(.arrive)
                            }
                        }
                    }
                }
                .moves(with: lib.unfolded)
            }
            .frame(height: min(310, CGFloat(lib.results.count) * 46 - 2 + partsHeight(lib.results.compactMap(whole), spacing: 2)))
            .disabled(lib.working)
            .padding(.horizontal, 14)
            .padding(.bottom, 2)
        } else if !lib.results.isEmpty {
            let candidates = lib.candidates
            unfolding {
                LazyVStack(spacing: 4) {
                    ForEach(candidates) { candidate in
                        let song = candidate.song, parts = lib.parts[song.id], unfolded = lib.unfolded.contains(song.id)
                        CandidateRow(song: song, hint: candidate.hint, state: state(song), busy: lib.working, missing: lib.tools.missing(for: song.site),
                                     saved: lib.collection.contains(song.link), sound: lib.sound(song), listen: { lib.listen(song) },
                                     parts: parts?.count, left: parts?.count { !isHere($0) && !lib.isWaiting($0) } ?? 0, unfolded: unfolded,
                                     fold: { lib.fold(song) }, chooseAll: { lib.downloadParts(of: song) }) {
                            lib.keep(song)
                        } choose: {
                            lib.download(song)
                        }
                        .transition(.arrive)
                        if let parts, unfolded {
                            ForEach(parts) { part in
                                PartRow(song: part, state: state(part), sound: lib.sound(part), listen: { lib.listen(part) },
                                        missing: lib.tools.missing(for: part.site), saved: lib.collection.contains(part.link),
                                        keep: { lib.keep(part) }, choose: { lib.download(part) })
                                    .padding(.leading, 56)
                                    .transition(.arrive)
                            }
                        }
                    }
                }
                .moves(with: candidates.map(\.id))
                .moves(with: lib.unfolded)
            }
            // Half a row shows that there is more.
            .frame(height: max(0, min(lib.unfolded.isEmpty ? 275 : 300, CGFloat(candidates.count) * 62 - 4 + partsHeight(candidates.map(\.song), spacing: 4))))
            .padding(.horizontal, 12)
            .padding(.bottom, 2)
            if let phrase = lib.webPhrase { webRow(phrase) }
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
        } else if !lib.entries.isEmpty {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(lib.entries) { entry in
                        DownloadResultRow(entry: entry, library: lib.collection)
                    }
                }
            }
            .frame(height: min(240, lib.entries.reduce(CGFloat(-2)) { $0 + ($1.failed ? 44 : 36) }))
            .padding(.horizontal, 12)
            .padding(.bottom, 2)
        }
    }

    /// The video of a batch's song that has parts to choose from. Afterwards the song may be one of them.
    private func whole(of result: SongResult) -> Song? {
        guard lib.partTitle == nil, let pick = result.picked else { return nil }
        return result.songs.first { lib.parts[$0.id] != nil && ($0 == pick || lib.parts[$0.id]?.contains(pick) == true) }
    }

    private func partsHeight(_ songs: [Song], spacing: CGFloat) -> CGFloat {
        CGFloat(songs.reduce(0) { $0 + (lib.unfolded.contains($1.id) ? lib.parts[$1.id]?.count ?? 0 : 0) }) * (PartRow.height + spacing)
    }

    /// A list whose rows can show more below them. It moves as far as it takes to see that.
    private func unfolding(@ViewBuilder _ content: () -> some View) -> some View {
        let list = content()
        return ScrollViewReader { place in
            ScrollView { list }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: lib.unfolded) { before, now in
                    guard let id = now.subtracting(before).first, let parts = lib.parts[id], let last = parts.last else { return }
                    // The rows are there only after this.
                    Task { Motion.run(Motion.content) { parts.count > 4 ? place.scrollTo(id, anchor: .top) : place.scrollTo(last.id) } }
                }
        }
    }

    private func isHere(_ song: Song) -> Bool { lib.collection.download(of: song.link) != nil }

    private func state(_ song: Song?) -> SongState {
        guard let song else { return .idle }
        if lib.active == song.id { return .downloading(lib.progress) }
        if song.video.part != nil && lib.isWaiting(song) { return .waiting }
        if let reason = lib.failures[song.id] { return .failed(reason) }
        return lib.collection.download(of: song.link).map(SongState.downloaded) ?? .idle
    }

    private func pageLink(_ title: String, to page: URL) -> some View {
        Link(destination: page) {
            HStack(spacing: 3) {
                Text(title)
                Glyph(.external, size: 14)
            }
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .fixedSize()
    }

    /// What the web search found, and the way to TikTok, which can only be searched in the browser.
    private func webRow(_ phrase: String) -> some View {
        let search = lib.webSearch
        return HStack(spacing: 8) {
            if let search {
                if search.state == .searching {
                    ProgressView().controlSize(.small)
                    Text(L("正在搜索") + search.sites.map(\.name).joined(separator: "、"))
                } else if case .failed(let reason) = search.state, search.counts.isEmpty {
                    Text(reason).foregroundStyle(.warning).help(reason)
                } else {
                    ForEach(search.sites, id: \.self) { site in
                        if site != search.sites.first { Text("·") }
                        if search.counts[site] == 0, let page = site.searchPage(phrase) {
                            pageLink(search.label(site), to: page).help(L("在\(site.name)搜索「\(phrase)」"))
                        } else {
                            Text(search.label(site))
                        }
                    }
                }
                Text("·")
            }
            if let page = Site.tiktok.searchPage(phrase) {
                pageLink(L("去 TikTok 搜"), to: page).help(L("在浏览器里搜索「\(phrase)」，把视频链接贴回来就能下载"))
            }
            Spacer(minLength: 0)
            if let search {
                if search.state == .searching {
                    GhostButton(L("停止")) { lib.giveUpWebSearch() }
                } else if search.canRetry {
                    GhostButton(L("重试")) { lib.searchWeb() }.disabled(lib.working)
                }
            }
        }
        .lineLimit(1)
        .font(TrackFont.detail)
        .foregroundStyle(.secondary)
        .frame(height: 28)
        .padding(.leading, 20).padding(.trailing, 14)
    }

    /// Links and playlists can be noted as they are. A typed name first needs a version, see its "+".
    @ViewBuilder
    private var keepAction: some View {
        if listing || !lib.isPlaylistLink && (lib.isPlaylist || Discovery.from(lib.note) != nil) {
            GhostButton(L("只记下"), symbol: .bookmark) { lib.keepInput() }
                .fixedSize()
                .keyboardShortcut("d", modifiers: .command)
                .help(L("记进曲库，标为未下载 (⌘D)"))
                .disabled(listing && lib.selected.isEmpty)
        }
    }

    @ViewBuilder
    private var videoActions: some View {
        if bv != nil && lib.partTitle == nil {
            Menu {
                Button(L("画面识别")) { lib.readPlaylist(frames: true) }
                Button(L("下载原音轨")) { lib.downloadVideo() }
            } label: {
                Glyph(.more, size: 17)
            }
            .menuStyle(.borderlessButton).tint(Color.inkSecondary)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 28)
            .accessibilityLabel(L("视频操作"))
            .help(L("画面识别与原音轨"))
            .disabled(lib.testing || !lib.tools.missing(for: .bilibili).isEmpty)
        }
    }

    private var footerActions: some View {
        HStack(spacing: 6) {
            if lib.partTitle == nil {
                Menu {
                    AgentMenuItems(lib: lib)
                } label: {
                    HStack(spacing: 5) {
                        Glyph(.agent, size: 17)
                        Text(lib.agentTitle)
                            .lineLimit(1).truncationMode(.tail).frame(maxWidth: listing ? 96 : 155)
                            .font(TrackFont.body)
                        Glyph(.expand, size: 12)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .contentShape(.capsule)
                    .controlGlass()
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .fixedSize()
                .pointerStyle(lib.testing || lib.working ? .default : .link)
                .disabled(lib.testing || lib.working)
            }

            if listing {
                DestinationMenu(lib: lib, library: lib.collection).disabled(lib.working)
            }
            if !listing {
                let count = lib.options.count(video: lib.hasVideo)
                GhostButton(count > 0 && !wm.optionsExpanded ? L("更多条件 · \(count)") : L("更多条件"), expanded: wm.optionsExpanded) {
                    wm.optionsExpanded.toggle()
                }
                .fixedSize()
                .padding(1)
                .controlGlass()
                .keyboardShortcut("j", modifiers: .command)
                .help((wm.optionsExpanded ? L("收起条件") : L("选来源、版本或添加图片")) + " (⌘J)")
                .accessibilityValue(wm.optionsExpanded ? L("已展开") : L("已收起"))
            }

            Spacer()

            if lib.working {
                GhostButton(lib.stopping ? L("正在停止…") : L("停止任务"), symbol: .stopCircle) {
                    lib.stop()
                }
                .disabled(lib.stopping)
            } else {
                keepAction
                videoActions
                if lib.submitsDownload {
                    GhostIconButton(symbol: .download, help: lib.action + (listing ? "" : " (↩)"), size: 17) { lib.submit() }
                        .disabled(!lib.canSubmit)
                        .accessibilityLabel(lib.action)
                } else {
                    Button(lib.action) { lib.submit() }
                        .buttonStyle(PanelButtonStyle(prominent: true))
                        .disabled(!lib.canSubmit)
                        .fixedSize()
                        .help(listing ? lib.action : lib.reopens ? L("关键词没变，展开上次的结果 (↩)") : lib.action + " (↩)")
                }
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
                    Text(target.replacing ? L("给「\(target.title)」换版本") : L("给「\(target.title)」找音源")).lineLimit(1).truncationMode(.middle)
                    Text(L("取消")).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(ChipStyle(selected: true))
            .help(L("选中的版本会存进这首歌。点一下取消，之后搜到的会存成新歌"))
            .accessibilityLabel(L("不再给「\(target.title)」找"))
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
                    Glyph(.selected, size: 18)
                        .foregroundStyle(.primary)
                        .frame(width: 18)
                } else {
                    Circle()
                        .fill(Color.inkSecondary.opacity(hover ? 0.5 : 0.25))
                        .frame(width: 7, height: 7)
                        .frame(width: 18)
                }
                Text(Bili.query(line))
                    .font(TrackFont.body)
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                Spacer()
                Text(line.matches(of: /\d{1,3}:\d\d/).map { String($0.output) }.joined(separator: " · "))
                    .monospacedDigit()
                    .font(TrackFont.detail)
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
        .help(isEnabled ? line : L("已达到单批上限，请先取消其他曲目"))
    }
}

/// What has happened to a version on this Mac.
private enum SongState {
    case idle, waiting, downloading(DownloadProgress), downloaded(URL), failed(String)

    var progress: DownloadProgress? {
        if case .downloading(let progress) = self { return progress }
        return nil
    }
}

private extension Song {
    /// A readable source name also works without platform colors.
    var summary: String { summary(parts: nil) }

    func summary(parts: Int?) -> String {
        [site.name, channel, parts.map { L("\($0) 个分 P") } ?? "", duration.flatMap(LocalTrack.formatDuration) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Only the active row subscribes to transfer updates. The fill spans the entire row,
/// independently of the artwork, text width and trailing actions.
extension View {
    func downloadProgress(_ progress: DownloadProgress?) -> some View {
        background {
            if let progress {
                DownloadFill(progress: progress)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct DownloadFill: View {
    @ObservedObject var progress: DownloadProgress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { bounds in
            let fraction = min(1, max(0, progress.fraction ?? 0))
            ZStack(alignment: .leading) {
                Color.blue.opacity(0.055)
                Color.blue.opacity(scheme == .dark ? 0.26 : 0.15)
                    .frame(width: bounds.size.width * fraction)
                    .animation(reduceMotion ? nil : .linear(duration: 0.15), value: fraction)
            }
        }
        .clipShape(.rect(cornerRadius: 9))
    }
}

struct DownloadMeter: View {
    @ObservedObject var progress: DownloadProgress

    var body: some View {
        let value = progress.fraction.map { $0 >= 1 ? L("处理中") : "\(Int(max(0, $0) * 100))%" }
        Group {
            if let value {
                Text(value).font(TrackFont.detail).monospacedDigit().fixedSize()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(minWidth: 28, minHeight: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("下载进度")).accessibilityValue(value ?? L("下载中"))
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
    /// Whether its parts are shown, nil when it has none.
    var unfolded: Bool?
    var fold: () -> Void = {}
    let toggle: () -> Void
    let choose: (Song) -> Void
    @State private var hover = false

    private static let cover: CGFloat = 34

    private var alreadySaved: Bool {
        if case .downloaded = state { return true }
        return false
    }
    private var detail: (text: String, color: Color) {
        if case .failed(let reason) = state { return (reason, .warning) }
        if let song = result.picked, let part = song.video.part {
            let duration = song.duration.map { " · " + Discovery.clock(Int($0)) } ?? ""
            return ("P\(part)" + duration, .secondary)
        }
        if let song = result.picked { return (result.reason.isEmpty ? song.title + " · " + song.summary : result.reason, .secondary) }
        return (result.failure ?? L("没有合适的版本，可以在右边另选"), .warning)
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 11) {
                    Glyph(selected ? .selected : .unselected, size: 18)
                        .foregroundStyle(selected ? Color.ink : Color.inkSecondary.opacity(hover ? 0.8 : 0.45))
                        .frame(width: 18)
                    Color.clear.frame(width: Self.cover)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.query)
                            .font(TrackFont.body)
                        Text(detail.text)
                            .font(TrackFont.detail)
                            .foregroundStyle(detail.color)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(result.pick == nil || full && !selected || (result.picked?.video.part != nil && alreadySaved))
            .help([result.reason, result.picked.map { $0.title + " · " + $0.summary } ?? detail.text].filter { !$0.isEmpty }.joined(separator: "\n"))
            .accessibilityValue(selected ? L("已选") : L("未选"))
            .overlay(alignment: .leading) {
                CoverButton(picture: result.picked.flatMap { $0.picture ?? $0.video.picture }, width: Self.cover, height: Self.cover, radius: 6, state: sound,
                            enabled: result.picked != nil, near: hover, label: L("试听 ") + (result.picked?.title ?? "")) { if let song = result.picked { listen(song) } }
                    .contextMenu { if let song = result.picked, let link = song.link { Button(L("在 \(song.site.name) 打开")) { NSWorkspace.shared.open(link) } } }
                    .padding(.leading, 29)
            }

            switch state {
            case .downloading(let progress): DownloadMeter(progress: progress)
            case .downloaded: Text(L("已下载")).font(TrackFont.detail).foregroundStyle(.secondary)
            default:
                if result.recommended && !result.certain {
                    Text(L("待确认")).font(TrackFont.detail).foregroundStyle(.warning).help(result.title == nil ? L("Agent 不确定这是不是你要的版本") : L("搜到的视频标题里没有这首歌名，先试听一下"))
                }
            }
            if let unfolded { FoldButton(unfolded: unfolded, action: fold) }
            if result.songs.count > 1 || !result.songs.isEmpty && result.picked?.video.part == nil {
                Menu {
                    ForEach(result.songs) { song in
                        Toggle(isOn: Binding(get: { song.id == result.pick }, set: { _ in choose(song) })) {
                            Text(song.title)
                            Text(song.summary)
                        }
                    }
                } label: {
                    Text(L("换版本")).font(TrackFont.detail)
                }
                .menuStyle(.borderlessButton).tint(Color.inkSecondary)
                .fixedSize()
                .foregroundStyle(.secondary)
                .accessibilityLabel(L("换版本 ") + result.query)
            }
        }
        .padding(.horizontal, 12)
        .downloadProgress(state.progress)
        .background(Color.ink.opacity(hover ? 0.065 : selected ? 0.035 : 0), in: .rect(cornerRadius: 10))
        .onHover { hover = $0 }
    }
}

/// One version of the song that was searched for, or a song the agent came up with.
private struct CandidateRow: View {
    let song: Song
    let hint: String
    let state: SongState
    let busy: Bool
    /// Tools that a download needs and that aren't there.
    let missing: [String]
    let saved: Bool
    let sound: Player.State
    let listen: () -> Void
    /// How many parts it has, nil when it has none or nobody has looked yet.
    var parts: Int?
    /// The parts that can still be downloaded.
    var left = 0
    var unfolded = false
    var fold: () -> Void = {}
    var chooseAll: () -> Void = {}
    let keep: () -> Void
    let choose: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 4) {
            CoverButton(picture: song.picture ?? song.video.picture, width: 44, height: 44, radius: 7, state: sound, near: hover, label: L("试听 ") + song.title, action: listen)
                .padding(.trailing, 8)

            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(TrackFont.body)
                if case .failed(let reason) = state {
                    Text(reason).foregroundStyle(.warning).font(TrackFont.detail).help(reason)
                } else {
                    Text(song.summary(parts: parts)).foregroundStyle(.secondary).font(TrackFont.detail)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .help(hint)

            if let link = song.link {
                GhostIconButton(symbol: .external, help: L("在 \(song.site.name) 打开"), size: 11) { NSWorkspace.shared.open(link) }
                    .opacity(hover ? 1 : 0)
                    .allowsHitTesting(hover)
            }

            if parts != nil {
                if left > 0 {
                    GhostButton(L("全部下载"), action: chooseAll).fixedSize()
                        .disabled(!missing.isEmpty)
                        .help(missing.isEmpty ? L("下载还没有的 \(left) 首，按顺序放进歌单「\(Downloader.listName(song.title))」") : L("下载需要 ") + missing.joined(separator: "、"))
                }
                FoldButton(unfolded: unfolded, action: fold)
            } else if case .downloaded(let file) = state {
                GhostIconButton(symbol: .folder, help: L("在访达中显示"), size: 13) {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }
            } else {
                GhostIconButton(symbol: saved ? .selected : .bookmark, help: saved ? L("已记进曲库") : L("只记下，不下载"), size: 14, action: keep)
                    .disabled(saved || busy)
                if case .downloading(let progress) = state {
                    DownloadMeter(progress: progress)
                } else {
                    GhostIconButton(symbol: .download, help: missing.isEmpty ? L("下载") : L("下载需要 ") + missing.joined(separator: "、"), size: 15, action: choose)
                        .disabled(busy || !missing.isEmpty)
                        .accessibilityLabel(L("下载 ") + song.title)
                }
            }
        }
        .padding(.leading, 8).padding(.trailing, 10)
        .frame(height: 58)
        .downloadProgress(state.progress)
        .contentShape(Rectangle())
        // The part that is playing says so by itself.
        .background(Color.ink.opacity(sound != .idle && !unfolded ? 0.07 : hover ? 0.05 : 0), in: .rect(cornerRadius: 9))
        .onHover { hover = $0 }
    }
}

private struct FoldButton: View {
    let unfolded: Bool
    let action: () -> Void

    var body: some View {
        GhostIconButton(symbol: .expand, help: unfolded ? L("收起分 P") : L("展开分 P"), size: 11, action: action)
            .rotationEffect(.degrees(unfolded ? 180 : 0))
            .moves(with: unfolded)
    }
}

/// One part of a video, below the video itself.
private struct PartRow: View {
    static let height: CGFloat = 40

    let song: Song
    let state: SongState
    let sound: Player.State
    let listen: () -> Void
    var missing = [String]()
    var saved = false
    /// Whether it is the version a batch will download. nil outside of a batch, where each part is downloaded by itself.
    var chosen: Bool?
    var keep: () -> Void = {}
    let choose: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 4) {
            CoverButton(picture: nil, number: song.video.part, width: 30, height: 30, radius: 6, state: sound, near: hover, label: L("试听 ") + song.title, action: listen)
                .padding(.trailing, 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title).font(TrackFont.body)
                if case .failed(let reason) = state {
                    Text(reason).font(TrackFont.detail).foregroundStyle(.warning).help(reason)
                }
            }
            .lineLimit(1)
            .help(song.title)
            Spacer(minLength: 8)
            if let duration = song.duration.flatMap(LocalTrack.formatDuration) {
                Text(duration).font(TrackFont.detail).monospacedDigit().foregroundStyle(.secondary).padding(.trailing, 6)
            }
            actions
        }
        .padding(.leading, 6).padding(.trailing, 10)
        .frame(height: Self.height)
        .downloadProgress(state.progress)
        .contentShape(Rectangle())
        .background(Color.ink.opacity(sound != .idle ? 0.07 : hover ? 0.05 : 0), in: .rect(cornerRadius: 9))
        .onHover { hover = $0 }
    }

    @ViewBuilder
    private var actions: some View {
        if let chosen {
            if chosen {
                Glyph(.check, size: 15).frame(width: 28, height: 28).accessibilityLabel(L("已选"))
            } else {
                GhostButton(L("用这个"), action: choose).fixedSize().accessibilityLabel(L("用这个 ") + song.title)
            }
        } else if case .downloaded(let file) = state {
            GhostIconButton(symbol: .folder, help: L("在访达中显示"), size: 13) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        } else {
            GhostIconButton(symbol: saved ? .selected : .bookmark, help: saved ? L("已记进曲库") : L("只记下，不下载"), size: 14, action: keep)
                .disabled(saved)
            switch state {
            case .downloading(let progress): DownloadMeter(progress: progress)
            case .waiting: Glyph(.queue, size: 16).foregroundStyle(.secondary).frame(width: 28, height: 28).help(L("排队中")).accessibilityLabel(L("排队中"))
            default:
                GhostIconButton(symbol: .download, help: missing.isEmpty ? L("下载") : L("下载需要 ") + missing.joined(separator: "、"), size: 15, action: choose)
                    .disabled(!missing.isEmpty)
                    .accessibilityLabel(L("下载 ") + song.title)
            }
        }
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
            choice(L("不加入歌单"), nil)
            Divider()
            ForEach(library.playlists) { choice($0.name, .playlist($0.id)) }
            if !library.playlists.isEmpty { Divider() }
            choice(L("新建「\(lib.suggestedName)」"), .new(lib.suggestedName))
        } label: {
            HStack(spacing: 5) {
                SongNote().frame(width: 13, height: 13)
                Text(destinationLabel).font(TrackFont.body).lineLimit(1).truncationMode(.middle)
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
        .fixedSize(horizontal: false, vertical: true)
        .pointerStyle(.link)
        .accessibilityLabel(L("存进歌单"))
        .accessibilityValue(name ?? L("不加入歌单"))
        .help(name.map { L("存进歌单「\($0)」") } ?? L("下载或记下的歌同时放进一个歌单"))
    }

    private var destinationLabel: String {
        if lib.partTitle != nil, case .new = lib.destination { return L("新建歌单") }
        return name ?? L("存进歌单")
    }

    private func choice(_ title: String, _ value: Downloader.Destination?) -> some View {
        Toggle(title, isOn: Binding(get: { lib.destination == value }, set: { _ in lib.destination = value }))
    }
}

private struct ErrorBanner: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Glyph(.warning)
                .foregroundStyle(.warning)
            // Whole, an agent may ask for something here.
            Text(text)
                .font(TrackFont.body)
                .foregroundStyle(.primary.opacity(0.9))
                .textSelection(.enabled)
            Spacer(minLength: 6)
            GhostButton(L("知道了"), action: onDismiss).fixedSize()
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
    }
}

private struct DownloadResultRow: View {
    let entry: Entry
    let library: TrackCollection
    @State private var hover = false

    // Keep the exact filename available for copying without putting the archive ID in the title.
    private var title: String {
        guard !entry.failed, let file = entry.file else { return entry.text }
        return library.item(for: file.canonical)?.title ?? file.deletingPathExtension().lastPathComponent
    }

    var body: some View {
        HStack(spacing: 10) {
            if entry.failed {
                Glyph(.warning).foregroundStyle(.warning)
            }
            Text(title).font(TrackFont.body).textSelection(.enabled)
                .lineLimit(entry.failed ? 2 : 1).help(entry.text)
            Spacer(minLength: 0)
            if let url = entry.file {
                GhostIconButton(symbol: .folder, help: L("在访达中显示")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: entry.failed ? 42 : 34)
        .background(Color.ink.opacity(hover ? 0.05 : 0), in: .rect(cornerRadius: 9))
        .onHover { hover = $0 }
        .contextMenu {
            if let file = entry.file {
                Button(L("复制文件名")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(file.lastPathComponent, forType: .string)
                }
            }
        }
    }
}

struct DownloadQueueMenu: View {
    @ObservedObject var lib: Downloader
    var body: some View {
        let jobs = lib.pendingDownloads
        if !jobs.isEmpty {
            Menu {
                ForEach(jobs) { job in
                    let action = job.state == .running ? L("停止") : L("取消排队")
                    Button("\(action) · \(job.title)") { try? lib.cancelDownload(job.id) }
                }
            } label: {
                HStack(spacing: 5) {
                    Glyph(.queue)
                    Text(L("队列 \(jobs.count)")).monospacedDigit()
                }
                .font(TrackFont.body).foregroundStyle(.secondary)
                .padding(.horizontal, 6).frame(height: 28)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help(L("下载队列"))
            .accessibilityLabel(L("下载队列，\(jobs.count) 个任务"))
        }
    }
}
