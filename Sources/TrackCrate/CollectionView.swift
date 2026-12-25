import SwiftUI
import AppKit
import UniformTypeIdentifiers

private func copyAddress(_ url: URL) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(url.absoluteString, forType: .string)
}

private struct AddressActions: View {
    let address: URL
    @State private var copied = false

    var body: some View {
        HStack(spacing: 4) {
            GhostIconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: copied ? "已复制" : "复制链接", size: 13) {
                copyAddress(address)
                copied = true
            }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.4))
                if !Task.isCancelled { copied = false }
            }
            GhostIconButton(symbol: "arrow.up.right", help: "打开链接", size: 13) {
                NSWorkspace.shared.open(address)
            }
        }
    }
}

private struct TrackGlyph: View {
    let item: Favorite
    var large = false

    var body: some View {
        let tint: Color = item.recording != nil ? .pink : item.sources.first?.link != nil ? .blue : .teal
        let icon = item.recording != nil ? "music.note" : item.sources.first?.link != nil ? "link" : "list.bullet"
        Image(systemName: icon)
            .font(.system(size: large ? 28 : 14, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: large ? 66 : 32, height: large ? 66 : 32)
            .background(tint.opacity(0.12).gradient, in: .rect(cornerRadius: large ? 16 : 9))
    }
}

struct CollectionView: View {
    @ObservedObject var library: TrackCollection
    @ObservedObject var model: Downloader
    @ObservedObject var settings: AppSettings
    let onInbox: () -> Void
    let onSettings: () -> Void
    let onClose: () -> Void
    @State private var failure: String?
    @State private var editItem: Favorite?
    @State private var deleting: Favorite?
    @FocusState private var filterFocused: Bool

    private var current: Favorite? { library.items.first { $0.id == library.selection } }
    private var visibleItems: [Favorite] { library.search(library.filter) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            columns
        }
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
        .panelGlass(depth: settings.depth)
        .buttonStyle(PanelButtonStyle())
        .tint(trackAccent)
        .alert("操作失败", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好") { failure = nil }
        } message: { Text(failure ?? "") }
        .alert("从曲库移除这首歌？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("取消", role: .cancel) { }
            Button("移除", role: .destructive) {
                do {
                    try library.remove(item.id)
                } catch { failure = error.localizedDescription }
            }
        } message: { item in
            Text("将移除「\(item.title)」的链接、来源和备注。已下载的文件会留在音乐文件夹里，不再加回曲库。")
        }
        .sheet(item: $editItem) { item in
            EditFavorite(draft: item, original: item, library: library)
        }
        .onChange(of: library.file) {
            editItem = nil
            deleting = nil
        }
    }

    /// The same strip as on the floating panel.
    private var header: some View {
        HStack(spacing: 2) {
            Brand()
            Spacer(minLength: 0)
            if library.syncing { ProgressView().controlSize(.small).padding(.trailing, 6) }
            CatalogMenu(library: library, busy: model.working)
            GhostIconButton(symbol: "folder", help: "在访达中打开音乐文件夹", action: model.reveal)
            GhostIconButton(symbol: "gearshape", help: "设置 (⌘,)", action: onSettings)
            CloseButton(help: "关闭窗口 (⌘W)", action: onClose).keyboardShortcut("w")
        }
        .imageScale(.small)
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 10)
        .background { WindowDragArea() }
    }

    private var columns: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 224, idealWidth: 250, maxWidth: 280)
                .background(Color.primary.opacity(0.03))
            VStack(alignment: .leading, spacing: 0) {
                if let problem = library.problem ?? library.scanProblem {
                    HStack {
                        Text(problem).foregroundStyle(.orange)
                        Spacer()
                        Button("重试") {
                            library.load()
                            Task { await library.sync() }
                        }
                    }.padding()
                }
                if let item = current {
                    details(item)
                } else {
                    ContentUnavailableView(library.items.isEmpty ? "曲库里还没有歌" : "选一首歌查看详情", systemImage: "music.note.list",
                        description: Text(library.items.isEmpty ? "在悬浮窗搜索歌名，或把音频放进音乐文件夹。" : "可以核对版本、来源和备注。"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(library.summary(library.file))
                .monospacedDigit()
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 9)
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease")
                PromptField(prompt: "筛选歌名、来源或备注", text: $library.filter)
                    .font(.system(size: 12)).textFieldStyle(.plain).focused($filterFocused)
                if !library.filter.isEmpty {
                    ClearButton(help: "清空筛选") { library.filter = "" }
                }
            }
            .foregroundStyle(.secondary)
            .padding(.leading, 9).padding(.trailing, library.filter.isEmpty ? 9 : 0).frame(height: 28)
            .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10))
            .padding(.horizontal, 12).padding(.bottom, 8)

            let items = visibleItems
            if items.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: library.items.isEmpty ? "music.note.list" : "magnifyingglass")
                        .font(.title2)
                    Text(library.items.isEmpty ? "还没有歌" : "没有符合条件的歌")
                        .font(.callout)
                    if library.items.isEmpty {
                        Text("在悬浮窗搜索歌名，或粘贴链接。")
                            .font(.caption).multilineTextAlignment(.center)
                    }
                }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity).padding()
            } else {
                List(selection: Binding(get: { library.selection }, set: { id in
                    if let id { library.selection = id }
                })) {
                    ForEach(items) { item in
                        HStack(spacing: 10) {
                            TrackGlyph(item: item)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text(item.artist.isEmpty ? item.sources.first?.platform ?? "音乐链接" : item.artist)
                                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if library.audio(item) == nil {
                                Text(item.missingLabel).font(.caption).foregroundStyle(.tertiary)
                            } else if let cue = item.sources.first?.seconds {
                                Text(Discovery.clock(cue)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 5)
                        .tag(item.id)
                        .help(item.title)
                        .contextMenu {
                            if let url = item.primaryURL { Button("复制链接") { copyAddress(url) } }
                            Button("编辑…") { editItem = item }
                            Button("移除…", role: .destructive) { deleting = item }
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
            Divider()
            HStack {
                GhostButton("悬浮窗", symbol: "rectangle.on.rectangle", action: onInbox)
                Spacer()
                GhostIconButton(symbol: "line.3.horizontal.decrease.circle", help: "筛选歌曲 (⌘F)", size: 14) {
                    filterFocused = true
                }.keyboardShortcut("f")
            }.padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    private func details(_ item: Favorite) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text(item.created.formatted(date: .abbreviated, time: .shortened) + " 加入")
                        .foregroundStyle(.secondary).font(.callout)
                    Spacer()
                    GhostIconButton(symbol: "square.and.pencil", help: "编辑曲目和备注") { editItem = item }
                    GhostIconButton(symbol: "trash", help: "从曲库移除") { deleting = item }
                }
                HStack(spacing: 16) {
                    TrackGlyph(item: item, large: true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).font(.system(size: 22, weight: .semibold)).textSelection(.enabled)
                        let summary = [item.artist, item.album].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !summary.isEmpty { Text(summary).foregroundStyle(.secondary).textSelection(.enabled) }
                    }
                    Spacer(minLength: 0)
                }
                Divider()
                if let url = item.recording {
                    linkRow(title: Discovery.from(url.absoluteString)?.platform ?? "曲目链接", address: url)
                }
                HStack {
                    if library.needsDownload(item) {
                        Button("下载", systemImage: "arrow.down.circle") {
                            onInbox()
                            model.fetch(item)
                        }.disabled(model.working || model.testing || !model.tools.missing.isEmpty)
                    }
                    if library.audio(item) != nil || item.recording != nil {
                        Button("更换版本", systemImage: "arrow.triangle.2.circlepath") {
                            onInbox()
                            model.change(item)
                        }.disabled(model.working || model.testing || !model.tools.missing.isEmpty)
                    }
                    if item.recording != nil && !item.sources.isEmpty {
                        Button("解除关联") {
                            var updated = item
                            updated.recording = nil
                            do { try library.edit(updated) } catch { failure = error.localizedDescription }
                        }
                    }
                }
                if !item.sources.isEmpty {
                    Text("发现来源").font(.headline)
                    ForEach(Array(item.sources.enumerated()), id: \.offset) { _, source in
                        let title = [source.platform, source.seconds.map(Discovery.clock) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                        linkRow(title: title, address: source.destination, caption: source.caption)
                    }
                }
                LocalFileRows(item: item, library: library)
                if !item.note.isEmpty {
                    Text("备注").font(.headline)
                    Text(item.note).textSelection(.enabled)
                } else {
                    GhostButton("添加备注", symbol: "plus") { editItem = item }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }.id(item.id)
    }

    private func linkRow(title: String, address: URL?, caption: String = "") -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).fontWeight(.medium)
                if !caption.isEmpty { Text(caption).foregroundStyle(.secondary).textSelection(.enabled) }
                if let address {
                    Text(address.absoluteString).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(address.absoluteString)
                }
            }
            Spacer()
            if let address { AddressActions(address: address) }
        }
        .padding(13)
        .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 12))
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
            Text("编辑歌曲").font(.headline)
            Form {
                TextField("标题", text: $draft.title)
                TextField("艺人", text: $draft.artist)
                TextField("版本链接", text: $link, prompt: Text("可粘贴对应版本的网页链接"))
                if !draft.sources.isEmpty {
                    TextField("首个来源时间", text: $sourceTime, prompt: Text("03:42"))
                }
                TextField("备注", text: $draft.note, axis: .vertical).lineLimit(3...8)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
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

private struct LocalFileRows: View {
    let item: Favorite
    let library: TrackCollection
    @State private var issue = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("本地文件").font(.headline)
                Spacer()
                Button("关联文件…") { locate(nil) }
            }
            ForEach(item.files ?? [], id: \.self) { file in
                HStack {
                    let present = fm.fileExists(atPath: file.path)
                    Image(systemName: present ? "waveform" : "exclamationmark.triangle")
                    Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle).help(file.path)
                    Spacer()
                    if present {
                        GhostIconButton(symbol: "folder", help: "在访达中显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([file])
                        }
                    } else {
                        Button("重新定位…") { locate(file) }
                    }
                    // A file inside the folder would come straight back with the next scan.
                    if !present || !file.path.hasPrefix(library.folder.path + "/") {
                        GhostIconButton(symbol: "minus.circle", help: "解除文件关联，保留原文件") {
                            update((item.files ?? []).filter { $0 != file })
                        }
                    }
                }
            }
            if !issue.isEmpty { Text(issue).font(.callout).foregroundStyle(.orange) }
        }
    }

    private func locate(_ previous: URL?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        guard inFront(panel.runModal) == .OK, let url = panel.url?.canonical else { return }
        var files = (item.files ?? []).filter { $0 != previous }
        if !files.contains(url) { files.append(url) }
        update(files)
    }

    private func update(_ files: [URL]) {
        var updated = item
        updated.files = files
        do {
            try library.edit(updated, from: item)
            issue = ""
            Task { await library.sync() }
        } catch { issue = error.localizedDescription }
    }
}
