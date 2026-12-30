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
    @AppStorage("libraryInfo") private var showsInfo = false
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
        let bar = PlayerBar(player: player)
        ZStack(alignment: .bottom) {
            GeometryReader { space in
                // Keep the song list usable when there is only room for one side panel.
                let both = space.size.width >= 860
                HStack(spacing: 0) {
                    let showSidebar = !showsInfo || both || renaming != nil
                    if showSidebar {
                        sidebar
                            .padding(.bottom, bar.reservedHeight)
                            .frame(width: space.size.width < 800 ? 174 : 188)
                            .background { Rectangle().fill(Color.ink.opacity(0.035)) }
                    }
                    VStack(spacing: 0) {
                        let list = rows
                        header(list)
                            .padding(.leading, showSidebar ? 0 : 74)
                        if let problem = library.problem ?? library.scanProblem { notice(problem) }
                        HStack(spacing: 0) {
                            GeometryReader { songs(list, width: $0.size.width) }
                                .padding(.bottom, bar.reservedHeight)
                            if showsInfo && (both || renaming == nil) {
                                inspector
                                    .padding(.bottom, bar.reservedHeight)
                                    .frame(width: 268)
                                    .background(Color.ink.opacity(0.035), in: .rect(topLeadingRadius: 14))
                            }
                        }
                    }
                }
            }
            bar
        }
        .frame(minWidth: 720, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
        .panelGlass(depth: settings.depth)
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

    // MARK: Header

    private func header(_ list: [LibraryEntry]) -> some View {
        HStack(spacing: 6) {
            if let playlist = openList {
                ListCover(pictures: playlist.songs.lazy.compactMap { id in library.song(id).flatMap(library.picture) }, side: 46)
                    .padding(.trailing, 6)
                    .allowsHitTesting(false)
            }
            let title = openList?.name ?? (library.scope == .missing ? L("未下载") : L("全部歌曲"))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(TrackFont.heading).lineLimit(1).help(title)
                Text(summary(list)).font(TrackFont.detail).monospacedDigit().foregroundStyle(.secondary)
            }
            .allowsHitTesting(false)
            Spacer(minLength: 6)
            if library.syncing { ProgressView().controlSize(.small) }
            DownloadQueueMenu(lib: model)
            filter
            GhostIconButton(symbol: .info, help: showsInfo ? L("收起歌曲信息 (⌘I)") : L("显示歌曲信息 (⌘I)")) { showsInfo.toggle() }
                .background(Color.ink.opacity(showsInfo ? 0.09 : 0), in: .rect(cornerRadius: 7))
                .accessibilityAddTraits(showsInfo ? .isSelected : [])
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
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 120, idealWidth: 180, maxWidth: 208, minHeight: 30)
        .background(Color.ink.opacity(filterFocused ? 0.085 : 0.05), in: .rect(cornerRadius: 9))
        .contentShape(Rectangle())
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
                BrandIcon(size: 22)
                CatalogMenu(library: library, busy: model.working)
            }
            .padding(.leading, 7).padding(.bottom, 8)
            SidebarRow(title: L("歌曲"), symbol: nil, selected: library.scope == .all) { library.scope = .all }
            SidebarRow(title: L("未下载"), symbol: .download, count: library.missingCount,
                       selected: library.scope == .missing) { library.scope = .missing }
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
                                SidebarRow(title: list.name, symbol: nil, selected: library.scope == .playlist(list.id)) {
                                    library.scope = .playlist(list.id)
                                } drop: { ids in
                                    attempt { try library.put(ids, in: list.id) }
                                }
                                .contextMenu {
                                    Button(L("重命名…")) { renaming = list.id }
                                    Button(L("删除歌单…"), role: .destructive) { deletingList = list }
                                }
                            }
                        }
                    }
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

    private func songs(_ list: [LibraryEntry], width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !list.isEmpty || openList != nil {
                HStack(spacing: 6) {
                    if !list.isEmpty { listActions(list, short: width < 460) }
                    if let playlist = openList {
                        roundMenu(.more, L("歌单操作")) {
                            Button(L("重命名…")) { renaming = playlist.id }
                            Button(L("删除歌单…"), role: .destructive) { deletingList = playlist }
                        }
                    }
                    Spacer(minLength: 0)
                    if !list.isEmpty { sortMenu(short: width < 460) }
                }
                .padding(.leading, 22).padding(.trailing, 16).padding(.bottom, 6)
            }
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
            let file = library.audio(item)
            return LibraryEntry(item: item, present: file != nil, seconds: file.flatMap { library.local[$0]?.seconds } ?? 0)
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
            .padding(.horizontal, 6)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
        .fixedSize().pointerStyle(.link).help(L("排序方式"))
        .accessibilityLabel(L("排序方式")).accessibilityValue(InterfaceLanguage.shared.text(sort.rawValue) + (reversed ? L("，倒序") : ""))
        .onChange(of: sort) { reversed = false }
    }

    // One native column preserves multi-selection, keyboard navigation and drag-and-drop
    // without reserving half the window for artist and album cells that are often empty.
    private func table(_ list: [LibraryEntry]) -> some View {
        let items = list.map(\.item)
        return Table(of: LibraryEntry.self, selection: $library.selection) {
            TableColumn(L("歌曲")) { row in
                SongLine(selected: library.selection.contains(row.id)) {
                    TitleCell(row: row, picture: library.picture(row.item), state: state(row.item)) { model.play(row.item, in: items) }
                    Spacer(minLength: 0)
                    lengthCell(row).fixedSize()
                } actions: {
                    roundMenu(.more, L("歌曲操作")) { songMenu([row.id], in: items) }
                }
                .rowInk()
                .downloadProgress(model.activeItem == row.id ? model.progress : nil)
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
            Button { play(playable) } label: { Label { Text(L("播放")) } icon: { Glyph(.play) } }
                .buttonStyle(PanelButtonStyle(prominent: true)).fixedSize().disabled(playable.isEmpty)
            action(L("随机播放"), .shuffle, short: short) { play(playable.shuffled()) }.disabled(playable.isEmpty)
        }
        if !missing.isEmpty && library.scope != .all {
            action(downloadTitle(missing.count), .download, short: true) { model.fetch(missing) }
                .disabled(!canQueue)
        }
    }

    private func downloadTitle(_ count: Int) -> String {
        count > settings.maxBatchSize ? L("下载前 \(settings.maxBatchSize) 首") : L("下载 \(count) 首")
    }

    @ViewBuilder
    private func action(_ title: String, _ symbol: CrateIcon, short: Bool, _ body: @escaping () -> Void) -> some View {
        let button = Button(action: body) { Label { Text(title) } icon: { Glyph(symbol) } }.fixedSize().help(title)
        if short { button.labelStyle(.iconOnly) } else { button }
    }

    private func play(_ list: [Favorite]) {
        let tunes = list.compactMap(model.tune)
        if let first = tunes.first { player.play(first, in: tunes) }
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
        if let url = item.primaryURL { Button(L("复制链接")) { copyAddress(url) } }
        if let file = library.audio(item) { Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
        Button(L("关联本地文件…")) { attempt { try relink(item, nil, in: library) } }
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

    @ViewBuilder
    private var inspector: some View {
        if let item = current {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    CoverButton(picture: library.picture(item), width: 236, height: 133, radius: 14, state: state(item),
                                enabled: library.audio(item) != nil, label: L("播放")) { model.play(item, in: rows.map(\.item)) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(TrackFont.emphasis).lineLimit(4).textSelection(.enabled)
                        let byline = [item.artist, item.album].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !byline.isEmpty { Text(byline).font(TrackFont.body).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled) }
                    }
                    HStack(spacing: 6) {
                        mainButton(item)
                        roundMenu(.addToPlaylist, L("加入歌单")) { playlistChoices([item.id]) }
                        roundMenu(.more, L("更多操作")) { songActions(item) }
                    }
                    facts(item)
                    NoteField(item: item, library: library) { failure = $0 }
                }
                .padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(item.id)
        } else {
            VStack(spacing: 12) {
                let chosen = library.chosen
                Text(chosen.isEmpty ? L("选一首歌查看信息") : L("已选 \(chosen.count) 首")).foregroundStyle(.secondary)
                if chosen.count > 1 {
                    Menu(L("加入歌单")) { playlistChoices(rows.map(\.id).filter(Set(chosen).contains)) }
                        .menuStyle(.button).fixedSize()
                }
            }
            .font(TrackFont.body)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            Glyph(symbol, size: 18).frame(width: 28, height: 28)
                .foregroundStyle(.secondary).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .pointerStyle(.link).help(label).accessibilityLabel(label)
    }

    private func facts(_ item: Favorite) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            FactRow(label: L("版本"), value: item.recording.map { Discovery.from($0.absoluteString)?.platform ?? $0.host ?? L("网页") } ?? L("没有链接"),
                    help: item.recording?.absoluteString ?? "") {
                if let url = item.recording { LinkActions(address: url) }
                Button(item.recording == nil ? L("查找") : L("更换")) { change(item) }.controlSize(.small).disabled(!canDownload)
            }
            ForEach(Array(item.sources.enumerated()), id: \.offset) { _, source in
                FactRow(label: L("来源"), value: [source.platform, source.seconds.map(Discovery.clock) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                        detail: source.caption, help: source.destination?.absoluteString ?? "") {
                    if let url = source.destination { LinkActions(address: url) }
                }
            }
            ForEach(item.files ?? [], id: \.self) { file in
                let present = fm.fileExists(atPath: file.path)
                FactRow(label: L("文件"), value: present ? describe(file) : L("找不到文件"), warning: !present, help: file.path) {
                    if present {
                        GhostIconButton(symbol: .folder, help: L("在访达中显示"), size: 12) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    } else {
                        Button(L("定位…")) { attempt { try relink(item, file, in: library) } }.controlSize(.small)
                    }
                    // A file inside the folder would come straight back with the next scan.
                    if !present || !file.path.hasPrefix(library.folder.path + "/") {
                        GhostIconButton(symbol: .unlink, help: L("解除文件关联，保留原文件"), size: 12) {
                            var updated = item
                            updated.files = (item.files ?? []).filter { $0 != file }
                            attempt { try library.edit(updated, from: item) }
                            Task { await library.sync() }
                        }
                    }
                }
            }
            FactRow(label: L("加入"), value: item.created.formatted(date: .abbreviated, time: .shortened)) { }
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

private struct SidebarRow: View {
    let title: String
    /// nil for the note that stands for songs.
    let symbol: CrateIcon?
    var count = 0
    let selected: Bool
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
            .background(Color.ink.opacity(targeted ? 0.24 : selected ? 0.085 : hover ? 0.045 : 0), in: .rect(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            .background(Color.ink.opacity(0.14), in: .rect(cornerRadius: 8))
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
    var id: UUID { item.id }
    var title: String { item.title }
    var artist: String { item.artist }
    var album: String { item.album }

    var detail: String {
        let credits = [artist, album].filter { !$0.isEmpty && $0 != title }.joined(separator: " · ")
        if !credits.isEmpty { return credits }
        return item.recording.flatMap(Video.init)?.site.name ?? item.sources.first?.platform ?? ""
    }
}

private enum SongSort: String, CaseIterable {
    case original = "默认顺序", title = "歌名", artist = "艺人", album = "专辑", duration = "时长"

    func comparator(reversed: Bool) -> KeyPathComparator<LibraryEntry>? {
        let order: SortOrder = reversed ? .reverse : .forward
        switch self {
        case .original: return nil
        case .title: return KeyPathComparator(\.title, order: order)
        case .artist: return KeyPathComparator(\.artist, order: order)
        case .album: return KeyPathComparator(\.album, order: order)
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
private struct SongLine<Content: View, Actions: View>: View {
    let selected: Bool
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            content
            actions.opacity(hover || selected ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

private struct TitleCell: View {
    let row: LibraryEntry
    let picture: URL?
    let state: Player.State
    let play: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            CoverButton(picture: picture, width: 40, height: 40, radius: 7, state: state, enabled: row.present, label: L("播放 ") + row.title, action: play)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).font(TrackFont.body)
                if !row.detail.isEmpty { Text(row.detail).font(TrackFont.detail).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
        }
        .frame(height: 48)
        .help([row.title, row.detail].filter { !$0.isEmpty }.joined(separator: "\n"))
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

/// One thing known about a song, with what can be done about it at the end of the line.
private struct FactRow<Actions: View>: View {
    let label: String
    let value: String
    var detail = ""
    var warning = false
    var help = ""
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label).foregroundStyle(.inkMuted).frame(width: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(value).foregroundStyle(warning ? Color.warning : Color.ink).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(TrackFont.detail).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled) }
            }
            .help(help)
            Spacer(minLength: 0)
            HStack(spacing: 0) { actions }.fixedSize().frame(height: 16)
        }
        .font(TrackFont.detail)
    }
}

private struct LinkActions: View {
    let address: URL
    @State private var copied = false

    var body: some View {
        GhostIconButton(symbol: copied ? .check : .copy, help: copied ? L("已复制") : L("复制链接"), size: 11) {
            copyAddress(address)
            copied = true
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { copied = false }
        }
        GhostIconButton(symbol: .external, help: L("打开链接"), size: 11) { NSWorkspace.shared.open(address) }
    }
}

/// Written where it is read, and saved by itself.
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
        VStack(alignment: .leading, spacing: 7) {
            Text(L("备注")).font(TrackFont.detail).foregroundStyle(.inkMuted)
            PromptField(prompt: L("用在哪、什么感觉，之后能搜到"), text: $text, axis: .vertical)
                .font(TrackFont.body).lineLimit(3...12).focused($focused)
                .padding(10)
                .background(Color.ink.opacity(0.05), in: .rect(cornerRadius: 10))
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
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
