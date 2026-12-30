import Foundation

/// A place where songs can be found and downloaded.
enum Site: String, CaseIterable, Sendable {
    case youtube, bilibili, douyin, tiktok

    var name: String {
        switch self {
        case .youtube: "YouTube"
        case .bilibili: L("B 站")
        case .douyin: L("抖音")
        case .tiktok: "TikTok"
        }
    }

    /// Visitors can search it. The others only show search results to people who are signed in or solve a puzzle,
    /// so an agent looks for their videos with its web search.
    var isOpen: Bool { self == .youtube || self == .bilibili }

    /// Open a search on the platform only when the user clicks the corresponding status.
    func searchPage(_ phrase: String) -> URL? {
        switch self {
        case .douyin:
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "/;")
            guard let query = phrase.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            return URL(string: "https://www.douyin.com/search/" + query)
        case .tiktok:
            var url = URLComponents(string: "https://www.tiktok.com/search")!
            url.queryItems = [URLQueryItem(name: "q", value: phrase)]
            url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return url.url
        case .youtube, .bilibili: return nil
        }
    }

    /// What the agent's web search is limited to.
    var domain: String { self == .douyin ? "douyin.com" : self == .tiktok ? "tiktok.com" : self == .bilibili ? "bilibili.com" : "youtube.com" }
}

/// A video on one of the sites. Only this goes to a downloader, never a pasted address.
struct Video: Hashable, Sendable {
    let site: Site
    let id: String
    /// A missing P means the upload itself. Even P1 of a collection has its own
    /// identity, distinct from the upload and from any older unqualified file.
    let part: Int?
    var key: String { part.map { "\(id)-p\($0)" } ?? id }

    init?(_ site: Site, _ id: String, part: Int? = nil) {
        if let part, site != .bilibili || part < 1 { return nil }
        switch site {
        case .youtube: guard Engine.valid(id) else { return nil }
        case .bilibili: guard Bili.id(id) == id else { return nil }
        case .douyin, .tiktok: guard id.range(of: "^[0-9]{15,21}$", options: .regularExpression) != nil else { return nil }
        }
        self.site = site
        self.id = id
        self.part = part
    }

    /// For an ID that was checked when it was found.
    init(known id: String, on site: Site) {
        self.site = site
        self.id = id
        self.part = nil
    }

    init?(_ url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        if let id = Engine.videoID(url) { self.init(.youtube, id); return }
        let host = url.host?.lowercased() ?? "", query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        if ["www.bilibili.com", "m.bilibili.com", "bilibili.com"].contains(host) {
            guard let id = Bili.id(host + url.path) else { return nil }
            let pages = query.filter { $0.name == "p" }
            if pages.isEmpty {
                self.init(.bilibili, id)
            } else {
                guard pages.count == 1, let raw = pages.first?.value, let part = Int(raw), String(part) == raw else { return nil }
                self.init(.bilibili, id, part: part)
            }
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
        case .bilibili: URL(string: "https://www.bilibili.com/video/\(id)/" + (part.map { "?p=\($0)" } ?? ""))!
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
        throw Failure(reply == nil ? L("打不开这个短链接，请检查网络") : L("这个短链接没有指向\(site(of: url) == .douyin ? "" : " ")\(site(of: url).name)\(site(of: url) == .douyin ? "" : " ")视频"))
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
        guard Video(.douyin, id) != nil else { throw Failure(L("视频 ID 无效")) }
        let reply = try session.perform(.douyin) {
            try parse(run("curl", ["-q", "-fsS", "--max-time", "10", "-A", browser, "https://open.douyin.com/api/douyin/v1/video/get_iframe_by_video?video_id=" + id], timeout: 13))
        }
        guard reply["err_no"] as? Int == 0, let data = reply["data"] as? Object, let title = data["video_title"] as? String else {
            throw Failure(L("这条抖音视频不公开，或已经删除"))
        }
        let line = Self.oneLine(title)
        return line.isEmpty ? L("抖音视频 ") + id : line
    }

    // MARK: Search through the agent

    static let webInstruction = """
    分别在 sites 指定的每个域名内用网页搜索查找 query 的音乐视频。query 可以是歌手、歌名、歌词或版本。只有歌手名时，收录该歌手的演出或歌曲。
    使用搜索工具的域名限制。抖音优先搜 site:douyin.com/video/ 加关键词，TikTok 搜 site:tiktok.com 加关键词和 video。没有视频链接时可在该站换用艺人的中英文名或精简关键词重试。
    只列搜索结果里真实出现的单个视频链接（douyin.com/video/数字，或 tiktok.com/@用户/video/数字），保留原作者路径，不要拼接链接，不列主页、话题、搜索页或合集。每站最多 5 条，原唱和完整版本优先。
    如果搜索工具报告 robots.txt、访问受限、不可用或未能执行搜索，把对应域名放入 blocked。一个站点受限时继续搜其余站点。正常搜索无结果时该站不放入 blocked。
    仅返回 {"videos":[{"url":"视频原链接"}],"blocked":[]}。没有链接时 videos 为空数组。
    """

    struct WebMatches {
        enum Issue: Equatable {
            case restricted, invalid, unverified(Int), tooLong

            var label: String {
                switch self {
                case .restricted: L("搜索受限")
                case .invalid: L("链接无效")
                case .unverified(let count): L("\(count) 条未能验证")
                case .tooLong: L("超出时长")
                }
            }
        }

        var songs = [Song]()
        var issues = [Site: Issue]()
    }

    /// The search tool supplies links, never trusted metadata or addresses to execute.
    /// Preserve TikTok's creator path when possible, discarding the host, query and fragment.
    private struct WebLink {
        let video: Video
        let lookup: URL

        init(_ video: Video, from url: URL) {
            self.video = video
            if video.site == .tiktok,
               let path = url.path.wholeMatch(of: /\/@([A-Za-z0-9_.]{1,64})\/video\/([0-9]{15,21})\/?/),
               String(path.2) == video.id,
               let address = URL(string: "https://www.tiktok.com/@\(path.1)/video/\(video.id)") {
                lookup = address
            } else {
                lookup = video.link
            }
        }
    }

    func searchWeb(_ query: String, sites: [Site]) throws -> WebMatches {
        let reply = try ask(Self.webInstruction, ["query": query, "sites": sites.map(\.domain)], web: true)
        guard let rows = reply["videos"] as? [Object],
              reply["blocked"] == nil || reply["blocked"] is [String] else {
            throw Failure(L("网页搜索返回格式有误"))
        }
        let blocked = Set((reply["blocked"] as? [String] ?? []).map { $0.lowercased() })
        var matches = WebMatches()
        var links = [Site: [WebLink]]()
        for row in rows {
            guard let text = row["url"] as? String, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
            guard let video = Video(url) else {
                if let site = sites.first(where: { ShortLink.stays(url, on: $0) }) {
                    matches.issues[site] = .invalid
                }
                continue
            }
            guard sites.contains(video.site), !video.site.isOpen,
                  (links[video.site]?.count ?? 0) < 5,
                  links[video.site]?.contains(where: { $0.video == video }) != true else { continue }
            links[video.site, default: []].append(WebLink(video, from: url))
        }
        if !rows.isEmpty && links.isEmpty && matches.issues.isEmpty && blocked.isEmpty {
            throw Failure(L("网页搜索没有返回有效的视频链接"))
        }
        if !links.isEmpty { report(L("核对链接…")) }
        for site in sites {
            try cancellation.check()
            guard let candidates = links[site] else {
                if blocked.contains(site.domain) { matches.issues[site] = .restricted }
                continue
            }
            let verified: [Song]
            switch site {
            case .douyin:
                verified = try candidates.compactMap { link in
                    let id = link.video.id
                    do { return Song(id: id, title: try douyinTitle(id), channel: "", site: .douyin) }
                    catch { try cancellation.check(); return nil }
                }
            case .tiktok:
                do { verified = try tiktoks(candidates) }
                catch { try cancellation.check(); verified = [] }
            case .bilibili, .youtube: continue
            }
            let eligible = verified.filter { ($0.duration ?? 0) <= (config.longest ?? .infinity) }
            if verified.isEmpty {
                matches.issues[site] = .unverified(candidates.count)
            } else if eligible.isEmpty {
                matches.issues[site] = .tooLong
            } else {
                matches.issues[site] = nil
                matches.songs += eligible
            }
        }
        return matches
    }

    /// The TikTok videos of a list that can be opened.
    private func tiktoks(_ videos: [WebLink]) throws -> [Song] {
        guard !videos.isEmpty else { return [] }
        let fields = "%(.{id,title,uploader,channel,duration,thumbnail})j"
        let text = try session.perform(.tiktok) {
            try run("yt-dlp", yt + ["--skip-download", "--ignore-errors", "--print", fields, "--"] + videos.map(\.lookup.absoluteString), timeout: 45, partial: true)
        }
        var remaining = Set(videos.map(\.video.id))
        return text.split(separator: "\n").compactMap { line in
            guard let row = try? parse(String(line)), let id = row["id"] as? String, remaining.remove(id) != nil else { return nil }
            let title = Self.oneLine(row["title"] as? String ?? "")
            return Song(id: id, title: title.isEmpty ? L("TikTok 视频 ") + id : title, channel: row["channel"] as? String ?? row["uploader"] as? String ?? "",
                        duration: (row["duration"] as? NSNumber)?.doubleValue, site: .tiktok, picture: (row["thumbnail"] as? String).flatMap(URL.init(string:)))
        }
    }
}
