import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist as a package, so a catalog looks like one file in the Finder.
    static let trackCatalog = UTType(exportedAs: "local.yiwang.trackcrate.catalog", conformingTo: .package)
}

/// Creating, opening and moving catalogs, with the system's own panels and alerts.
@MainActor
enum CatalogPanels {
    static func create(in library: TrackCollection) {
        let panel = NSSavePanel()
        panel.title = "新建曲库"
        panel.prompt = "新建"
        panel.message = "歌曲会下载到曲库旁边的同名文件夹。"
        panel.nameFieldLabel = "名称："
        panel.nameFieldStringValue = "新曲库"
        panel.allowedContentTypes = [.trackCatalog]
        panel.directoryURL = library.file.url.deletingLastPathComponent()
        NSApp.activate(ignoringOtherApps: true)
        guard inFront(panel.runModal) == .OK, let url = panel.url else { return }
        attempt("无法新建曲库") {
            if try leaving(library, { try library.create(at: url, dropping: $0) }) { Task { await library.sync() } }
        }
    }

    static func open(in library: TrackCollection) {
        let panel = NSOpenPanel()
        panel.title = "打开曲库"
        panel.allowedContentTypes = [.trackCatalog]
        panel.directoryURL = library.file.url.deletingLastPathComponent()
        NSApp.activate(ignoringOtherApps: true)
        guard inFront(panel.runModal) == .OK, let url = panel.url else { return }
        open(url, in: library)
    }

    static func open(_ url: URL, in library: TrackCollection) {
        do {
            if try leaving(library, { try library.open(url, dropping: $0) }) { Task { await library.sync() } }
        } catch {
            let catalog = CatalogFile(url: url.canonical), listed = library.catalogs.contains(catalog)
            let alert = NSAlert()
            alert.messageText = "无法打开曲库"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "好")
            if listed { alert.addButton(withTitle: "从列表移除") }
            NSApp.activate(ignoringOtherApps: true)
            if inFront(alert.runModal) == .alertSecondButtonReturn { library.forget(catalog) }
        }
    }

    /// Asks before something that can't be saved in the open catalog is lost. False when the user stays.
    private static func leaving(_ library: TrackCollection, _ body: (_ dropping: Bool) throws -> Void) throws -> Bool {
        do { try body(false) } catch let problem as TrackCollection.Unsaved {
            let alert = NSAlert()
            alert.messageText = "「\(library.file.name)」里有备注或歌单名没能保存"
            alert.informativeText = problem.reason
            alert.addButton(withTitle: "留在这里")
            alert.addButton(withTitle: "放弃并切换")
            NSApp.activate(ignoringOtherApps: true)
            guard inFront(alert.runModal) == .alertSecondButtonReturn else { return false }
            try body(true)
        }
        return true
    }

    static func chooseFolder(for library: TrackCollection) {
        let panel = NSOpenPanel()
        panel.message = "新下载的歌曲会存进这个文件夹，里面已有的歌曲会加进曲库。"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = library.folder
        guard inFront(panel.runModal) == .OK, let url = panel.url else { return }
        attempt("无法更改音乐文件夹") {
            try library.setFolder(url)
            Task { await library.sync() }
        }
    }

    private static func attempt(_ title: String, _ body: () throws -> Void) {
        do { try body() } catch {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = error.localizedDescription
            _ = inFront(alert.runModal)
        }
    }
}

/// The name of the open catalog. Click it to switch, create or open one.
struct CatalogMenu: View {
    @ObservedObject var library: TrackCollection
    /// A download belongs to the catalog it was started in.
    let busy: Bool
    var manage: (() -> Void)?
    @State private var hover = false

    var body: some View {
        Menu {
            ForEach(library.catalogs, id: \.url) { catalog in
                Toggle(isOn: Binding(get: { catalog == library.file }, set: { _ in
                    if catalog != library.file { CatalogPanels.open(catalog.url, in: library) }
                })) {
                    Text(catalog.name)
                    Text(library.summary(catalog))
                }
            }
            Divider()
            Button("新建曲库…", systemImage: "plus") { CatalogPanels.create(in: library) }
            Button("打开曲库…", systemImage: "folder") { CatalogPanels.open(in: library) }
            if let manage {
                Divider()
                Button("整理曲库…", systemImage: "list.bullet", action: manage)
            }
        } label: {
            HStack(spacing: 5) {
                Text(library.file.name)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .padding(.horizontal, 6)
            .frame(height: 28)
            .frame(maxWidth: 160, alignment: .trailing)
            .foregroundStyle(hover && !busy ? .primary : .secondary)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(busy)
        .pointerStyle(busy ? .default : .link)
        .onHover { hover = $0 }
        .help(busy ? "下载完成后可以切换曲库" : "切换、新建或打开曲库")
        .accessibilityLabel("当前曲库 " + library.file.name)
    }
}

// Interpolate the layout itself so the host panel measures every intermediate height.
private struct TrackReveal: ViewModifier, Animatable {
    var height: CGFloat
    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(height: height.rounded(), alignment: .top).clipped()
    }
}

/// The songs of the open catalog, below the panel's input.
struct SongList: View {
    @ObservedObject var library: TrackCollection
    let expanded: Bool
    let maxRows: Int
    let query: String
    let busy: Bool
    let download: (Favorite) -> Void
    let similar: (Favorite) -> Void
    let play: (Favorite, [Favorite]) -> Void
    let openFolder: () -> Void
    @ObservedObject var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let exact = library.search(query)
        let songs = exact.isEmpty ? library.closest(to: query) : exact
        let rows = min(songs.count, maxRows)
        let listHeight = CGFloat(rows) * 36
        let height = listHeight + (rows == 0 ? 44 : 50)
        VStack(spacing: 0) {
            Hairline().padding(.horizontal, 22)
            HStack(spacing: 6) {
                if let problem = library.problem {
                    Text(problem).lineLimit(1).truncationMode(.middle).foregroundStyle(.warning).help(problem)
                    GhostButton("重试") {
                        library.load()
                        Task { await library.sync() }
                    }
                } else if let error = library.scanProblem {
                    Text(error).lineLimit(1).foregroundStyle(.warning).help(error)
                } else if library.items.isEmpty {
                    Text(library.syncing ? "正在读取音乐文件夹…" : "曲库里还没有歌")
                } else if songs.isEmpty {
                    Text("曲库里没有匹配的歌")
                    Text("共 \(library.items.count) 首").foregroundStyle(.inkMuted)
                } else if exact.isEmpty {
                    Text("没有完全匹配的，这些比较接近")
                } else {
                    Text(songs.count == library.items.count ? library.summary(library.file) : "\(songs.count) / \(library.items.count) 首")
                }
                Spacer()
                GhostButton("在访达中打开", action: openFolder)
            }
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .padding(.leading, 24)
            .padding(.trailing, 18)
            .frame(height: 38)
            if !songs.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(songs) { song in
                            let file = library.audio(song)
                            SongRow(song: song, file: file, length: file.flatMap { library.local[$0]?.duration },
                                    state: player.state(of: file.map(Tune.Source.file), song: song.id), busy: busy) {
                                play(song, songs)
                            } download: {
                                download(song)
                            } similar: {
                                similar(song)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: listHeight)
                .padding(.horizontal, 14)
            }
        }
        .frame(height: height, alignment: .top)
        .modifier(TrackReveal(height: expanded ? height : 0))
        .opacity(expanded ? 1 : 0)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: expanded ? height : 0)
        .disabled(!expanded)
        .allowsHitTesting(expanded)
        .accessibilityHidden(!expanded)
        .task(id: expanded ? [library.file.url, library.folder] : nil) {
            if expanded { await library.sync() }
        }
    }
}

private struct SongRow: View {
    let song: Favorite
    let file: URL?
    let length: String?
    let state: Player.State
    let busy: Bool
    let toggle: () -> Void
    let download: () -> Void
    let similar: () -> Void
    @State private var hover = false

    var body: some View {
        let active = state != .idle, pause = state == .playing || state == .loading
        HStack(spacing: 6) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Image(systemName: file == nil ? "circle.dashed" : pause ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(file != nil && (active || hover) ? Color.accentInk : Color.inkSecondary)
                        .frame(width: 16)
                    Text(song.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(file == nil ? .secondary : .primary)
                    if !song.artist.isEmpty, song.artist != song.title {
                        Text(song.artist)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: 140, alignment: .leading)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(file == nil ? .default : .link)
            .disabled(file == nil)
            .accessibilityLabel((file == nil ? song.missingLabel + " " : pause ? "暂停 " : "播放 ") + song.title)
            .help([song.title, song.artist, song.album].filter { !$0.isEmpty }.joined(separator: " · "))

            if SavedReference(song) != nil {
                GhostIconButton(symbol: "sparkles", help: "找类似的歌", size: 12, action: similar)
                    .disabled(busy)
                    .opacity(hover || active ? 1 : 0)
            }
            if let file {
                GhostIconButton(symbol: "folder", help: "在访达中显示", size: 12) {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }
                .opacity(hover || active ? 1 : 0)
                Text(length ?? file.pathExtension.uppercased())
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            } else {
                Text(song.missingLabel).foregroundStyle(.inkMuted).fixedSize()
                GhostButton("下载", action: download)
                    .disabled(busy)
                    .accessibilityLabel("下载 " + song.title)
            }
        }
        .font(.system(size: 11.5))
        .padding(.horizontal, 10)
        .background(Color.ink.opacity(hover ? 0.065 : 0), in: .rect(cornerRadius: 10))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

extension Favorite {
    /// Why there is nothing to play. A file that was moved or is on another disk was downloaded once.
    var missingLabel: String { files?.isEmpty == false ? "找不到文件" : "未下载" }
}
