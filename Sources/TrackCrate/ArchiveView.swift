import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ArchiveView: View {
    @ObservedObject var library: TrackCollection
    @ObservedObject var settings: AppSettings
    @State private var index = ArchiveIndex()
    @State private var selected = Set<UUID>()
    @State private var scanning = false
    @State private var scanned = false
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("本地归档").font(.title2.bold())
            Text("读取各曲目文件夹的 track.json，预览后再选择关联。原始文件保持不变。")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Image(systemName: "folder")
                Text(settings.displayArchivePath).lineLimit(1).truncationMode(.middle).help(settings.archiveURL.path)
                Spacer()
                Button(scanned ? "重新扫描" : "扫描归档") { scan() }.disabled(scanning)
            }
            Divider()
            if !message.isEmpty { Text(message).foregroundStyle(.secondary).font(.callout) }
            if scanning {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if index.rows.isEmpty {
                ContentUnavailableView(scanned ? "没有找到曲目" : "还未扫描", systemImage: "externaldrive",
                    description: Text("可在设置的“通用”里更改归档目录。"))
            } else {
                let existing = Set(library.items.flatMap { $0.files ?? [] })
                let importable = index.rows.filter { item in item.files?.first.map { !existing.contains($0) } ?? false }
                List(index.rows) { item in
                    if let path = item.files?.first {
                        let isLinked = existing.contains(path)
                        let match = library.items.contains { $0.includes(item) }
                        Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { value in
                            if value { selected.insert(item.id) } else { selected.remove(item.id) }
                        })) {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).lineLimit(1)
                                    Text(path.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if !fm.fileExists(atPath: path.path) { Text("文件缺失").foregroundStyle(.orange) }
                                Text(isLinked ? "已关联" : match ? "合并到收藏" : "新增").font(.caption).foregroundStyle(.secondary)
                            }
                        }.disabled(isLinked)
                    }
                }.listStyle(.plain)
                HStack {
                    Button(selected.isEmpty ? "全选" : "取消全选") {
                        selected = selected.isEmpty ? Set(importable.map(\.id)) : []
                    }.disabled(importable.isEmpty)
                    Spacer()
                    Button("关联所选 (\(selected.count))") {
                        let chosen = importable.filter { selected.contains($0.id) }
                        do {
                            try library.add(chosen)
                            selected = []
                            message = "已关联 \(chosen.count) 个本地文件"
                        } catch { message = error.localizedDescription }
                    }.buttonStyle(.borderedProminent).disabled(selected.isEmpty)
                }
            }
        }
        .padding(22)
    }

    private func scan() {
        let url = settings.archiveURL
        selected = []
        index = ArchiveIndex()
        scanning = true
        message = ""
        Task {
            defer { scanned = true; scanning = false }
            do {
                index = try await Task.detached { try ArchiveIndex.scan(url) }.value
                message = "找到 \(index.rows.count) 条归档" + (index.invalid == 0 ? "" : "，已跳过 \(index.invalid) 条不完整记录")
            } catch { message = error.localizedDescription }
        }
    }
}

struct LocalFileRows: View {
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
                    GhostIconButton(symbol: "minus.circle", help: "解除文件关联，保留原文件") {
                        update((item.files ?? []).filter { $0 != file })
                    }
                }
            }
            if !issue.isEmpty { Text(issue).font(.callout).foregroundStyle(.orange) }
        }
    }

    private func locate(_ previous: URL?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var files = (item.files ?? []).filter { $0 != previous }
        if !files.contains(url) { files.append(url) }
        update(files)
    }

    private func update(_ files: [URL]) {
        var updated = item
        updated.files = files
        do { try library.edit(updated); issue = "" } catch { issue = error.localizedDescription }
    }
}
