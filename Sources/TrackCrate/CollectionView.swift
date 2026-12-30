import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The library window: playlists on the left, their songs, and what is known about the chosen one.
struct CollectionView: View {
    @ObservedObject var library: TrackCollection
    @ObservedObject var model: Downloader
    @ObservedObject var player: Player
    @ObservedObject var settings: AppSettings
    let onInbox: () -> Void
    let onSimilar: (Favorite) -> Void
    @State private var failure: String?
    @State private var editing: Favorite?
    @State private var removing = Set<UUID>()
    @State private var deletingList: Playlist?
    @State private var renaming: UUID?
    @State private var sort = SongSort.original
    @State private var reversed = false
    @State private var sorted = SortedEntries()
    @State private var headerHeight: CGFloat = 120
    @AppStorage("libraryInfo") private var showsInfo = false
    @AppStorage("librarySidebar") private var sidebarWidth = Self.usualSidebar
    @AppStorage("libraryInfoWidth") private var infoWidth = Self.usualInfo
    @Namespace private var marks
    static let usualSidebar = 200.0, usualInfo = 268.0
    /// What the songs need at least beside the panels.
    private static let list = 380.0
    @FocusState private var filterFocused: Bool

    private var current: Favorite? {
        let chosen = library.chosen
        return chosen.count == 1 ? library.items.first { $0.id == chosen[0] } : nil
    }
    private var openList: Playlist? {
        if case .playlist(let id) = library.scope { library.playlists.first { $0.id == id } } else { nil }
    }
    private var canQueue: Bool { !model.testing && model.tools.missing.isEmpty }
    private var canDownload: Bool { !model.working && canQueue }
    private func canFetch(_ item: Favorite) -> Bool { canDownload || (canQueue && model.isDirect(item)) }

    var body: some View {
        GeometryReader { space in
            // Keep the song list usable when there is only room for one side panel.
            let width = Double(space.size.width), both = width - Self.usualSidebar - Self.usualInfo >= Self.list
            let showSidebar = !showsInfo || both || renaming != nil, showInfo = showsInfo && (both || renaming == nil)
            let widest = width - Self.list, info = min(infoWidth, widest - (showSidebar ? Self.usualSidebar : 0))
            let side = min(sidebarWidth, widest - (showInfo ? info : 0))
            HStack(spacing: 0) {
                if showSidebar {
                    sidebar
                        .frame(width: side)
                        .onGlass()
                        .geometryGroup()
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                // What is known about a song lies on the same sheet as the songs.
                HStack(spacing: 0) {
                    content(beside: showSidebar)
                        .overlay(alignment: .trailing) {
                            if showInfo {
                                WidthHandle(width: Binding(get: { info }, set: { infoWidth = $0 }), range: 236...max(236, min(400, widest - (showSidebar ? side : 0))),
                                            usual: Self.usualInfo, leading: false, label: L("歌曲信息宽度")).offset(x: 6)
                            }
                        }
                        .zIndex(1)
                    if showInfo {
                        inspector(width: info)
                            .frame(width: info)
                            // The songs' header is a little brighter than the sheet. Its edge would look like a line.
                            .background(alignment: .top) { HeaderFade(depth: settings.depth).frame(height: headerHeight) }
                            .geometryGroup()
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .contentSheet(depth: settings.depth, leading: showSidebar)
                .overlay(alignment: .leading) {
                    if showSidebar {
                        WidthHandle(width: Binding(get: { side }, set: { sidebarWidth = $0 }), range: 164...max(164, min(340, widest - (showInfo ? info : 0))),
                                    usual: Self.usualSidebar, label: L("侧栏宽度")).offset(x: -6)
                    }
                }
                .zIndex(1)
            }
            .moves(with: showSidebar)
            .moves(with: showInfo)
        }
        .frame(minWidth: 720, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
        .panelGlass(depth: settings.depth, cover: Surface.side)
        .buttonStyle(PanelButtonStyle())
        .tint(Color.ink)
        .alert(L("操作失败"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(L("好")) { failure = nil }
        } message: { Text(failure ?? "") }
        .alert(removing.count > 1 ? L("从曲库移除 \(removing.count) 首歌？") : L("从曲库移除这首歌？"),
               isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } })) {
            Button(L("取消"), role: .cancel) { }
            Button(L("移除"), role: .destructive) {
                let ids = removing
                attempt { try library.remove(ids) }
            }
        } message: {
            Text(L("歌名、链接、来源和备注会一起移除，歌单里也不再有。已下载的文件会留在音乐文件夹里，不再加回曲库。"))
        }
        .alert(L("删除歌单「\(deletingList?.name ?? "")」？"), isPresented: Binding(get: { deletingList != nil }, set: { if !$0 { deletingList = nil } }),
               presenting: deletingList) { list in
            Button(L("取消"), role: .cancel) { }
            Button(L("删除"), role: .destructive) { attempt { try library.removePlaylist(list.id) } }
        } message: { _ in Text(L("里面的歌会留在曲库里。")) }
        .sheet(item: $editing) { EditFavorite(draft: $0, original: $0, library: library) }
        .onChange(of: library.file) {
            sort = .original
            reversed = false
            editing = nil
            removing = []
            deletingList = nil
            renaming = nil
        }
        // Every list opens in its own order.
        .onChange(of: library.scope) { sort = .original; reversed = false }
    }

    private func attempt(_ body: () throws -> Void) {
        do { try body() } catch { failure = error.localizedDescription }
    }

    private func notice(_ text: String) -> some View {
        HStack {
            Text(text).font(TrackFont.detail).foregroundStyle(.warning)
            Spacer()
            Button(L("重试")) {
                library.load()
                Task { await library.sync() }
            }.controlSize(.small)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(Color.warning.opacity(0.06))
    }

    /// The songs scroll below the header and the player, which float on top of them.
    private func content(beside sidebar: Bool) -> some View {
        let list = rows, bar = PlayerBar(player: player)
        return GeometryReader { space in
            let columns = SongColumns(width: space.size.width)
            songs(list)
                .arrives(with: library.scope)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        header(list).padding(.leading, sidebar ? 0 : 74)
                        if let problem = library.problem ?? library.scanProblem { notice(problem) }
                        if !list.isEmpty || openList != nil { controls(list, short: space.size.width < 460) }
                        if !list.isEmpty && columns.tags {
                            // Not over the details while they are still on their way out.
                            names(of: columns).transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.14)), removal: .identity))
                        }
                    }
                    .background { HeaderFade(depth: settings.depth) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: bar.reservedHeight) }
        }
        .overlay(alignment: .bottom) { bar }
    }

    // MARK: Header

    private func header(_ list: [LibraryEntry]) -> some View {
        HStack(spacing: 6) {
            if let playlist = openList {
                ListCover(pictures: playlist.songs.lazy.compactMap { id in library.song(id).flatMap(library.picture) }, side: 46)
                    .padding(.trailing, 6)
                    .allowsHitTesting(false)
            }
            let title = openList?.name ?? (library.scope == .missing ? L("未下载") : L("全部歌曲"))
            ZStack(alignment: .leading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(TrackFont.heading).lineLimit(1).help(title)
                    Text(summary(list)).font(TrackFont.detail).monospacedDigit().foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                .id(library.scope)
                .transition(.swap)
            }
            .moves(Motion.panel, with: library.scope)
            .moves(Motion.fade, with: list.count)
            .allowsHitTesting(false)
            Spacer(minLength: 6)
            if library.syncing { ProgressView().controlSize(.small) }
            DownloadQueueMenu(lib: model)
            filter
            GhostIconButton(symbol: .info, help: showsInfo ? L("收起歌曲信息 (⌘I)") : L("显示歌曲信息 (⌘I)"), size: 17, on: showsInfo) { showsInfo.toggle() }
                .keyboardShortcut("i")
        }
        .padding(.leading, 22).padding(.trailing, 14)
        .frame(height: 80)
        .background { WindowDragArea() }
    }

    private var filter: some View {
        HStack(spacing: 7) {
            Glyph(.search, size: 15).foregroundStyle(.secondary)
            PromptField(prompt: L("筛选歌曲"), text: $library.filter)
                .font(TrackFont.body).focused($filterFocused)
                .onExitCommand { library.filter = "" }
            if !library.filter.isEmpty {
                Button { library.filter = "" } label: { Glyph(.clear, size: 14).frame(width: 18, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(PressStyle(scale: 0.9)).foregroundStyle(.secondary).pointerStyle(.link)
                    .help(L("清除筛选 (Esc)")).accessibilityLabel(L("清除筛选"))
            } else if !library.tagsInUse.isEmpty {
                Menu {
                    ForEach(library.tagsInUse.prefix(30), id: \.name) { tag in
                        Button(L("\(tag.name)（\(tag.count)）")) { library.filter = tag.name }
                    }
                } label: { Glyph(.tag, size: 14).frame(width: 18, height: 24).contentShape(Rectangle()) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().foregroundStyle(.secondary)
                    .pointerStyle(.link).help(L("按标签筛选")).accessibilityLabel(L("按标签筛选"))
            }
        }
        .padding(.leading, 11).padding(.trailing, 8)
        .frame(minWidth: 116, idealWidth: 180, maxWidth: filterFocused || !library.filter.isEmpty ? 220 : 168, minHeight: 32)
        .contentShape(.capsule)
        .controlGlass(interactive: false)
        .moves(with: filterFocused)
        .onTapGesture { filterFocused = true }
        .background {
            Button("") { filterFocused = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
        }
    }

    // MARK: Playlists

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            WindowDragArea().frame(height: 51)
            HStack(spacing: 2) {
                BrandIcon(size: 24)
                CatalogMenu(library: library, busy: model.working)
            }
            .padding(.leading, 7).padding(.bottom, 8)
            SidebarRow(title: L("歌曲"), symbol: nil, selected: library.scope == .all, marks: marks) { library.scope = .all }
            SidebarRow(title: L("未下载"), symbol: .download, count: library.missingCount,
                       selected: library.scope == .missing, marks: marks) { library.scope = .missing }
            HStack {
                Text(L("歌单")).font(TrackFont.detail).foregroundStyle(.secondary)
                Spacer()
                if !library.playlists.isEmpty {
                    GhostIconButton(symbol: .add, help: L("新建歌单"), size: 12) { newPlaylist([]) }
                }
            }
            .frame(height: 28)
            .padding(.leading, 10).padding(.top, 16)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if library.playlists.isEmpty {
                            GhostButton(L("新建歌单"), symbol: .add) { newPlaylist([]) }
                                .padding(.leading, 5)
                                .help(L("也可以把歌曲拖到这里创建歌单"))
                        }
                        ForEach(library.playlists) { list in
                            if renaming == list.id {
                                RenameField(list: list, library: library) { problem in
                                    if renaming == list.id { renaming = nil }
                                    if let problem { failure = problem }
                                }
                            } else {
                                SidebarRow(title: list.name, symbol: nil, selected: library.scope == .playlist(list.id), marks: marks) {
                                    library.scope = .playlist(list.id)
                                } drop: { ids in
                                    attempt { try library.put(ids, in: list.id) }
                                }
                                .transition(.arrive)
                                .contextMenu {
                                    Button(L("重命名…")) { renaming = list.id }
                                    Button(L("删除歌单…"), role: .destructive) { deletingList = list }
                                }
                            }
                        }
                    }
                    .moves(with: library.playlists.map(\.id))
                }
                .onChange(of: renaming, initial: true) {
                    if let renaming { proxy.scrollTo(renaming) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dropDestination(for: String.self) { ids, _ in
                let songs = ids.compactMap(UUID.init)
                if !songs.isEmpty { newPlaylist(songs) }
                return !songs.isEmpty
            }
            activity
            HStack(spacing: 2) {
                GhostButton(L("找歌"), symbol: .search, action: onInbox)
                Spacer(minLength: 0)
                GhostIconButton(symbol: .folder, help: L("在访达中打开音乐文件夹"), action: model.reveal)
            }
            .padding(.leading, 4)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 14)
        .moves(with: library.scope)
    }

    private func newPlaylist(_ songs: [UUID]) {
        attempt {
            let id = try library.makePlaylist(songs: songs)
            library.filter = ""
            library.scope = .playlist(id)
            renaming = id
        }
    }

    /// A download started here shows its progress here.
    @ViewBuilder
    private var activity: some View {
        if model.working && model.pendingDownloads.isEmpty {
            HStack(spacing: 7) {
                ProgressView().controlSize(.mini)
                Text(model.status).font(TrackFont.detail).foregroundStyle(.secondary).lineLimit(2)
                Spacer(minLength: 0)
                GhostIconButton(symbol: .stopCircle, help: L("停止任务"), size: 12) { model.stop() }.disabled(model.stopping)
            }
            .padding(.leading, 8)
        } else if !model.working, let problem = !model.fetchProblem.isEmpty ? model.fetchProblem : model.results.isEmpty ? model.entries.first(where: \.failed)?.text : nil {
            HStack(alignment: .top, spacing: 0) {
                Text(problem).font(TrackFont.detail).foregroundStyle(.warning).lineLimit(3).help(problem)
                Spacer(minLength: 0)
                GhostButton(L("知道了")) {
                    model.fetchProblem = ""
                    if model.results.isEmpty { model.clear() }
                }.fixedSize().padding(.top, -6)
            }
            .padding(.leading, 8)
        }
    }

    // MARK: Songs

    private func controls(_ list: [LibraryEntry], short: Bool) -> some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 8) {
                if !list.isEmpty { listActions(list, short: short) }
                if let playlist = openList {
                    roundMenu(.more, L("歌单操作")) {
                        Button(L("重命名…")) { renaming = playlist.id }
                        Button(L("删除歌单…"), role: .destructive) { deletingList = playlist }
                    }
                    .controlGlass(in: .circle)
                }
                Spacer(minLength: 0)
                if !list.isEmpty { sortMenu(short: short).controlGlass() }
            }
        }
        .padding(.leading, 22).padding(.trailing, 14).padding(.bottom, 10)
    }

    /// What stands in the columns. A click sorts by it, a second one the other way round, and a third one ends it.
    private func names(of columns: SongColumns) -> some View {
        HStack(spacing: SongColumns.spacing) {
            sorter(.title).frame(maxWidth: .infinity, alignment: .leading)
            Text(L("标签")).frame(width: columns.tagWidth, alignment: .leading)
            if columns.source { sorter(.source).frame(width: SongColumns.sourceWidth, alignment: .leading) }
            if columns.file { Text(L("文件")).frame(width: SongColumns.fileWidth, alignment: .leading) }
            if columns.added { sorter(.added).frame(width: SongColumns.addedWidth, alignment: .leading) }
            sorter(.duration).frame(width: SongColumns.lengthWidth, alignment: .trailing)
        }
        .font(TrackFont.detail).foregroundStyle(.secondary).lineLimit(1)
        .padding(.leading, SongColumns.inset).padding(.trailing, SongColumns.trailing)
        .frame(height: 26)
    }

    private func sorter(_ field: SongSort) -> some View {
        Button {
            if sort != field { sort = field } else if !reversed { reversed = true } else { sort = .original }
        } label: {
            HStack(spacing: 4) {
                Text(InterfaceLanguage.shared.text(field.rawValue))
                if sort == field { Glyph(reversed ? .expand : .collapse, size: 10) }
            }
            .foregroundStyle(sort == field ? .primary : .secondary)
            .frame(maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).pointerStyle(.link).help(L("按\(InterfaceLanguage.shared.text(field.rawValue))排序"))
    }

    private func songs(_ list: [LibraryEntry]) -> some View {
        Group {
            if list.isEmpty {
                VStack(spacing: 8) {
                    Group {
                        if library.filter.isEmpty { SongNote().frame(width: 26, height: 26) }
                        else { Glyph(.search, size: 32) }
                    }
                    .foregroundStyle(.secondary).padding(.bottom, 4)
                    Text(emptyText).font(TrackFont.emphasis)
                    if library.filter.isEmpty && library.items.isEmpty {
                        GhostButton(L("找歌"), symbol: .search, action: onInbox)
                    }
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table(list)
            }
        }
    }

    private var rows: [LibraryEntry] {
        let list = library.visible.map { item in
            let file = library.audio(item), track = file.flatMap { library.local[$0] }
            return LibraryEntry(item: item, present: file != nil, seconds: track?.seconds ?? 0, size: track?.stamp.size ?? 0, kind: file?.pathExtension.uppercased() ?? "")
        }
        guard let comparator = sort.comparator(reversed: reversed) else { return list }
        return sorted.rows(list, by: [comparator])
    }

    private func sortMenu(short: Bool) -> some View {
        Menu {
            Picker(L("排序方式"), selection: $sort) {
                ForEach(SongSort.allCases, id: \.self) { field in Text(InterfaceLanguage.shared.text(field.rawValue)).tag(field) }
            }
            .pickerStyle(.inline)
            Divider()
            Toggle(L("倒序"), isOn: $reversed).disabled(sort == .original)
        } label: {
            HStack(spacing: 6) {
                Glyph(sort == .original ? .order : reversed ? .descending : .ascending)
                if !short { Text(InterfaceLanguage.shared.text(sort.rawValue)) }
            }
            .font(TrackFont.detail)
            .foregroundStyle(.secondary)
            .padding(.horizontal, short ? 8 : 12)
            .frame(height: 30)
            .contentShape(.capsule)
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
        .fixedSize().pointerStyle(.link).help(L("排序方式"))
        .accessibilityLabel(L("排序方式")).accessibilityValue(InterfaceLanguage.shared.text(sort.rawValue) + (reversed ? L("，倒序") : ""))
        .onChange(of: sort) { reversed = false }
    }

    private func edges(of id: UUID, in list: [LibraryEntry]) -> RowEdges? {
        let chosen = library.selection
        guard chosen.contains(id) else { return nil }
        guard chosen.count > 1, let place = list.firstIndex(where: { $0.id == id }) else { return RowEdges() }
        return RowEdges(above: place > 0 && chosen.contains(list[place - 1].id), below: place + 1 < list.count && chosen.contains(list[place + 1].id))
    }

    // One native column preserves multi-selection, keyboard navigation and drag-and-drop
    // without reserving half the window for artist and album cells that are often empty.
    private func table(_ list: [LibraryEntry]) -> some View {
        let items = list.map(\.item)
        return Table(of: LibraryEntry.self, selection: $library.selection) {
            TableColumn(L("歌曲")) { row in
                SongLine(selected: library.selection.contains(row.id)) { columns, hover in
                    TitleCell(row: row, detail: row.detail(beside: columns), picture: library.picture(row.item), state: state(row.item), hover: hover) { model.play(row.item, in: items) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if columns.tags {
                        Group {
                            Text(row.tags).frame(width: columns.tagWidth, alignment: .leading).help(row.tags)
                            if columns.source { Text(row.source).frame(width: SongColumns.sourceWidth, alignment: .leading) }
                            if columns.file { Text(row.file).frame(width: SongColumns.fileWidth, alignment: .leading) }
                            if columns.added { Text(row.added).monospacedDigit().frame(width: SongColumns.addedWidth, alignment: .leading) }
                        }
                        .font(TrackFont.detail).foregroundStyle(.secondary).lineLimit(1)
                    }
                    lengthCell(row).fixedSize().frame(minWidth: SongColumns.lengthWidth, alignment: .trailing)
                } actions: {
                    roundMenu(.more, L("歌曲操作")) { songMenu([row.id], in: items) }
                }
                .downloadProgress(model.activeItem == row.id ? model.progress : nil)
                .rowInk(chosen: edges(of: row.id, in: list))
            }
        } rows: {
            ForEach(list) { row in
                TableRow(row).itemProvider { NSItemProvider(object: row.id.uuidString as NSString) }
            }
            .dropDestination(for: String.self) { place, ids in reorder(ids, to: place, in: list) }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .tableColumnHeaders(.hidden)
        .padding(.horizontal, 6)
        .scrollContentBackground(.hidden)
        .font(TrackFont.body)
        .contextMenu(forSelectionType: UUID.self) { songMenu($0, in: list.map(\.item)) } primaryAction: { ids in
            if let item = items.first(where: { ids.contains($0.id) }) { start(item, in: items) }
        }
        .onKeyPress(.space) {
            guard let item = current else { return .ignored }
            start(item, in: items)
            return .handled
        }
        .onDeleteCommand {
            let chosen = Set(library.chosen)
            if let id = openList?.id { attempt { try library.take(chosen, from: id) } } else { removing = chosen }
        }
    }

    @ViewBuilder
    private func lengthCell(_ row: LibraryEntry) -> some View {
        Group {
            if model.activeItem == row.id {
                DownloadMeter(progress: model.progress)
            } else if row.present {
                Text(LocalTrack.formatDuration(row.seconds) ?? "").monospacedDigit().foregroundStyle(.secondary)
            } else {
                GhostIconButton(symbol: .download, help: row.item.missingLabel + L("，点一下下载"), size: 14) { download(row.item) }.disabled(!canFetch(row.item))
            }
        }
        .font(TrackFont.detail)
    }

    /// Songs dragged inside a playlist. The place only means something in the playlist's own order.
    private func reorder(_ ids: [String], to place: Int, in list: [LibraryEntry]) {
        guard let id = openList?.id, sort == .original, library.filter.isEmpty else { return }
        let songs = Set(ids.compactMap(UUID.init))
        attempt { try library.move(songs, before: list.indices.contains(place) ? list[place].id : nil, in: id) }
    }

    private var emptyText: String {
        if !library.filter.isEmpty { return L("没有找到歌曲") }
        if library.items.isEmpty { return L("曲库为空") }
        if library.scope == .missing { return L("已全部下载") }
        return L("拖入歌曲以加入歌单")
    }

    private func summary(_ list: [LibraryEntry]) -> String {
        [L("\(list.count) 首"), LocalTrack.formatDuration(list.reduce(0) { $0 + $1.seconds }) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private func listActions(_ list: [LibraryEntry], short: Bool) -> some View {
        let playable = list.filter(\.present).map(\.item), missing = list.filter { !$0.present && model.isDirect($0.item) }.map(\.item)
        if library.scope != .missing {
            Button { player.play(playable.compactMap(model.tune)) } label: { Label { Text(L("播放")) } icon: { Glyph(.play) } }
                .buttonStyle(PanelButtonStyle(prominent: true)).fixedSize().disabled(playable.isEmpty)
            modeMenu(short: short)
        }
        if !missing.isEmpty && library.scope != .all {
            action(downloadTitle(missing.count), .downloadPlain, short: true) { model.fetch(missing) }
                .disabled(!canQueue)
        }
    }

    /// How "播放" goes through the list. The button by the player shows and sets the same.
    private func modeMenu(short: Bool) -> some View {
        Menu { PlayModes(player: player) } label: {
            HStack(spacing: 6) {
                Glyph(player.mode.symbol)
                if !short { Text(player.mode.title).font(TrackFont.emphasis) }
                Glyph(.expand, size: 12).foregroundStyle(.secondary)
            }
            .padding(.horizontal, short ? 9 : 12).frame(height: 30).contentShape(.capsule)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().controlGlass()
        .pointerStyle(.link).help(L("播放顺序")).accessibilityLabel(L("播放顺序")).accessibilityValue(player.mode.title)
    }

    private func downloadTitle(_ count: Int) -> String {
        count > settings.maxBatchSize ? L("下载前 \(settings.maxBatchSize) 首") : L("下载 \(count) 首")
    }

    @ViewBuilder
    private func action(_ title: String, _ symbol: CrateIcon, short: Bool, _ body: @escaping () -> Void) -> some View {
        let button = Button(action: body) { Label { Text(title) } icon: { Glyph(symbol) } }.buttonStyle(PanelButtonStyle(glass: true)).fixedSize().help(title)
        if short { button.labelStyle(.iconOnly) } else { button }
    }

    private func state(_ item: Favorite) -> Player.State { player.state(of: library.audio(item).map(Tune.Source.file), song: item.id) }

    private func start(_ item: Favorite, in list: [Favorite]) {
        if library.audio(item) != nil { model.play(item, in: list) } else if canFetch(item) { download(item) }
    }

    /// Only a search needs the panel.
    private func download(_ item: Favorite) {
        if !model.isDirect(item) { onInbox() }
        model.fetch(item, expanded: onInbox)
    }

    @ViewBuilder
    private func songMenu(_ ids: Set<UUID>, in list: [Favorite]) -> some View {
        let chosen = list.filter { ids.contains($0.id) }
        if chosen.count == 1, let item = chosen.first {
            if library.audio(item) != nil {
                Button(state(item).isOn ? L("暂停") : L("播放")) { model.play(item, in: list) }
            }
            if library.needsDownload(item) { Button(L("下载")) { download(item) }.disabled(!canFetch(item)) }
            Divider()
            playlistMenu(chosen.map(\.id))
            Divider()
            songActions(item)
        } else if !chosen.isEmpty {
            let missing = chosen.filter { library.audio($0) == nil && model.isDirect($0) }
            if !missing.isEmpty { Button(downloadTitle(missing.count)) { model.fetch(missing) }.disabled(!canQueue) }
            playlistMenu(chosen.map(\.id))
            Divider()
            Button(L("识别 \(chosen.count) 首的艺人和标签")) { model.findTags(of: chosen.map(\.id)) }.disabled(!model.canTag)
            Button(L("从曲库移除 \(chosen.count) 首…"), role: .destructive) { removing = Set(chosen.map(\.id)) }
        }
    }

    @ViewBuilder
    private func playlistMenu(_ ids: [UUID]) -> some View {
        Menu(L("加入歌单")) { playlistChoices(ids) }
        if let list = openList { Button(L("从「\(list.name)」移出")) { attempt { try library.take(Set(ids), from: list.id) } } }
    }

    @ViewBuilder
    private func playlistChoices(_ ids: [UUID]) -> some View {
        ForEach(library.playlists) { list in
            Button(list.name) { attempt { try library.put(ids, in: list.id) } }.disabled(Set(list.songs).isSuperset(of: ids))
        }
        if !library.playlists.isEmpty { Divider() }
        Button(L("新建歌单…")) { newPlaylist(ids) }
    }

    @ViewBuilder
    private func songActions(_ item: Favorite) -> some View {
        Button(item.recording == nil && library.audio(item) == nil ? L("找一个版本…") : L("更换版本…")) { change(item) }.disabled(!canDownload)
        if SavedReference(item) != nil { Button(L("找类似的歌…")) { onSimilar(item) }.disabled(model.working) }
        Divider()
        if !showsInfo {
            Button(L("显示歌曲信息")) {
                library.selection = [item.id]
                showsInfo = true
            }
        }
        Button(L("编辑信息…")) { editing = item }
        Button(item.tagged ? L("重新识别艺人和标签") : L("识别艺人和标签")) { model.findTags(of: [item.id]) }.disabled(!model.canTag || model.tagging.contains(item.id))
        if let url = item.primaryURL { Button(L("复制链接")) { copyAddress(url) } }
        if let file = library.audio(item) { Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
        Button(L("关联本地文件…")) { attempt { try relink(item, nil, in: library) } }
        ForEach(item.files ?? [], id: \.self) { detachButton($0, of: item) }
        if item.recording != nil && !item.sources.isEmpty {
            Button(L("去掉版本链接")) {
                var updated = item
                updated.recording = nil
                attempt { try library.edit(updated, from: item) }
            }
        }
        Divider()
        Button(L("从曲库移除…"), role: .destructive) { removing = [item.id] }
    }

    private func change(_ item: Favorite) {
        onInbox()
        model.change(item)
    }

    // MARK: One song

    private func inspector(width: Double) -> some View {
        VStack(spacing: 0) {
            WindowDragArea().frame(height: 22)
            ZStack { about(width: width) }.moves(Motion.fade, with: current?.id)
        }
    }

    @ViewBuilder
    private func about(width: Double) -> some View {
        if let item = current {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    CoverButton(picture: library.picture(item), width: width - 32, height: ((width - 32) * 9 / 16).rounded(), radius: 14, state: state(item),
                                enabled: library.audio(item) != nil, label: L("播放")) { model.play(item, in: rows.map(\.item)) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(TrackFont.emphasis).lineLimit(4).textSelection(.enabled)
                        let byline = [item.artist, item.album].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !byline.isEmpty { Text(byline).font(TrackFont.body).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled) }
                    }
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 8) {
                            mainButton(item)
                            roundMenu(.addToPlaylist, L("加入歌单")) { playlistChoices([item.id]) }.controlGlass(in: .circle)
                            roundMenu(.more, L("更多操作")) { songActions(item) }.controlGlass(in: .circle)
                        }
                    }
                    TagsField(item: item, model: model, library: library) { failure = $0 }
                    VStack(spacing: 10) {
                        facts(item)
                        NoteField(item: item, library: library) { failure = $0 }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(item.id)
            .transition(.opacity)
        } else {
            VStack(spacing: 12) {
                let chosen = library.chosen
                Text(chosen.isEmpty ? L("选一首歌查看信息") : L("已选 \(chosen.count) 首")).foregroundStyle(.secondary)
                if chosen.count > 1 {
                    Menu(L("加入歌单")) { playlistChoices(rows.map(\.id).filter(Set(chosen).contains)) }
                        .menuStyle(.button).buttonStyle(PanelButtonStyle(glass: true)).menuIndicator(.hidden).fixedSize()
                }
            }
            .font(TrackFont.body)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
        }
    }

    private func mainButton(_ item: Favorite) -> some View {
        let state = state(item), fetching = model.activeItem == item.id, missing = library.needsDownload(item)
        return Button {
            if missing { download(item) } else { model.play(item, in: rows.map(\.item)) }
        } label: {
            Label { Text(fetching ? L("正在下载…") : missing ? L("下载") : state.isOn ? L("暂停") : L("播放")) }
                icon: { Glyph(missing ? .download : state.isOn ? .pause : .play) }
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(PanelButtonStyle(prominent: true))
        .disabled(missing && !canDownload)
    }

    private func roundMenu<Content: View>(_ symbol: CrateIcon, _ label: String, @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            Glyph(symbol).frame(width: 30, height: 30)
                .foregroundStyle(.secondary).contentShape(.circle)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .pointerStyle(.link).help(label).accessibilityLabel(label)
    }

    /// A click on a line does what it is there for. The rest is in its context menu and in "更多操作".
    private func facts(_ item: Favorite) -> some View {
        Card {
            if let url = item.recording {
                FactRow(label: L("版本"), value: Discovery.from(url.absoluteString)?.platform ?? url.host ?? L("网页"), symbol: .external, help: L("打开 ") + url.absoluteString) {
                    NSWorkspace.shared.open(url)
                } menu: {
                    linkMenu(url)
                    Button(L("更换版本…")) { change(item) }.disabled(!canDownload)
                }
            } else {
                FactRow(label: L("版本"), value: L("没有链接"), title: L("查找"), help: L("找一个能下载的版本"), enabled: canDownload) { change(item) }
            }
            ForEach(Array(item.sources.enumerated()), id: \.offset) { _, source in
                CardDivider(inset: FactRow<EmptyView>.inset)
                let value = [source.platform, source.seconds.map(Discovery.clock) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if let url = source.destination {
                    FactRow(label: L("来源"), value: value, detail: item.remark(of: source), symbol: .external, help: L("打开 ") + url.absoluteString) {
                        NSWorkspace.shared.open(url)
                    } menu: { linkMenu(url) }
                } else {
                    FactRow(label: L("来源"), value: value, detail: item.remark(of: source))
                }
            }
            ForEach(item.files ?? [], id: \.self) { file in
                CardDivider(inset: FactRow<EmptyView>.inset)
                if fm.fileExists(atPath: file.path) {
                    FactRow(label: L("文件"), value: describe(file), symbol: .folder, help: L("在访达中显示 ") + file.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    } menu: { detachButton(file, of: item) }
                } else {
                    FactRow(label: L("文件"), value: L("找不到文件"), title: L("定位"), warning: true, help: file.path) {
                        attempt { try relink(item, file, in: library) }
                    } menu: { detachButton(file, of: item) }
                }
            }
            CardDivider(inset: FactRow<EmptyView>.inset)
            FactRow(label: L("加入"), value: item.created.formatted(.dateTime.year().month().day().locale(InterfaceLanguage.shared.locale)),
                    help: item.created.formatted(date: .long, time: .shortened))
        }
    }

    @ViewBuilder
    private func linkMenu(_ url: URL) -> some View {
        Button(L("打开链接")) { NSWorkspace.shared.open(url) }
        Button(L("复制链接")) { copyAddress(url) }
    }

    /// A file inside the folder would come straight back with the next scan.
    @ViewBuilder
    private func detachButton(_ file: URL, of item: Favorite) -> some View {
        if !fm.fileExists(atPath: file.path) || !file.path.hasPrefix(library.folder.path + "/") {
            Button(L("解除「\(file.lastPathComponent)」的关联")) {
                var updated = item
                updated.files = (item.files ?? []).filter { $0 != file }
                attempt { try library.edit(updated, from: item) }
                Task { await library.sync() }
            }
        }
    }

    private func describe(_ file: URL) -> String {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        return [file.pathExtension.uppercased(), size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Parts

private func copyAddress(_ url: URL) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(url.absoluteString, forType: .string)
}

/// Choose a file on the disk for a song, in place of one that is gone or as another one.
@MainActor private func relink(_ item: Favorite, _ previous: URL?, in library: TrackCollection) throws {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.audio, .movie]
    guard inFront(panel.runModal) == .OK, let url = panel.url?.canonical else { return }
    var updated = item
    updated.files = (item.files ?? []).filter { $0 != previous }
    if updated.files?.contains(url) != true { updated.files?.append(url) }
    try library.edit(updated, from: item)
    Task { await library.sync() }
}

struct SidebarRow: View {
    let title: String
    /// nil for the note that stands for songs.
    let symbol: CrateIcon?
    var count = 0
    let selected: Bool
    /// Where the rows of a column share the mark that slides to the chosen one.
    let marks: Namespace.ID
    let action: () -> Void
    var drop: (([UUID]) -> Void)?
    @State private var hover = false
    @State private var targeted = false

    var body: some View {
        let row = Button(action: action) {
            HStack(spacing: 8) {
                Group {
                    if let symbol { Glyph(symbol, size: 16) } else { SongNote().frame(width: 13, height: 13) }
                }
                .foregroundStyle(selected ? .primary : .secondary).frame(width: 16)
                Text(title).font(TrackFont.body).lineLimit(1)
                Spacer(minLength: 0)
                if count > 0 { Text("\(count)").font(TrackFont.detail).monospacedDigit().foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background {
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                shape.fill(Color.ink.opacity(targeted ? 0.24 : hover && !selected ? 0.05 : 0))
                    .moves(Motion.hover, with: hover)
                    .moves(Motion.hover, with: targeted)
                if selected { shape.fill(Color.ink.opacity(0.1)).matchedGeometryEffect(id: "mark", in: marks) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .onHover { hover = $0 }
        .help(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        if let drop {
            row.dropDestination(for: String.self) { ids, _ in
                let songs = ids.compactMap(UUID.init)
                if !songs.isEmpty { drop(songs) }
                return !songs.isEmpty
            } isTargeted: { targeted = $0 }
        } else { row }
    }
}

private struct RenameField: View {
    let list: Playlist
    let library: TrackCollection
    /// Called with what went wrong, if anything did.
    let done: (String?) -> Void
    @State private var name: String
    @FocusState private var focused: Bool
    @State private var finished = false

    init(list: Playlist, library: TrackCollection, done: @escaping (String?) -> Void) {
        self.list = list
        self.library = library
        self.done = done
        _name = State(initialValue: list.name)
    }

    var body: some View {
        TextField(L("歌单名称"), text: $name)
            .textFieldStyle(.plain).font(TrackFont.body).focused($focused)
            .padding(.horizontal, 10).frame(height: 34)
            .background(Color.ink.opacity(0.14), in: .rect(cornerRadius: 10))
            .onAppear { focused = true }
            // The library keeps it, so that it is saved when the catalog is switched or the app ends.
            .onChange(of: name) { library.write(name: name, for: list.id) }
            .onSubmit { finish() }
            .onExitCommand {
                library.write(name: nil, for: list.id)
                finish()
            }
            .onChange(of: focused) { _, now in if !now { finish() } }
            .onDisappear { finish() }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        do {
            try library.saveName()
            done(nil)
        } catch {
            library.write(name: nil, for: list.id)
            done(error.localizedDescription)
        }
    }
}

/// A song in the table, with what its columns are sorted by.
private struct LibraryEntry: Identifiable, Equatable {
    let item: Favorite
    let present: Bool
    let seconds: Double
    let size: Int
    let kind: String
    var id: UUID { item.id }
    var title: String { item.title }
    var artist: String { item.artist }
    var album: String { item.album }
    var created: Date { item.created }
    var tags: String { item.tags.map(\.name).joined(separator: "、") }
    var source: String { item.recording.flatMap(Video.init)?.site.name ?? item.sources.first?.platform ?? "" }
    var file: String { present ? [kind, size > 0 ? size.formatted(.byteCount(style: .file)) : ""].filter { !$0.isEmpty }.joined(separator: " · ") : "" }
    var added: String { created.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(InterfaceLanguage.shared.locale)) }

    /// Below the title: who and which album, then what has no column of its own.
    func detail(beside columns: SongColumns) -> String {
        let credits = [artist, album].filter { !$0.isEmpty && $0 != title }
        let rest = columns.tags ? [] : item.tags.isEmpty ? credits.isEmpty ? [source] : [] : [item.tags.prefix(3).map(\.name).joined(separator: "、")]
        return (credits + rest).filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// What there is room for beside the title. The songs' panels at the sides may leave little of the window.
private struct SongColumns: Equatable {
    static let sourceWidth: CGFloat = 60, fileWidth: CGFloat = 98, addedWidth: CGFloat = 78, lengthWidth: CGFloat = 40
    static let spacing: CGFloat = 10, inset: CGFloat = 22, trailing = inset + 30 + spacing
    let tags: Bool, source: Bool, added: Bool, file: Bool
    let tagWidth: CGFloat

    init(width: CGFloat) {
        tags = width >= 520
        source = width >= 600
        added = width >= 690
        file = width >= 860
        tagWidth = min(280, max(120, width * 0.22))
    }
}

private enum SongSort: String, CaseIterable {
    case original = "默认顺序", title = "歌名", artist = "艺人", album = "专辑", source = "来源", added = "加入日期", duration = "时长"

    func comparator(reversed: Bool) -> KeyPathComparator<LibraryEntry>? {
        let order: SortOrder = reversed ? .reverse : .forward
        switch self {
        case .original: return nil
        case .title: return KeyPathComparator(\.title, order: order)
        case .artist: return KeyPathComparator(\.artist, order: order)
        case .album: return KeyPathComparator(\.album, order: order)
        case .source: return KeyPathComparator(\.source, order: order)
        case .added: return KeyPathComparator(\.created, order: order)
        case .duration: return KeyPathComparator(\.seconds, order: order)
        }
    }
}

/// Thousands of names take a while to sort, so that is only done again when the list or the order has changed.
private final class SortedEntries {
    private var list = [LibraryEntry](), order = [KeyPathComparator<LibraryEntry>](), sorted = [LibraryEntry]()

    func rows(_ list: [LibraryEntry], by order: [KeyPathComparator<LibraryEntry>]) -> [LibraryEntry] {
        if order != self.order || list != self.list {
            sorted = list.sorted(using: order)
            self.list = list
            self.order = order
        }
        return sorted
    }
}

/// Reserve the action width so hovering never changes the title or shifts a time label.
/// The table doesn't draw its rows anew when only their width changes, so each finds out itself what it has room for.
private struct SongLine<Content: View, Actions: View>: View {
    let selected: Bool
    @ViewBuilder let content: (SongColumns, _ hover: Bool) -> Content
    @ViewBuilder let actions: Actions
    @State private var hover = false

    var body: some View {
        GeometryReader { space in
            HStack(spacing: SongColumns.spacing) {
                content(SongColumns(width: space.size.width + 2 * SongColumns.inset), hover)
                actions.opacity(hover || selected ? 1 : 0).moves(Motion.hover, with: hover)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 48)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

private struct TitleCell: View {
    let row: LibraryEntry
    let detail: String
    let picture: URL?
    let state: Player.State
    let hover: Bool
    let play: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            CoverButton(picture: picture, width: 40, height: 40, radius: 7, state: state, enabled: row.present, near: hover, label: L("播放 ") + row.title, action: play)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).font(TrackFont.body)
                if !detail.isEmpty { Text(detail).font(TrackFont.detail).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
        }
        .help([row.title, detail].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}

/// The picture of a playlist, made of its first songs.
private struct ListCover: View {
    let pictures: [URL]
    let side: CGFloat

    init(pictures: some Sequence<URL>, side: CGFloat) {
        var shown = [URL]()
        for picture in pictures where !shown.contains(picture) {
            shown.append(picture)
            if shown.count == 4 { break }
        }
        self.pictures = shown
        self.side = side
    }

    var body: some View {
        Group {
            if pictures.count == 4 {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    ForEach([0, 2], id: \.self) { row in
                        GridRow { ForEach(row..<row + 2, id: \.self) { picture(pictures[$0], side / 2) } }
                    }
                }
            } else { picture(pictures.first, side) }
        }
        .background(Color.ink.opacity(0.06))
        .clipShape(.rect(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private func picture(_ url: URL?, _ side: CGFloat) -> some View {
        Cover(picture: url, size: 18).frame(width: side, height: side).clipped()
    }
}

/// One thing known about a song. The names, the values and the marks at the end each keep to their own line.
private struct FactRow<Extra: View>: View {
    let label: String
    let value: String
    var detail = ""
    /// What a click does, as a picture, or in words where something is missing.
    var symbol: CrateIcon?
    var title: String?
    var warning = false
    var help = ""
    var enabled = true
    var action: (() -> Void)?
    @ViewBuilder var menu: Extra
    @State private var hover = false

    /// Wide enough for the longest label of the language.
    static var inset: CGFloat { InterfaceLanguage.shared.english ? 70 : 50 }

    var body: some View {
        if let action {
            Button(action: action) { row }
                .buttonStyle(PressStyle(scale: 0.99))
                .disabled(!enabled)
                .pointerStyle(enabled ? .link : .default)
                .onHover { hover = $0 }
                .contextMenu { menu }
                .accessibilityLabel(L("\(label)，\(value)"))
        } else { row }
    }

    private var row: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(label).foregroundStyle(.secondary).lineLimit(1).frame(width: Self.inset - 12, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(value).foregroundStyle(warning ? Color.warning : Color.ink).lineLimit(1)
                if !detail.isEmpty { Text(detail).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 8)
            if let title {
                Text(title).fontWeight(.medium).foregroundStyle(Color.ink.opacity(enabled ? 1 : 0.5))
            } else if let symbol {
                Glyph(symbol, size: 14)
                    .foregroundStyle(hover ? .primary : .secondary)
            }
        }
        .font(TrackFont.detail)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Color.ink.opacity(hover && enabled ? 0.05 : 0))
        .contentShape(Rectangle())
        .moves(Motion.hover, with: hover)
        .help(help)
    }
}

extension FactRow where Extra == EmptyView {
    init(label: String, value: String, detail: String = "", title: String? = nil, help: String = "", enabled: Bool = true, action: (() -> Void)? = nil) {
        self.init(label: label, value: value, detail: detail, title: title, help: help, enabled: enabled, action: action) { EmptyView() }
    }
}

/// Written where it is read, and saved by itself.
/// The tags of a song. A click on one lists the songs that share it.
private struct TagsField: View {
    let item: Favorite
    @ObservedObject var model: Downloader
    @ObservedObject var library: TrackCollection
    let fail: (String) -> Void
    @State private var adding = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Flow {
            ForEach(item.tags, id: \.name) { tag in
                let on = library.filter == tag.name
                Button(tag.name) { library.filter = on ? "" : tag.name }
                    .buttonStyle(ChipStyle(selected: on, fill: 0.06))
                    .lineLimit(1)
                    .help(on ? L("不再按这个标签筛选") : L("筛选有这个标签的歌。右键可以移除"))
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .contextMenu {
                        Button(L("移除标签")) { change { song in song.tags.removeAll { $0.name == tag.name } } }
                    }
                    .transition(.opacity)
            }
            if adding {
                PromptField(prompt: L("标签"), text: $text)
                    .font(TrackFont.detail).focused($focused)
                    .padding(.horizontal, 9).frame(width: 92, height: 24)
                    .background(Color.ink.opacity(0.1), in: .capsule)
                    .onAppear { focused = true }
                    .onSubmit { add(); adding = true; focused = true }
                    .onExitCommand { text = ""; adding = false }
                    .onChange(of: focused) { _, now in if !now { add(); adding = false } }
                    // Another song is picked, or the details are put away. What was typed is for this one.
                    .onDisappear { if library.items.contains(where: { $0.id == item.id }) { add() } }
                    .accessibilityLabel(L("新标签"))
            } else {
                Button { adding = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
                        if item.tags.isEmpty { Text(L("标签")) }
                    }
                }
                .buttonStyle(ChipStyle(selected: false, fill: 0.06)).help(L("添加标签")).accessibilityLabel(L("添加标签"))
            }
            if model.tagging.contains(item.id) {
                Text(L("正在识别…")).font(TrackFont.detail).foregroundStyle(.secondary).frame(height: 24).transition(.opacity)
            } else if !item.tagged && !model.tagProblem.isEmpty {
                Button(L("识别失败，重试")) { model.findTags(of: [item.id]) }
                    .buttonStyle(.plain).font(TrackFont.detail).foregroundStyle(.warning).frame(height: 24).pointerStyle(.link).help(model.tagProblem)
            }
        }
        .moves(with: item.tags)
        .moves(Motion.fade, with: model.tagging)
    }

    private func add() {
        let name = text
        text = ""
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { change { $0.add(tag: name) } }
    }

    private func change(_ body: (inout Favorite) -> Void) {
        var updated = item
        body(&updated)
        do { try library.edit(updated, from: item) } catch { fail(error.localizedDescription) }
    }
}

private struct NoteField: View {
    let item: Favorite
    let library: TrackCollection
    let fail: (String) -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    init(item: Favorite, library: TrackCollection, fail: @escaping (String) -> Void) {
        self.item = item
        self.library = library
        self.fail = fail
        _text = State(initialValue: library.note(of: item))
    }

    var body: some View {
        Card {
            PromptField(prompt: L("备注：用在哪、什么感觉"), text: $text, axis: .vertical)
                .font(TrackFont.detail).lineLimit(3...12).focused($focused)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
                .help(L("之后可以按备注筛选歌曲"))
                .accessibilityLabel(L("备注"))
        }
        .onChange(of: text) { _, now in library.write(now, for: item.id, failed: fail) }
        .onChange(of: focused) { _, now in if !now { save() } }
        .onChange(of: item.note) { _, note in if !focused { text = note } }
        .onDisappear(perform: save)
    }

    private func save() {
        do { try library.saveNote() } catch { fail(error.localizedDescription) }
    }
}

private struct EditFavorite: View {
    @State var draft: Favorite
    let original: Favorite
    let library: TrackCollection
    @Environment(\.dismiss) private var dismiss
    @State private var error = ""
    @State private var link = ""
    @State private var sourceTime = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("编辑信息")).font(.headline)
            Form {
                TextField(L("标题"), text: $draft.title)
                TextField(L("艺人"), text: $draft.artist)
                TextField(L("版本链接"), text: $link, prompt: Text(L("可粘贴对应版本的网页链接")))
                if !draft.sources.isEmpty {
                    TextField(L("首个来源时间"), text: $sourceTime, prompt: Text("03:42"))
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.danger) }
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("保存")) {
                    do {
                        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let source = draft.sources.first {
                            guard sourceTime.isEmpty || sourceTime.wholeMatch(of: /(?:\d{1,2}[:：])?\d{1,3}[:：][0-5]\d/) != nil else {
                                error = L("请输入分:秒或时:分:秒"); return
                            }
                            draft.sources[0] = Discovery(link: source.link, seconds: Discovery.timestamp(sourceTime), caption: source.caption)
                        }
                        if link.isEmpty { draft.recording = nil }
                        else if let url = Discovery.from(link)?.destination {
                            if library.items.contains(where: { $0.id != draft.id && $0.hasRecording(url) }) {
                                error = L("这个版本已在曲库里。两条不能用同一个链接。"); return
                            }
                            draft.recording = url
                        } else { error = L("版本链接需要有效的网页地址"); return }
                        try library.edit(draft, from: original)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 450)
        .onAppear {
            link = draft.recording?.absoluteString ?? ""
            sourceTime = draft.sources.first?.seconds.map(Discovery.clock) ?? ""
        }
    }
}
