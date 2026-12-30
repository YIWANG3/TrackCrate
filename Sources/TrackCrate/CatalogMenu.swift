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
        panel.title = L("新建曲库")
        panel.prompt = L("新建")
        panel.message = L("歌曲会下载到曲库旁边的同名文件夹。")
        panel.nameFieldLabel = L("名称：")
        panel.nameFieldStringValue = L("新曲库")
        panel.allowedContentTypes = [.trackCatalog]
        panel.directoryURL = library.file.url.deletingLastPathComponent()
        NSApp.activate(ignoringOtherApps: true)
        guard inFront(panel.runModal) == .OK, let url = panel.url else { return }
        attempt(L("无法新建曲库")) {
            if try leaving(library, { try library.create(at: url, dropping: $0) }) { Task { await library.sync() } }
        }
    }

    static func open(in library: TrackCollection) {
        let panel = NSOpenPanel()
        panel.title = L("打开曲库")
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
            alert.messageText = L("无法打开曲库")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: L("好"))
            if listed { alert.addButton(withTitle: L("从列表移除")) }
            NSApp.activate(ignoringOtherApps: true)
            if inFront(alert.runModal) == .alertSecondButtonReturn { library.forget(catalog) }
        }
    }

    /// Asks before something that can't be saved in the open catalog is lost. False when the user stays.
    private static func leaving(_ library: TrackCollection, _ body: (_ dropping: Bool) throws -> Void) throws -> Bool {
        do { try body(false) } catch let problem as TrackCollection.Unsaved {
            let alert = NSAlert()
            alert.messageText = L("「\(library.file.name)」里有备注或歌单名没能保存")
            alert.informativeText = problem.reason
            alert.addButton(withTitle: L("留在这里"))
            alert.addButton(withTitle: L("放弃并切换"))
            NSApp.activate(ignoringOtherApps: true)
            guard inFront(alert.runModal) == .alertSecondButtonReturn else { return false }
            try body(true)
        }
        return true
    }

    static func chooseFolder(for library: TrackCollection) {
        let panel = NSOpenPanel()
        panel.message = L("新下载的歌曲会存进这个文件夹，里面已有的歌曲会加进曲库。")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = library.folder
        guard inFront(panel.runModal) == .OK, let url = panel.url else { return }
        attempt(L("无法更改音乐文件夹")) {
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
    @State private var hover = false

    var body: some View {
        Menu {
            Group {
                ForEach(library.catalogs, id: \.url) { catalog in
                    Toggle(isOn: Binding(get: { catalog == library.file }, set: { _ in
                        if catalog != library.file { CatalogPanels.open(catalog.url, in: library) }
                    })) {
                        Text(catalog.name)
                        Text(library.summary(catalog))
                    }
                }
                Divider()
                Button { CatalogPanels.create(in: library) } label: { Label { Text(L("新建曲库…")) } icon: { Glyph(.add) } }
                Button { CatalogPanels.open(in: library) } label: { Label { Text(L("打开曲库…")) } icon: { Glyph(.folder) } }
            }
            .disabled(busy)
        } label: {
            HStack(spacing: 5) {
                Text(library.file.name)
                    .font(TrackFont.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Glyph(.expand, size: 12)
            }
            .padding(.horizontal, 6)
            .frame(height: 28)
            .frame(maxWidth: 118, alignment: .leading)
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
        .help(busy ? L("下载完成后可以切换曲库") : L("切换、新建或打开曲库"))
        .accessibilityLabel(L("当前曲库 ") + library.file.name)
    }
}

extension Favorite {
    /// Why there is nothing to play. A file that was moved or is on another disk was downloaded once.
    var missingLabel: String { files?.isEmpty == false ? L("找不到文件") : L("未下载") }
}
