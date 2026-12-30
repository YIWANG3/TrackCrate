import AppKit
import WebKit

/// Finds the file behind a public video on Douyin. The player that Douyin offers to other sites is opened out of sight,
/// as any visitor would, without the user's cookies and without sound. The page itself says what it plays.
@MainActor final class DouyinPage: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    /// What the player's page is asked for. Its address can be used for some hours.
    static func file(_ id: String, patience: Double = 10) async throws -> URL {
        guard let video = Video(.douyin, id) else { throw Failure(L("视频 ID 无效")) }
        let page = DouyinPage()
        defer { page.close() }
        return try await page.read(URL(string: "https://open.douyin.com/player/video?vid=\(video.id)&autoplay=1")!, id: video.id, patience: patience)
    }

    /// Sites try to open other apps from here, to find out which ones are installed.
    static func allows(_ url: URL?) -> Bool { ["http", "https", "about", "blob", "data"].contains(url?.scheme?.lowercased() ?? "") }

    enum ResolveError: Error { case noSource }

    nonisolated static func isFile(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              ["zjcdn.com", "douyinvod.com", "douyin.com", "bytevcloud.com", "douyincdn.com"].contains(where: { host.hasSuffix("." + $0) }) else { return false }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let mime = query.first(where: { $0.name.lowercased() == "mime_type" })?.value?.lowercased() {
            return ["audio", "video"].contains { mime == $0 || mime.hasPrefix($0 + "_") || mime.hasPrefix($0 + "/") }
        }
        if ["m4a", "mp4", "mp3", "aac", "mov"].contains(url.pathExtension.lowercased()) { return true }
        // Signed CDN paths may have neither a file extension nor a MIME query.
        return url.path.contains("/video/tos/") || url.path.contains("/audio/tos/") ||
            (url.path.hasSuffix("/video/play/") && query.contains { $0.name == "video_id" && $0.value?.isEmpty == false })
    }

    /// Only observe media loaded by the embedded player. Never request a source
    /// found in unrelated page scripts, cookies, storage, or an arbitrary iframe.
    static let observe = """
    (() => {
      const started = new WeakSet();
      function inspect() {
        const sources = [];
        let blob = false;
        for (const element of document.querySelectorAll('audio, video')) {
          if (element.mediaKeys) continue;
          element.muted = true;
          const urls = [element.currentSrc, element.src, ...Array.from(element.querySelectorAll('source'), s => s.src)];
          if (urls.some(s => s && s.startsWith('blob:'))) blob = true;
          sources.push(...urls.filter(s => s && s.startsWith('https://')));
          if (!started.has(element) && element.paused) {
            started.add(element);
            element.play().catch(() => {});
          }
        }
        if (blob) {
          for (const entry of performance.getEntriesByType('resource')) {
            if (entry.initiatorType === 'video' || entry.initiatorType === 'audio') sources.push(entry.name);
          }
        }
        if (sources.length) window.webkit.messageHandlers.media.postMessage(sources.slice(0, 16));
      }
      for (const name of ['loadstart', 'play', 'volumechange']) {
        addEventListener(name, event => { if (event.target.muted === false) event.target.muted = true }, true);
      }
      setInterval(inspect, 300);
    })()
    """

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
    private var source: URL?
    private var expectedID = ""

    private override init() {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        // Nothing with sound may start on its own. The script lets the muted video start.
        setup.mediaTypesRequiringUserActionForPlayback = .audio
        setup.userContentController.addUserScript(WKUserScript(source: Self.observe, injectionTime: .atDocumentStart,
                                                               forMainFrameOnly: false, in: .defaultClient))
        let frame = NSRect(x: 0, y: 0, width: 480, height: 640)
        web = WKWebView(frame: frame, configuration: setup)
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        web.navigationDelegate = self
        setup.userContentController.add(self, contentWorld: .defaultClient, name: "media")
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
        expectedID = id
        web.load(URLRequest(url: address, timeoutInterval: patience))
        let deadline = Date().addingTimeInterval(patience)
        while Date() < deadline {
            try await Task.sleep(for: .milliseconds(300))
            if let problem { throw Failure(problem) }
            if let source { return source }
        }
        throw ResolveError.noSource
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard source == nil, let address = message.frameInfo.request.url, address.scheme == "https",
              Self.isHome(address), let expected = Video(.douyin, expectedID), web.url.flatMap(Video.init) == expected,
              Video(address).map({ $0 == expected }) ?? true, let urls = message.body as? [String] else { return }
        source = urls.compactMap(URL.init(string:)).first(where: Self.isFile)
    }

    private func close() {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "media", contentWorld: .defaultClient)
        web.stopLoading()
        web.navigationDelegate = nil
        window.contentView = nil
        window.close()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler((action.targetFrame?.isMainFrame ?? true ? Self.isHome(action.request.url) : Self.allows(action.request.url)) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
            problem = SiteFailure(reason: http.statusCode == 429 ? .limited : .unavailable).localizedDescription
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if Self.isFailure(error) { problem = L("打不开抖音的播放器，请检查网络") }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { problem = L("抖音的播放器停止了，请再试一次") }
}

extension Engine {
    /// Public metadata only, no browser profile, account credentials or user plugins.
    func publicDouyinFile(_ id: String) throws -> URL {
        guard let video = Video(.douyin, id) else { throw Failure(L("视频 ID 无效")) }
        let missing = Failure(L("抖音未提供公开音轨，请在抖音中打开"))
        guard tools.find("yt-dlp") != nil else { throw missing }
        do {
            return try session.perform(.douyin) {
                let args = ["--ignore-config", "--no-plugin-dirs", "--no-playlist", "--skip-download", "-J",
                            "--retries", "0", "--socket-timeout", "8", "--", video.link.absoluteString]
                let info = try parse(run("yt-dlp", args, timeout: 12))
                guard let url = Self.douyinSource(info, id: id) else { throw missing }
                return url
            }
        } catch let failure as SiteFailure { throw failure }
        catch {
            try cancellation.check()
            if error.localizedDescription.lowercased().contains("fresh cookies") { throw SiteFailure(reason: .login) }
            throw missing
        }
    }

    static func douyinSource(_ info: Object, id: String) -> URL? {
        guard info["id"] as? String == id, info["is_live"] as? Bool != true, info["has_drm"] as? Bool != true else { return nil }
        let formats = info["formats"] as? [Object] ?? []
        for format in formats.reversed() + [info] {
            guard format["has_drm"] as? Bool != true, format["acodec"] as? String != "none",
                  let raw = format["url"] as? String, let url = URL(string: raw), DouyinPage.isFile(url) else { continue }
            return url
        }
        return nil
    }
}
