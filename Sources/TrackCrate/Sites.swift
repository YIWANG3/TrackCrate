import Foundation

/// A place where songs can be found and downloaded.
enum Site: String, CaseIterable, Sendable {
    case youtube, bilibili, douyin, tiktok

    var name: String {
        switch self {
        case .youtube: "YouTube"
        case .bilibili: "B 站"
        case .douyin: "抖音"
        case .tiktok: "TikTok"
        }
    }

    /// Visitors can search it. The others only show search results to people who are signed in or solve a puzzle,
    /// so an agent looks for their videos with its web search.
    var isOpen: Bool { self == .youtube || self == .bilibili }

    /// What the agent's web search is limited to.
    var domain: String { self == .douyin ? "douyin.com" : self == .tiktok ? "tiktok.com" : self == .bilibili ? "bilibili.com" : "youtube.com" }
}

/// A video on one of the sites. Only this goes to a downloader, never a pasted address.
struct Video: Hashable, Sendable {
    let site: Site
    let id: String

    init?(_ site: Site, _ id: String) {
        switch site {
        case .youtube: guard Engine.valid(id) else { return nil }
        case .bilibili: guard Bili.id(id) == id else { return nil }
        case .douyin, .tiktok: guard id.range(of: "^[0-9]{15,21}$", options: .regularExpression) != nil else { return nil }
        }
        self.site = site
        self.id = id
    }

    /// For an ID that was checked when it was found.
    init(known id: String, on site: Site) {
        self.site = site
        self.id = id
    }

    /// nil for one part of a longer video on Bilibili, which can't be told from the video's ID.
    init?(_ url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        if let id = Engine.videoID(url) { self.init(.youtube, id); return }
        let host = url.host?.lowercased() ?? "", query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        if ["www.bilibili.com", "m.bilibili.com", "bilibili.com"].contains(host) {
            guard let id = Bili.id(host + url.path), (value("p").flatMap(Int.init) ?? 1) < 2 else { return nil }
            self.init(.bilibili, id)
            return
        }
        let site: Site
        if ["douyin.com", "iesdouyin.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) { site = .douyin }
        else if host == "tiktok.com" || host.hasSuffix(".tiktok.com") { site = .tiktok }
        else { return nil }
        let number = url.path.firstMatch(of: /\/(?:video|v|embed(?:\/v2)?)\/([0-9]{15,21})(?![0-9])/).map { String($0.1) }
        guard let id = number ?? (site == .douyin ? value("modal_id") ?? value("vid") : nil) else { return nil }
        self.init(site, id)
    }

    var link: URL {
        switch site {
        case .youtube: URL(string: youtube + id)!
        case .bilibili: URL(string: "https://www.bilibili.com/video/\(id)/")!
        case .douyin: URL(string: "https://www.douyin.com/video/\(id)")!
        // The site finds the video by its number and fills in whose it is.
        case .tiktok: URL(string: "https://www.tiktok.com/@/video/\(id)")!
        }
    }

    /// The other sites don't have a fixed address for it.
    var picture: URL? { site == .youtube ? URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") : nil }
}

/// The links that the apps of these sites make for sharing. They only lead to the video's address.
enum ShortLink {
    static let address = #"(?i)https?://[^\s<>\x22，。、；：！？…（）【】「」『』《》“”‘’]+"#

    static func isShort(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        if ["b23.tv", "v.douyin.com", "vm.tiktok.com", "vt.tiktok.com"].contains(host) { return url.path.count > 1 }
        return ["www.tiktok.com", "tiktok.com"].contains(host) && url.path.hasPrefix("/t/")
    }

    static func links(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        var found = [(range: Range<String.Index>, url: URL)]()
        var rest = text.startIndex..<text.endIndex
        while let range = text.range(of: address, options: .regularExpression, range: rest) {
            let link = range.lowerBound..<end(of: text[range])
            if let url = URL(string: String(text[link])) { found.append((link, url)) }
            rest = range.upperBound..<text.endIndex
        }
        return found
    }

    /// Where a link ends when text follows it without a space. The addresses of videos have nothing but ASCII in their path,
    /// but the apps put words into the query.
    private static func end(of link: Substring) -> String.Index {
        var link = link
        let host = link[(link.range(of: "://")?.upperBound ?? link.startIndex)...].prefix { !"/?#:".contains($0) && $0.isASCII }.lowercased()
        if ["youtube.com", "youtu.be", "bilibili.com", "b23.tv", "douyin.com", "iesdouyin.com", "tiktok.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            let path = link.prefix { !"?#".contains($0) }
            if let text = path.firstIndex(where: { !$0.isASCII || "()".contains($0) }) { link = link[..<text] }
        }
        while let last = link.last, ".,;:!)".contains(last) { link = link.dropLast() }
        return link.endIndex
    }

    /// The first short link in a note.
    static func first(in text: String) -> URL? { links(in: text).first { isShort($0.url) }?.url }

    /// The videos of a note with nothing but links in it, one on each line. Short links are among them.
    static func only(_ text: String) -> [URL]? {
        let lines = bare(text).components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let urls = lines.compactMap { line -> URL? in
            guard let link = links(in: line).first else { return nil }
            // Brackets or a comma around it say nothing.
            let rest = line[..<link.range.lowerBound] + line[link.range.upperBound...]
            return rest.allSatisfy { ".,;:!() ，。；、（）".contains($0) } ? link.url : nil
        }.filter { isShort($0) || Video($0) != nil }
        return urls.isEmpty || urls.count != lines.count ? nil : urls
    }

    static func site(of url: URL) -> Site {
        let host = url.host?.lowercased() ?? ""
        return host == "b23.tv" ? .bilibili : host == "v.douyin.com" ? .douyin : .tiktok
    }

    /// The text the apps put around a link they share says nothing about what the user is looking for.
    static func bare(_ text: String) -> String {
        let links = links(in: text)
        guard links.count == 1, let link = links.first, isShort(link.url) || Video(link.url) != nil else { return text }
        let around = text.replacingCharacters(in: link.range, with: " ")
        let shared = #"(?i)复制(?:打开|此链接|这条)|打开(?:抖音|Dou音|哔哩哔哩)|看看【|[-_]\s*哔哩哔哩】|Check out .{1,80}video|#TikTok\s*>?>?>?\s*$"#
        return around.range(of: shared, options: .regularExpression) == nil ? text : String(text[link.range])
    }

    /// Follow a short link no further than the address of the video.
    static func resolve(_ url: URL) async throws -> URL {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(browser, forHTTPHeaderField: "User-Agent")
        let trail = Trail(site(of: url)), session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let reply = try? await session.data(for: request, delegate: trail)
        try Task.checkCancellation()
        if let found = trail.found { return found }
        throw Failure(reply == nil ? "打不开这个短链接，请检查网络" : "这个短链接没有指向\(site(of: url) == .douyin ? "" : " ")\(site(of: url).name)\(site(of: url) == .douyin ? "" : " ")视频")
    }

    /// The video an address on the way leads to. A part of a longer one on Bilibili keeps its number.
    static func place(_ url: URL, on site: Site) -> URL? {
        if let video = Video(url) { return video.site == site ? video.link : nil }
        guard site == .bilibili, url.path.hasPrefix("/video/"), let link = Discovery.from(url.absoluteString)?.link,
              link.host == "www.bilibili.com", Bili.id("www.bilibili.com" + link.path) != nil else { return nil }
        return link
    }

    static func stays(_ url: URL, on site: Site) -> Bool {
        let host = url.host?.lowercased() ?? "", homes = [site.domain] + (site == .douyin ? ["iesdouyin.com"] : site == .bilibili ? ["b23.tv"] : [])
        return url.scheme == "https" && homes.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Stops at the first address that names a video, and at the first one outside the site.
    private final class Trail: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let site: Site
        init(_ site: Site) { self.site = site }
        private let lock = NSLock()
        private var place: URL?
        var found: URL? { lock.withLock { place } }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard let url = request.url, ShortLink.stays(url, on: site) else { return completionHandler(nil) }
            guard let video = ShortLink.place(url, on: site) else { return completionHandler(request) }
            lock.withLock { place = video }
            completionHandler(nil)
        }
    }
}

/// What a site's servers expect to hear from whoever opens a page.
let browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

extension Engine {
    // MARK: Bilibili

    /// The videos Bilibili's own search page lists. It takes one request, from a visitor who has opened the site.
    func searchBilibili(_ query: String, visitor: URL) throws -> [Song] {
        let common = ["-sS", "--connect-timeout", "3", "--max-time", "8", "--retry", "1", "-A", browser, "-e", "https://www.bilibili.com/", "-b", visitor.path]
        if !fm.fileExists(atPath: visitor.path) {
            _ = try load(common + ["-c", visitor.path, "-o", "/dev/null", "https://www.bilibili.com/"])
        }
        var parts = URLComponents(string: "https://api.bilibili.com/x/web-interface/search/type")!
        parts.queryItems = [URLQueryItem(name: "search_type", value: "video"), URLQueryItem(name: "page", value: "1"), URLQueryItem(name: "keyword", value: query)]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let reply = try load(common + [parts.url!.absoluteString])
        // Too many searches are answered with a page, a code or a riddle instead of results.
        guard let data = try? parse(reply), data["code"] as? Int == 0, let page = data["data"] as? Object, page["v_voucher"] == nil else { throw Self.refused }
        return (page["result"] as? [Object] ?? []).compactMap { row in
            guard let id = row["bvid"] as? String, Video(.bilibili, id) != nil, let title = row["title"] as? String else { return nil }
            let picture = (row["pic"] as? String).map { ($0.hasPrefix("//") ? "https:" : "") + $0 + "@336w_190h_1c.jpg" }
            return Song(id: id, title: Self.plain(title), channel: Self.plain(row["author"] as? String ?? ""), duration: Self.seconds(row["duration"] as? String ?? ""),
                        site: .bilibili, picture: picture.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil })
        }
    }

    private func load(_ arguments: [String]) throws -> String {
        do { return try run("curl", arguments, timeout: 20) } catch {
            try cancellation.check()
            throw Failure("暂时连不上，可以再搜一次")
        }
    }

    static let refused = Failure("暂时拒绝了搜索，过几分钟再试")

    /// "100:8" is a hundred minutes and eight seconds.
    static func seconds(_ clock: String) -> Double? {
        let parts = clock.split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, !parts.contains(nil) else { return nil }
        return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }

    /// Text without the marks around the words that were searched for.
    static func plain(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (code, character) in [("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: code, with: character)
        }
        return oneLine(text)
    }

    static func oneLine(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Douyin

    /// The title of a public video, from the service Douyin runs for sites that embed its videos.
    func douyinTitle(_ id: String) throws -> String {
        guard Video(.douyin, id) != nil else { throw Failure("视频 ID 无效") }
        let reply = try parse(run("curl", ["-sS", "--max-time", "10", "-A", browser, "https://open.douyin.com/api/douyin/v1/video/get_iframe_by_video?video_id=" + id], timeout: 13))
        guard reply["err_no"] as? Int == 0, let data = reply["data"] as? Object, let title = data["video_title"] as? String else {
            throw Failure("这条抖音视频不公开，或已经删除")
        }
        let line = Self.oneLine(title)
        return line.isEmpty ? "抖音视频 " + id : line
    }

    // MARK: Search through the agent

    static let webInstruction = """
    在 sites 列出的站点里找 query 这首歌的视频。每个站点各用网页搜索搜一次，用搜索工具的域名限制（例如 allowed_domains）只搜该站点。
    只列搜索结果里真实出现的单个视频链接（douyin.com/video/数字，或 tiktok.com/@用户/video/数字），不要自己拼写链接，也不要列主页、话题和合集。
    每站最多 5 条。标题或话题里有这首歌名的都可以列，原唱和完整的排前面，明显是别的歌就不列。
    仅返回 {"videos":[{"url":"","title":"","author":""}]}
    """

    /// Versions on sites that visitors can't search. The agent searches the web for them, then each link is looked up on its own site.
    func searchWeb(_ query: String, sites: [Site]) throws -> [Song] {
        let reply = try ask(Self.webInstruction, ["query": query, "sites": sites.map(\.domain)], web: true)
        var found = [Video]()
        for row in reply["videos"] as? [Object] ?? [] {
            guard let video = (row["url"] as? String).flatMap(URL.init(string:)).flatMap(Video.init), sites.contains(video.site),
                  !found.contains(video), found.count(where: { $0.site == video.site }) < 5 else { continue }
            found.append(video)
        }
        guard !found.isEmpty else { return [] }
        report("核对链接…")
        let douyin = try found.filter { $0.site == .douyin }.compactMap { video -> Song? in
            do { return Song(id: video.id, title: try douyinTitle(video.id), channel: "", site: .douyin) } catch {
                try cancellation.check()
                return nil
            }
        }
        var songs = douyin
        // None of them may open here. That says nothing about the others, but without others it is the reason.
        do { songs += try tiktoks(found.filter { $0.site == .tiktok }) } catch {
            try cancellation.check()
            if songs.isEmpty { throw error }
        }
        return songs.filter { config.longest == nil || ($0.duration ?? 0) <= config.longest! }
    }

    /// The TikTok videos of a list that can be opened.
    func tiktoks(_ videos: [Video]) throws -> [Song] {
        guard !videos.isEmpty else { return [] }
        let fields = "%(.{id,title,uploader,channel,duration,thumbnail})j"
        let text = try run("yt-dlp", yt + ["--ignore-errors", "--print", fields, "--"] + videos.map(\.link.absoluteString), timeout: 45, partial: true)
        return text.split(separator: "\n").compactMap { line in
            guard let row = try? parse(String(line)), let id = row["id"] as? String, let video = videos.first(where: { $0.id == id }) else { return nil }
            let title = Self.oneLine(row["title"] as? String ?? "")
            return Song(id: video.id, title: title.isEmpty ? "TikTok 视频 " + id : title, channel: row["channel"] as? String ?? row["uploader"] as? String ?? "",
                        duration: (row["duration"] as? NSNumber)?.doubleValue, site: .tiktok, picture: (row["thumbnail"] as? String).flatMap(URL.init(string:)))
        }
    }
}
