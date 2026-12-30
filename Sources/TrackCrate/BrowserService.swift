import Foundation
import Combine

/// Chrome launches this copy of TrackCrate as a native host. The registration,
/// not the MCP preference, is the opt-in and also identifies which app to wake.
struct BrowserRegistration {
    static let name = "local.yiwang.trackcrate"
    static let origin = "chrome-extension://mgeicpmbebphbgnceggfhbbjejaeeccd/"
    var support = home.appendingPathComponent("Library/Application Support")
    var resources = Bundle.main.resourceURL!.appendingPathComponent("Browser")
    var executable = Bundle.main.executableURL!.path

    var folder: URL { support.appendingPathComponent("TrackCrate/TrackCrate for Chrome") }
    var manifest: URL {
        support.appendingPathComponent("Google/Chrome/NativeMessagingHosts/\(Self.name).json")
    }
    private var config: Object {
        ["name": Self.name, "description": "Save audio to TrackCrate", "type": "stdio",
         "path": executable, "allowed_origins": [Self.origin]]
    }
    var installed: Bool {
        guard let data = try? Data(contentsOf: manifest),
              let current = try? JSONSerialization.jsonObject(with: data) as? NSDictionary else { return false }
        return current.isEqual(to: config)
    }

    func install() throws {
        // Refuse to replace unrelated or hand-edited native hosts.
        if fm.fileExists(atPath: manifest.path), !installed {
            let data = try Data(contentsOf: manifest)
            guard let previous = try JSONSerialization.jsonObject(with: data) as? Object,
                  let path = previous["path"] as? String,
                  (previous as NSDictionary).isEqual(to: config.merging(["path": path]) { _, old in old })
            else { throw Failure(L("Chrome 中已有不同的本机配置，未覆盖。")) }
        }
        // Chrome can write metadata in an unpacked extension. Keep it outside the signed bundle.
        let files = try fm.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        guard files.contains(where: { $0.lastPathComponent == "manifest.json" }) else {
            throw Failure(L("此版本缺少浏览器扩展，请重新构建 TrackCrate。"))
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var names = files.map(\.lastPathComponent).filter { $0 != "_locales" }
        for locale in ["zh_CN", "en"] {
            let path = "_locales/\(locale)"
            try fm.createDirectory(at: folder.appendingPathComponent(path), withIntermediateDirectories: true)
            names.append(path + "/messages.json")
        }
        for name in names {
            try Data(contentsOf: resources.appendingPathComponent(name)).write(to: folder.appendingPathComponent(name), options: .atomic)
        }
        try fm.createDirectory(at: manifest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys]).write(to: manifest, options: .atomic)
    }

    func uninstall() throws {
        if installed { try fm.removeItem(at: manifest) }
    }
}

@MainActor final class BrowserService: ObservableObject {
    private unowned let app: Downloader
    private let endpoint: String
    let registration: BrowserRegistration
    private var listener: LocalListener?
    private var generation = UUID()
    @Published private(set) var enabled = false
    @Published private(set) var issue = ""

    init(_ app: Downloader, registration: BrowserRegistration = BrowserRegistration(), endpoint: String = LocalChannel.browser) {
        self.app = app
        self.registration = registration
        self.endpoint = endpoint
    }

    func restore() {
        if registration.installed { start(install: false) }
    }

    func setEnabled(_ on: Bool) {
        if on { start(install: true); return }
        issue = ""
        do {
            try registration.uninstall()
            shutdown()
        } catch { issue = L("无法移除 Chrome 的本机配置，请检查文件权限。") }
    }

    func shutdown() {
        generation = UUID()
        listener?.close()
        listener = nil
        enabled = false
    }

    private func start(install: Bool) {
        guard !enabled else { return }
        issue = ""
        let session = generation
        do {
            listener = try LocalListener(path: endpoint) { [weak self] frame, stop in
                guard let self, self.enabled, self.generation == session else { throw CancellationError() }
                try stop.check()
                return self.receive(frame)
            }
        } catch {
            issue = L("无法连接，请检查是否运行了另一份 TrackCrate。")
            return
        }
        do {
            if install { try registration.install() }
            enabled = true
        } catch {
            shutdown()
            issue = (error as? Failure)?.message ?? L("无法安装 Chrome 扩展，请检查文件权限。")
        }
    }

    /// Only the native host can ask for the status of an accepted job. The
    /// extension never supplies a URL, output path, title, cookies or command.
    func receive(_ frame: Object) -> Object {
        if frame.count == 1, let key = frame["watch"] as? String, let id = UUID(uuidString: key) {
            return status(id)
        }
        guard let video = BrowserHost.video(frame) else { return ["state": "invalid"] }
        let library = app.collection
        guard library.problem == nil else { return ["state": "catalog"] }
        if let file = library.download(of: video.link), (FileStamp(file)?.size ?? 0) > 0, fm.isReadableFile(atPath: file.path) {
            return ["state": "existing"]
        }
        do {
            try library.saveDrafts()
        } catch { return ["state": "catalog"] }
        do {
            let job = try app.enqueueExternal(url: video.link, track: nil, source: .browser)
            return status(job)
        } catch {
            // enqueueExternal only reports tool names and queue limits. Never forward tool output.
            return ["state": "error", "message": (error as? Failure)?.message ?? L("请在 TrackCrate 中检查下载设置")]
        }
    }

    private func status(_ id: UUID) -> Object {
        guard let batch = app.downloads.first(where: { $0.id == id }) else { return ["state": "unknown"] }
        if batch.state.pending { return ["state": batch.state.rawValue, "watch": id.uuidString] }
        if batch.state == .failed, let issue = batch.sourceIssue { return ["state": issue.rawValue] }
        return ["state": batch.state.rawValue]
    }
}
