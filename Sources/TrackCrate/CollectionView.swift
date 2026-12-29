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
    let onSettings: () -> Void
    let onClose: () -> Void
    @State private var failure: String?
    @State private var editing: Favorite?
    @State private var removing = Set<UUID>()
    @State private var deletingList: Playlist?
    @State private var renaming: UUID?
    @State private var order = [KeyPathComparator<LibraryEntry>]()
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
        VStack(spacing: 0) {
            header
            if let problem = library.problem ?? library.scanProblem { notice(problem) }
            GeometryReader { space in
                HStack(spacing: 0) {
                    // A small window has room for one of the two beside the songs. A playlist is named in the sidebar.
                    let both = space.size.width >= 860
                    if !showsInfo || both || renaming != nil {
                        sidebar.frame(width: 184).background(Color.ink.opacity(0.035), in: .rect(topTrailingRadius: 14, style: .continuous))
                    }
                    GeometryReader { songs(width: $0.size.width) }
                    if showsInfo && (both || renaming == nil) {
                        inspector.frame(width: 268).background(Color.ink.opacity(0.035), in: .rect(topLeadingRadius: 14, style: .continuous))
                    }
                }
            }
            if player.tune != nil || player.error != nil {
                PlayerBar(player: player, wide: true).padding(.leading, 18).padding(.trailing, 16)
            }
        }
        .frame(minWidth: 720, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
        .panelGlass(depth: settings.depth)
        .buttonStyle(PanelButtonStyle())
        .tint(Color.ink)
        .alert("操作失败", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好") { failure = nil }
        } message: { Text(failure ?? "") }
        .alert(removing.count > 1 ? "从曲库移除 \(removing.count) 首歌？" : "从曲库移除这首歌？",
               isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } })) {
            Button("取消", role: .cancel) { }
            Button("移除", role: .destructive) {
                let ids = removing
                attempt { try library.remove(ids) }
            }
        } message: {
            Text("歌名、链接、来源和备注会一起移除，歌单里也不再有。已下载的文件会留在音乐文件夹里，不再加回曲库。")
        }
        .alert("删除歌单「\(deletingList?.name ?? "")」？", isPresented: Binding(get: { deletingList != nil }, set: { if !$0 { deletingList = nil } }),
               presenting: deletingList) { list in
            Button("取消", role: .cancel) { }
            Button("删除", role: .destructive) { attempt { try library.removePlaylist(list.id) } }
        } message: { _ in Text("里面的歌会留在曲库里。") }
        .sheet(item: $editing) { EditFavorite(draft: $0, original: $0, library: library) }
        .onChange(of: library.file) {
            editing = nil
            removing = []
            deletingList = nil
            renaming = nil
        }
        // Every list opens in its own order.
        .onChange(of: library.scope) { order = [] }
    }

    private func attempt(_ body: () throws -> Void) {
        do { try body() } catch { failure = error.localizedDescription }
    }

    private func notice(_ text: String) -> some View {
        HStack {
            Text(text).font(.system(size: 12)).foregroundStyle(.warning)
            Spacer()
            Button("重试") {
                library.load()
                Task { await library.sync() }
            }.controlSize(.small)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(Color.warning.opacity(0.06))
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 2) {
            Brand()
            Spacer(minLength: 12)
            if library.syncing { ProgressView().controlSize(.small).padding(.trailing, 6) }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                PromptField(prompt: "筛选歌名、来源或备注", text: $library.filter)
                    .font(.system(size: 12)).focused($filterFocused)
                    .onExitCommand { library.filter = "" }
                if !library.filter.isEmpty { ClearButton(help: "清空筛选") { library.filter = "" } }
            }
            .padding(.leading, 10).padding(.trailing, library.filter.isEmpty ? 10 : 0)
            .frame(width: 210, height: 28)
            .background(Color.ink.opacity(0.06), in: .capsule)
            .padding(.trailing, 8)
            .background {
                Button("") { filterFocused = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
            }
            CatalogMenu(library: library, busy: model.working)
            GhostIconButton(symbol: showsInfo ? "info.circle.fill" : "info.circle", help: showsInfo ? "收起歌曲信息 (⌘I)" : "显示歌曲信息 (⌘I)") { showsInfo.toggle() }
                .keyboardShortcut("i")
            GhostIconButton(symbol: "folder", help: "在访达中打开音乐文件夹", action: model.reveal)
            GhostIconButton(symbol: "gearshape", help: "设置 (⌘,)", action: onSettings)
            CloseButton(help: "关闭窗口 (⌘W)", action: onClose).keyboardShortcut("w")
        }
        .imageScale(.small)
        .padding(.leading, 20).padding(.trailing, 16).padding(.top, 13).padding(.bottom, 10)
        .background { WindowDragArea() }
    }

    // MARK: Playlists

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("曲库").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 10).padding(.top, 4).padding(.bottom, 4)
            SidebarRow(title: "歌曲", symbol: nil, color: .pastelRed, count: library.items.count, selected: library.scope == .all) { library.scope = .all }
            SidebarRow(title: "未下载", symbol: "arrow.down.circle", color: .pastelBlue, count: library.missingCount,
                       selected: library.scope == .missing) { library.scope = .missing }
            HStack {
                Text("歌单").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                GhostIconButton(symbol: "plus", help: "新建歌单", size: 12) { newPlaylist([]) }
            }
            .padding(.leading, 10).padding(.top, 10)
            if library.playlists.isEmpty {
                Text("把歌拖到这里，或右键歌曲选“加入歌单”。")
                    .font(.system(size: 11.5)).foregroundStyle(.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.top, 2)
            }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(library.playlists.enumerated()), id: \.element.id) { place, list in
                        if renaming == list.id {
                            RenameField(list: list, library: library) { problem in
                                // Another one may be renamed already.
                                if renaming == list.id { renaming = nil }
                                if let problem { failure = problem }
                            }
                            .id(list.id)
                        } else {
                            SidebarRow(title: list.name, symbol: "music.note.list", color: Playlist.color(at: place), count: list.songs.count, selected: library.scope == .playlist(list.id)) {
                                library.scope = .playlist(list.id)
                            } drop: { ids in
                                attempt { try library.put(ids, in: list.id) }
                            }
                            .contextMenu {
                                Button("重命名…") { renaming = list.id }
                                Button("删除歌单…", role: .destructive) { deletingList = list }
                            }
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: .infinity, alignment: .top)
            // Anywhere below the playlists makes a new one.
            .dropDestination(for: String.self) { ids, _ in
                let songs = ids.compactMap(UUID.init)
                if !songs.isEmpty { newPlaylist(songs) }
                return !songs.isEmpty
            }
            activity
            GhostButton("去找歌", symbol: "plus", action: onInbox).padding(.leading, 2)
        }
        .padding(10)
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
        if model.working {
            HStack(spacing: 7) {
                ProgressView().controlSize(.mini)
                Text(model.status).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                Spacer(minLength: 0)
                DownloadQueueMenu(lib: model)
                GhostIconButton(symbol: "stop.circle", help: "停止任务", size: 12) { model.stop() }.disabled(model.stopping)
            }
            .padding(.leading, 8)
        } else if let problem = !model.fetchProblem.isEmpty ? model.fetchProblem : model.results.isEmpty ? model.entries.first(where: \.failed)?.text : nil {
            HStack(alignment: .top, spacing: 0) {
                Text(problem).font(.system(size: 11.5)).foregroundStyle(.warning).lineLimit(3).help(problem)
                Spacer(minLength: 0)
                CloseButton(help: "关闭") {
                    model.fetchProblem = ""
                    if model.results.isEmpty { model.clear() }
                }.padding(.top, -6)
            }
            .padding(.leading, 8)
        }
    }

    // MARK: Songs

    private func songs(width: CGFloat) -> some View {
        let list = rows
        return VStack(alignment: .leading, spacing: 0) {
            if let playlist = openList { playlistHeader(playlist, list, width: width) } else { listHeader(list) }
            if list.isEmpty {
                ContentUnavailableView {
                    Label(emptyText.title, systemImage: library.filter.isEmpty ? "music.note.list" : "magnifyingglass").font(.system(size: 15, weight: .medium))
                } description: { Text(emptyText.detail).font(.system(size: 12)) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table(list, width: width)
            }
        }
    }

    /// The chosen list in the order of the clicked column.
    private var rows: [LibraryEntry] {
        let list = library.visible.map { item in
            let file = library.audio(item)
            return LibraryEntry(item: item, present: file != nil, seconds: file.flatMap { library.local[$0]?.seconds } ?? 0)
        }
        return order.isEmpty ? list : sorted.rows(list, by: order)
    }

    /// A third click on a column brings the list's own order back.
    private var sorting: Binding<[KeyPathComparator<LibraryEntry>]> {
        Binding(get: { order }, set: { new in
            let again = new.first?.keyPath == order.first?.keyPath && order.first?.order == .reverse
            order = again ? [] : Array(new.prefix(1))
        })
    }

    private func table(_ list: [LibraryEntry], width: CGFloat) -> some View {
        let items = list.map(\.item)
        // Without the length, the margins and the gaps between columns.
        let room = max(160, width - 170), shares = width >= 560 ? (0.5, 0.24, 0.26) : (0.6, 0.4, 0)
        return Table(of: LibraryEntry.self, selection: $library.selection, sortOrder: sorting) {
            TableColumn("歌名", value: \.title) { row in
                TitleCell(row: row, picture: library.picture(row.item), state: state(row.item), byline: width < 440) { model.play(row.item, in: items) }.rowInk()
            }
            .width(min: 110, ideal: room * shares.0)
            if width >= 440 {
                TableColumn("艺人", value: \.artist) { row in Text(row.artist).foregroundStyle(.secondary).lineLimit(1).help(row.artist).rowInk() }
                    .width(min: 70, ideal: room * shares.1)
            }
            if width >= 560 {
                TableColumn("专辑", value: \.album) { row in Text(row.album).foregroundStyle(.secondary).lineLimit(1).help(row.album).rowInk() }
                    .width(min: 70, ideal: room * shares.2)
            }
            TableColumn("时长", value: \.seconds) { row in lengthCell(row).rowInk() }.width(min: 58, ideal: 64, max: 76).alignment(.trailing)
        } rows: {
            ForEach(list) { row in
                TableRow(row).itemProvider { NSItemProvider(object: row.id.uuidString as NSString) }
            }
            .dropDestination(for: String.self) { place, ids in reorder(ids, to: place, in: list) }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .font(.system(size: 12.5))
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
                ProgressView().controlSize(.small)
            } else if row.present {
                Text(LocalTrack.formatDuration(row.seconds) ?? "").monospacedDigit().foregroundStyle(.secondary)
            } else {
                GhostIconButton(symbol: "arrow.down.circle", help: row.item.missingLabel + "，点一下下载", size: 14) { download(row.item) }.disabled(!canFetch(row.item))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Songs dragged inside a playlist. The place only means something in the playlist's own order.
    private func reorder(_ ids: [String], to place: Int, in list: [LibraryEntry]) {
        guard let id = openList?.id, order.isEmpty, library.filter.isEmpty else { return }
        let songs = Set(ids.compactMap(UUID.init))
        attempt { try library.move(songs, before: list.indices.contains(place) ? list[place].id : nil, in: id) }
    }

    private var emptyText: (title: String, detail: String) {
        if !library.filter.isEmpty { return ("没有符合条件的歌", "换个词，或清空筛选。") }
        if library.items.isEmpty { return ("曲库里还没有歌", "在浮窗搜索歌名，或把音频放进音乐文件夹。") }
        if library.scope == .missing { return ("都下载好了", "只记下、还没下载的歌会出现在这里。") }
        return ("歌单是空的", "从“歌曲”把歌拖过来，或右键选“加入歌单”。")
    }

    private func summary(_ list: [LibraryEntry]) -> String {
        ["\(list.count) 首", LocalTrack.formatDuration(list.reduce(0) { $0 + $1.seconds }) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func listHeader(_ list: [LibraryEntry]) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(library.scope == .missing ? "未下载" : "歌曲").font(.system(size: 22, weight: .bold))
                Text(summary(list)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            listActions(list, short: false)
        }
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 10)
    }

    /// The page of a playlist: its picture, its name, and what plays it.
    private func playlistHeader(_ playlist: Playlist, _ list: [LibraryEntry], width: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: 20) {
            ListCover(pictures: playlist.songs.lazy.compactMap { id in library.song(id).flatMap(library.picture) },
                      color: Playlist.color(at: library.playlists.firstIndex { $0.id == playlist.id } ?? 0), side: width < 480 ? 116 : 148)
            VStack(alignment: .leading, spacing: 5) {
                Text("歌单").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                Text(playlist.name).font(.system(size: 26, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7).help(playlist.name)
                Text(summary(list)).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    listActions(list, short: width < 580)
                    roundMenu("ellipsis", "歌单操作") {
                        Button("重命名…") { renaming = playlist.id }
                        Button("删除歌单…", role: .destructive) { deletingList = playlist }
                    }
                }
                .padding(.top, 9)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 16)
    }

    @ViewBuilder
    private func listActions(_ list: [LibraryEntry], short: Bool) -> some View {
        let playable = list.filter(\.present).map(\.item), missing = list.filter { !$0.present && model.isDirect($0.item) }.map(\.item)
        if library.scope != .missing {
            Button("播放", systemImage: "play.fill") { play(playable) }
                .buttonStyle(PanelButtonStyle(prominent: true)).fixedSize().disabled(playable.isEmpty)
            action("随机播放", "shuffle", short: short) { play(playable.shuffled()) }.disabled(playable.isEmpty)
        }
        if !missing.isEmpty && library.scope != .all {
            action(downloadTitle(missing.count), "arrow.down", short: short) { model.fetch(missing) }
                .disabled(!canQueue)
        }
    }

    private func downloadTitle(_ count: Int) -> String {
        count > settings.maxBatchSize ? "下载前 \(settings.maxBatchSize) 首" : "下载 \(count) 首"
    }

    @ViewBuilder
    private func action(_ title: String, _ symbol: String, short: Bool, _ body: @escaping () -> Void) -> some View {
        let button = Button(title, systemImage: symbol, action: body).fixedSize().help(title)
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
        model.fetch(item)
    }

    @ViewBuilder
    private func songMenu(_ ids: Set<UUID>, in list: [Favorite]) -> some View {
        let chosen = list.filter { ids.contains($0.id) }
        if chosen.count == 1, let item = chosen.first {
            if library.audio(item) != nil {
                Button(state(item).isOn ? "暂停" : "播放") { model.play(item, in: list) }
            }
            if library.needsDownload(item) { Button("下载") { download(item) }.disabled(!canFetch(item)) }
            Divider()
            playlistMenu(chosen.map(\.id))
            Divider()
            songActions(item)
        } else if !chosen.isEmpty {
            let missing = chosen.filter { library.audio($0) == nil && model.isDirect($0) }
            if !missing.isEmpty { Button(downloadTitle(missing.count)) { model.fetch(missing) }.disabled(!canQueue) }
            playlistMenu(chosen.map(\.id))
            Divider()
            Button("从曲库移除 \(chosen.count) 首…", role: .destructive) { removing = Set(chosen.map(\.id)) }
        }
    }

    @ViewBuilder
    private func playlistMenu(_ ids: [UUID]) -> some View {
        Menu("加入歌单") { playlistChoices(ids) }
        if let list = openList { Button("从「\(list.name)」移出") { attempt { try library.take(Set(ids), from: list.id) } } }
    }

    @ViewBuilder
    private func playlistChoices(_ ids: [UUID]) -> some View {
        ForEach(library.playlists) { list in
            Button(list.name) { attempt { try library.put(ids, in: list.id) } }.disabled(Set(list.songs).isSuperset(of: ids))
        }
        if !library.playlists.isEmpty { Divider() }
        Button("新建歌单…") { newPlaylist(ids) }
    }

    @ViewBuilder
    private func songActions(_ item: Favorite) -> some View {
        Button(item.recording == nil && library.audio(item) == nil ? "找一个版本…" : "更换版本…") { change(item) }.disabled(!canDownload)
        if SavedReference(item) != nil { Button("找类似的歌…") { onSimilar(item) }.disabled(model.working) }
        Divider()
        if !showsInfo {
            Button("显示歌曲信息") {
                library.selection = [item.id]
                showsInfo = true
            }
        }
        Button("编辑信息…") { editing = item }
        if let url = item.primaryURL { Button("复制链接") { copyAddress(url) } }
        if let file = library.audio(item) { Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
        Button("关联本地文件…") { attempt { try relink(item, nil, in: library) } }
        if item.recording != nil && !item.sources.isEmpty {
            Button("去掉版本链接") {
                var updated = item
                updated.recording = nil
                attempt { try library.edit(updated, from: item) }
            }
        }
        Divider()
        Button("从曲库移除…", role: .destructive) { removing = [item.id] }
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
                                enabled: library.audio(item) != nil, label: "播放") { model.play(item, in: rows.map(\.item)) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.system(size: 16, weight: .semibold)).lineLimit(4).textSelection(.enabled)
                        let byline = [item.artist, item.album].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !byline.isEmpty { Text(byline).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled) }
                    }
                    HStack(spacing: 6) {
                        mainButton(item)
                        roundMenu("text.badge.plus", "加入歌单") { playlistChoices([item.id]) }
                        roundMenu("ellipsis", "更多操作") { songActions(item) }
                    }
                    Hairline()
                    facts(item)
                    Hairline()
                    NoteField(item: item, library: library) { failure = $0 }
                }
                .padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(item.id)
        } else {
            VStack(spacing: 12) {
                let chosen = library.chosen
                Text(chosen.isEmpty ? "选一首歌查看信息" : "已选 \(chosen.count) 首").foregroundStyle(.secondary)
                if chosen.count > 1 {
                    Menu("加入歌单") { playlistChoices(rows.map(\.id).filter(Set(chosen).contains)) }
                        .menuStyle(.button).fixedSize()
                }
            }
            .font(.system(size: 12.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func mainButton(_ item: Favorite) -> some View {
        let state = state(item), fetching = model.activeItem == item.id, missing = library.needsDownload(item)
        return Button {
            if missing { download(item) } else { model.play(item, in: rows.map(\.item)) }
        } label: {
            Label(fetching ? "正在下载…" : missing ? "下载" : state.isOn ? "暂停" : "播放",
                  systemImage: missing ? "arrow.down" : state.isOn ? "pause.fill" : "play.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(PanelButtonStyle(prominent: true))
        .disabled(missing && !canDownload)
    }

    private func roundMenu<Content: View>(_ symbol: String, _ label: String, @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30)
                .background(Color.ink.opacity(0.07), in: .circle).contentShape(.circle)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .pointerStyle(.link).help(label).accessibilityLabel(label)
    }

    private func facts(_ item: Favorite) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            FactRow(label: "版本", value: item.recording.map { Discovery.from($0.absoluteString)?.platform ?? $0.host ?? "网页" } ?? "没有链接",
                    help: item.recording?.absoluteString ?? "") {
                if let url = item.recording { LinkActions(address: url) }
                Button(item.recording == nil ? "查找" : "更换") { change(item) }.controlSize(.small).disabled(!canDownload)
            }
            ForEach(Array(item.sources.enumerated()), id: \.offset) { _, source in
                FactRow(label: "来源", value: [source.platform, source.seconds.map(Discovery.clock) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                        detail: source.caption, help: source.destination?.absoluteString ?? "") {
                    if let url = source.destination { LinkActions(address: url) }
                }
            }
            ForEach(item.files ?? [], id: \.self) { file in
                let present = fm.fileExists(atPath: file.path)
                FactRow(label: "文件", value: present ? describe(file) : "找不到文件", warning: !present, help: file.path) {
                    if present {
                        GhostIconButton(symbol: "folder", help: "在访达中显示", size: 12) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    } else {
                        Button("定位…") { attempt { try relink(item, file, in: library) } }.controlSize(.small)
                    }
                    // A file inside the folder would come straight back with the next scan.
                    if !present || !file.path.hasPrefix(library.folder.path + "/") {
                        GhostIconButton(symbol: "minus.circle", help: "解除文件关联，保留原文件", size: 12) {
                            var updated = item
                            updated.files = (item.files ?? []).filter { $0 != file }
                            attempt { try library.edit(updated, from: item) }
                            Task { await library.sync() }
                        }
                    }
                }
            }
            FactRow(label: "加入", value: item.created.formatted(date: .abbreviated, time: .shortened)) { }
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
    let symbol: String?
    let color: Color
    let count: Int
    let selected: Bool
    let action: () -> Void
    var drop: (([UUID]) -> Void)?
    @State private var hover = false
    @State private var targeted = false

    var body: some View {
        let row = Button(action: action) {
            HStack(spacing: 8) {
                Group {
                    if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .medium)) } else { SongNote().frame(width: 13, height: 13) }
                }
                .foregroundStyle(color).frame(width: 16)
                Text(title).font(.system(size: 12.5, weight: selected ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.inkMuted)
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(Color.ink.opacity(targeted ? 0.24 : selected ? 0.1 : hover ? 0.05 : 0), in: .rect(cornerRadius: 8))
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
        TextField("歌单名称", text: $name)
            .textFieldStyle(.plain).font(.system(size: 12.5)).focused($focused)
            .padding(.horizontal, 10).frame(height: 30)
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
    var artist: String { item.artist.isEmpty ? item.sources.first?.platform ?? "" : item.artist }
    var album: String { item.album }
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

private struct TitleCell: View {
    let row: LibraryEntry
    let picture: URL?
    let state: Player.State
    /// There is no room for a column with the artist.
    let byline: Bool
    let play: () -> Void
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        HStack(spacing: 10) {
            CoverButton(picture: picture, width: 36, height: 36, radius: 6, state: state, enabled: row.present, label: "播放 " + row.title, action: play)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.system(size: 13, weight: state == .idle ? .regular : .semibold))
                    .foregroundStyle(state == .idle || prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.playing))
                if byline && !row.artist.isEmpty { Text(row.artist).font(.system(size: 11.5)).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
        }
        .opacity(row.present ? 1 : 0.55)
        .frame(height: 42)
        .help(row.title)
    }
}

/// The picture of a playlist, made of its first songs.
private struct ListCover: View {
    let pictures: [URL]
    let color: Color
    let side: CGFloat

    init(pictures: some Sequence<URL>, color: Color, side: CGFloat) {
        var shown = [URL]()
        for picture in pictures where !shown.contains(picture) {
            shown.append(picture)
            if shown.count == 4 { break }
        }
        self.pictures = shown
        self.color = color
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
        .foregroundStyle(color)
        .background(color.opacity(0.14))
        .clipShape(.rect(cornerRadius: 12))
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        .accessibilityHidden(true)
    }

    private func picture(_ url: URL?, _ side: CGFloat) -> some View {
        Cover(picture: url, glyph: "music.note.list", size: 40).frame(width: side, height: side).clipped()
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
                if !detail.isEmpty { Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled) }
            }
            .help(help)
            Spacer(minLength: 0)
            HStack(spacing: 0) { actions }.fixedSize().frame(height: 16)
        }
        .font(.system(size: 12))
    }
}

private struct LinkActions: View {
    let address: URL
    @State private var copied = false

    var body: some View {
        GhostIconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: copied ? "已复制" : "复制链接", size: 11) {
            copyAddress(address)
            copied = true
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { copied = false }
        }
        GhostIconButton(symbol: "arrow.up.right", help: "打开链接", size: 11) { NSWorkspace.shared.open(address) }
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
            Text("备注").font(.system(size: 12)).foregroundStyle(.inkMuted)
            PromptField(prompt: "用在哪、什么感觉，之后能搜到", text: $text, axis: .vertical)
                .font(.system(size: 12.5)).lineLimit(3...12).focused($focused)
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
            Text("编辑信息").font(.headline)
            Form {
                TextField("标题", text: $draft.title)
                TextField("艺人", text: $draft.artist)
                TextField("版本链接", text: $link, prompt: Text("可粘贴对应版本的网页链接"))
                if !draft.sources.isEmpty {
                    TextField("首个来源时间", text: $sourceTime, prompt: Text("03:42"))
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.danger) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    do {
                        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let source = draft.sources.first {
                            guard sourceTime.isEmpty || sourceTime.wholeMatch(of: /(?:\d{1,2}[:：])?\d{1,3}[:：][0-5]\d/) != nil else {
                                error = "请输入分:秒或时:分:秒"; return
                            }
                            draft.sources[0] = Discovery(link: source.link, seconds: Discovery.timestamp(sourceTime), caption: source.caption)
                        }
                        if link.isEmpty { draft.recording = nil }
                        else if let url = Discovery.from(link)?.destination {
                            if library.items.contains(where: { $0.id != draft.id && $0.hasRecording(url) }) {
                                error = "这个版本已在曲库里。两条不能用同一个链接。"; return
                            }
                            draft.recording = url
                        } else { error = "版本链接需要有效的网页地址"; return }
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
