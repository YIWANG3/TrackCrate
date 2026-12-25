import AppKit
import WebKit

/// Finds the file behind a public video on Douyin. The player that Douyin offers to other sites is opened out of sight,
/// as any visitor would, without the user's cookies and without sound. The page itself says what it plays.
@MainActor final class DouyinPage: NSObject, WKNavigationDelegate {
    /// What the player's page is asked for. Its address can be used for some hours.
    static func file(_ id: String, patience: Double = 20) async throws -> URL {
        guard let video = Video(.douyin, id) else { throw Failure("视频 ID 无效") }
        let page = DouyinPage()
        defer { page.close() }
        return try await page.read(URL(string: "https://open.douyin.com/player/video?vid=\(video.id)&autoplay=1")!, id: video.id, patience: patience)
    }

    /// Sites try to open other apps from here, to find out which ones are installed.
    static func allows(_ url: URL?) -> Bool { ["http", "https", "about", "blob", "data"].contains(url?.scheme?.lowercased() ?? "") }

    static func isFile(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return url.scheme == "https" && ["zjcdn.com", "douyinvod.com", "douyin.com", "bytevcloud.com"].contains { host.hasSuffix("." + $0) }
            && url.absoluteString.contains("mime_type=video")
    }

    /// The page itself stays on Douyin. What it loads comes from elsewhere.
    static func isHome(_ url: URL?) -> Bool {
        let host = url?.host?.lowercased() ?? ""
        return allows(url) && (url?.absoluteString == "about:blank" || ["douyin.com", "iesdouyin.com"].contains { host == $0 || host.hasSuffix("." + $0) })
    }

    /// A page that is replaced by the next one, or a link to another app that was refused, is no failure.
    static func isFailure(_ error: Error) -> Bool {
        let error = error as NSError
        return !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled) && !(error.domain == "WebKitErrorDomain" && error.code == 102)
    }

    private let web: WKWebView
    /// The player waits until it can be seen, so the page needs a window. This one is transparent and behind everything.
    private let window: NSWindow
    private var problem: String?

    private override init() {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        // Nothing with sound may start on its own. The script lets the muted video start.
        setup.mediaTypesRequiringUserActionForPlayback = .audio
        let mute = "for (const name of ['loadstart', 'play', 'volumechange']) addEventListener(name, e => { if (e.target.muted === false) e.target.muted = true }, true)"
        setup.userContentController.addUserScript(WKUserScript(source: mute, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let frame = NSRect(x: 0, y: 0, width: 480, height: 640)
        web = WKWebView(frame: frame, configuration: setup)
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        web.navigationDelegate = self
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.setAccessibilityElement(false)
        window.orderBack(nil)
    }

    private func read(_ address: URL, id: String, patience: Double) async throws -> URL {
        web.load(URLRequest(url: address, timeoutInterval: patience))
        let deadline = Date().addingTimeInterval(patience)
        while Date() < deadline {
            try await Task.sleep(for: .milliseconds(300))
            if let problem { throw Failure(problem) }
            let sources = try? await web.evaluateJavaScript("[...document.querySelectorAll('video')].flatMap(v => [v.currentSrc, v.src, ...[...v.querySelectorAll('source')].map(s => s.src)])") as? [String]
            if let file = sources?.compactMap(URL.init(string:)).first(where: Self.isFile) { return file }
        }
        throw Failure("抖音没有给出这条视频的声音，可以在抖音里打开看看")
    }

    private func close() {
        web.stopLoading()
        web.navigationDelegate = nil
        window.contentView = nil
        window.close()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler((action.targetFrame?.isMainFrame ?? true ? Self.isHome(action.request.url) : Self.allows(action.request.url)) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if Self.isFailure(error) { problem = "打不开抖音的播放器，请检查网络" }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { problem = "抖音的播放器停止了，请再试一次" }
}
