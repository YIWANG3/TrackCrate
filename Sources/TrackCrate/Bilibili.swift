import Foundation

struct TrackList {
    let source: String
    let rows: [String]
    var videoTitle: String?
    /// The video itself, when it isn't made of several parts.
    var video: Song?
    /// Why no songs could be read from it.
    var problem: String?
    /// Why the agent can't check versions any more: reading the list took the job's request, or it failed.
    var spent: String?
}

enum Bili {
    static func id(_ text: String) -> String? {
        let pattern = #"(?i)(?:(?:https?://)?(?:(?:www|m)\.)?bilibili\.com/video/|^)BV[A-Za-z0-9]{10}(?![A-Za-z0-9])"#
        guard let range = text.range(of:pattern,options:.regularExpression) else { return nil }
        return "BV"+text[range].suffix(10)
    }

    static func timedRows(_ text: String) -> [String] {
        let time = #"(?<!\d)(?:\d{1,2}:)?\d{1,3}:[0-5]\d(?!\d)"#
        var seen = Set<String>()
        var rows = [String]()
        for line in text.replacingOccurrences(of:"：",with:":").components(separatedBy:.newlines) {
            guard line.range(of:time,options:.regularExpression) != nil else {continue}
            let query = line.replacingOccurrences(of:time,with:"",options:.regularExpression)
                .trimmingCharacters(in:CharacterSet.whitespaces.union(CharacterSet(charactersIn:"-—·,，[]【】|~～")))
            if query.count >= 2 && query.count < 100 && seen.insert(query).inserted {
                rows.append(line.trimmingCharacters(in:.whitespaces))
            }
        }
        return rows
    }

    /// Keeps the cookies every visitor gets until the app quits, apart from the user's own.
    private static let session = URLSession(configuration:.ephemeral)

    /// Bilibili refuses whoever hasn't opened the site before asking for something on it.
    private static func visit() async throws {
        let home = URL(string:"https://www.bilibili.com/")!
        guard session.configuration.httpCookieStorage?.cookies(for:home)?.isEmpty != false else {return}
        var req = URLRequest(url:home,timeoutInterval:8)
        req.setValue(browser,forHTTPHeaderField:"User-Agent")
        _ = try await session.data(for:req)
    }

    static func request(_ path:String, bv:String) async throws -> Object {
        guard let url = URL(string:"https://api.bilibili.com/x/"+path) else {throw Failure("链接无效")}
        var req = URLRequest(url:url,timeoutInterval:10)
        req.setValue("https://www.bilibili.com/video/"+bv+"/",forHTTPHeaderField:"Referer")
        req.setValue(browser,forHTTPHeaderField:"User-Agent")
        try await visit()
        let (data,_) = try await session.data(for:req)
        guard let json = try? JSONSerialization.jsonObject(with:data) as? Object,
              let value = json["data"] as? Object else {throw Failure("B 站未返回公开数据")}
        return value
    }

    static func messages(_ obj:Object) -> [String] {
        var result = [String]()
        if let msg = (obj["content"] as? Object)?["message"] as? String {result.append(msg)}
        for key in ["upper","top","top_replies","hots","replies","admin"] {
            if let rows = obj[key] as? [Object] {result += rows.flatMap(messages)}
            if let row = obj[key] as? Object {result += messages(row)}
        }
        return result
    }

    static func titleRows(_ title:String) -> [String] {
        // Only split explicit medleys followed by an artist. Don't treat game titles as tracks.
        guard let match = title.firstMatch(of:/《([^《》]+)》\s*[-—–－]+\s*([^《》【】|｜#，,]+)/) else {return []}
        let artist = String(match.2).trimmingCharacters(in:.whitespaces)
        guard !artist.isEmpty, artist.count <= 55, !["BGM","OST","MV"].contains(artist.uppercased()) else {return []}
        let names = match.1.components(separatedBy:CharacterSet(charactersIn:"+＋")).map{$0.trimmingCharacters(in:.whitespaces)}
        guard names.allSatisfy({!$0.isEmpty}) else {return []}
        return names.map{$0+" — "+artist}
    }

    static func fetch(_ bv:String, engine:Engine) async throws -> TrackList {
        engine.report("正在查找简介、置顶评论和热门歌单…")
        return try await fetch(bv, engine: engine, view: try? await request("web-interface/view?bvid="+bv,bv:bv))
    }

    static func fetch(_ bv: String, engine: Engine, view: Object?) async throws -> TrackList {
        var list: TrackList
        do { list = try await extract(bv, view: view, engine: engine) } catch {
            try engine.cancellation.check()
            // Without a song's name there is still the video that was asked for.
            guard song(view, bv) != nil else { throw error }
            list = TrackList(source: "视频标题", rows: [], problem: error.localizedDescription)
        }
        if let title = view?["title"] as? String { list.videoTitle = title }
        if let video = song(view, bv) { list.video = video }
        return list
    }

    static func song(_ view: Object?, _ bv: String) -> Song? {
        guard let view, let title = view["title"] as? String, !title.isEmpty, (view["pages"] as? [Object] ?? []).count <= 1 else { return nil }
        let picture = (view["pic"] as? String).flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://") + "@336w_190h_1c.jpg") }
        return Song(id: bv, title: Engine.oneLine(title), channel: (view["owner"] as? Object)?["name"] as? String ?? "",
                    duration: (view["duration"] as? NSNumber)?.doubleValue, site: .bilibili, picture: picture)
    }

    private static func extract(_ bv: String, view: Object?, engine: Engine) async throws -> TrackList {
        let desc = view?["desc"] as? String ?? ""
        let title = view?["title"] as? String ?? ""
        let titles = titleRows(title)
        var texts = [desc]
        var best = TrackList(source:"B 站简介",rows:timedRows(desc))
        if best.rows.count >= 3 {return best}
        if !titles.isEmpty && best.rows.isEmpty {return TrackList(source:"视频标题",rows:titles)}
        var pages = 0
        if let aid = view?["aid"] as? NSNumber {
            let base = "v2/reply?type=1&sort=2&ps=20&oid="+aid.stringValue
            let paths = [base+"&pn=1","v2/reply/main?type=1&mode=3&next=0&oid="+aid.stringValue,base+"&pn=2",base+"&pn=3"]
            for path in paths {
                try Task.checkCancellation()
                guard let data = try? await request(path,bv:bv) else {continue}
                guard (data["replies"] as? [Object])?.isEmpty == false || !messages(data).isEmpty else {continue}
                pages += 1
                for message in messages(data) {
                    let rows = timedRows(message)
                    if rows.count > best.rows.count {best = TrackList(source:"B 站评论",rows:rows)}
                    if message.components(separatedBy:.newlines).count >= 4 {texts.append(message)}
                }
                if best.rows.count >= 5 {break}
            }
        }
        if best.rows.count >= 3 {return best}
        if let file = Bundle.main.url(forResource:bv,withExtension:"txt",subdirectory:"Playlists"),
           let pasted = try? String(contentsOf:file,encoding:.utf8) {
            return TrackList(source:"本地保存的评论",rows:timedRows(pasted))
        }
        let evidence = texts.filter{$0.count>12}.sorted{$0.count>$1.count}.prefix(6).map{String($0.prefix(1600))}
        if view == nil {
            engine.report("正在读取视频标题…")
            let info = try await Task.detached {
                try engine.parse(engine.run("yt-dlp",engine.yt+["-J","--skip-download","--","https://www.bilibili.com/video/"+bv+"/"]))
            }.value
            let title = info["title"] as? String ?? "", link = info["thumbnail"] as? String
            let video = title.isEmpty ? nil : Song(id:bv,title:Engine.oneLine(title),channel:info["uploader"] as? String ?? "",duration:(info["duration"] as? NSNumber)?.doubleValue,
                                                   site:.bilibili,picture:link.flatMap{URL(string:$0.replacingOccurrences(of:"http://",with:"https://"))})
            do {
                var list = try await fromMetadata(info,engine:engine)
                list.video = video
                return list
            } catch {
                try engine.cancellation.check()
                guard let video else {throw error}
                return TrackList(source:"视频标题",rows:[],videoTitle:title,video:video,problem:error.localizedDescription)
            }
        }
        if !evidence.isEmpty || !title.isEmpty {
            engine.report("正在从简介和评论中识别曲目…")
            let reply: Object
            do {
                reply = try await Task.detached {
                try engine.ask(#"标题中明确的单曲也要提取，连曲按歌曲分开，不要把游戏或影视名当歌名。仅提取资料中明确列出的本期歌曲，保留歌手、版本、时间戳，去重。排除网友推荐、章节标题、广告。无歌单返回空数组。返回 {"rows":["歌名 歌手 时间"]}"#,["title":title,"texts":evidence])
                }.value
                best.spent = Engine.requestSpent
            } catch {
                try engine.cancellation.check()
                guard !best.rows.isEmpty else {throw Failure(error.localizedDescription+"。也可以直接粘贴歌单。")}
                best.spent = error.localizedDescription
                return best
            }
            if let rows = reply["rows"] as? [String], !rows.isEmpty {
                return TrackList(source:"简介与评论 · 模型提取",rows:rows,spent:best.spent)
            }
        }
        if !best.rows.isEmpty {return best}
        let reason = pages == 0 ? "B 站公开评论暂时无法读取" : "标题、简介和评论中没有明确的曲名"
        throw Failure(reason+"。可直接粘贴歌单评论，支持中文冒号和多个时间点。")
    }

    static func fromMetadata(_ info:Object,engine:Engine) async throws -> TrackList {
        let title = info["title"] as? String ?? ""
        let desc = info["description"] as? String ?? ""
        let timed = timedRows(desc)
        if timed.count >= 3 {return TrackList(source:"视频简介",rows:timed,videoTitle:title)}
        let titles = titleRows(title)
        if !titles.isEmpty {return TrackList(source:"视频标题",rows:titles,videoTitle:title)}
        let reply = try await Task.detached {
            try engine.ask(#"提取标题和简介中明确的歌曲，包括单曲，排除游戏名。返回 {"rows":["歌名 — 艺人"]}，不确定返回空数组。"#,["title":title,"description":String(desc.prefix(2500))])
        }.value
        guard let rows = reply["rows"] as? [String],!rows.isEmpty else {throw Failure("未找到曲名，请尝试画面识别或保存视频音轨。")}
        return TrackList(source:"视频信息",rows:rows,videoTitle:title,spent:Engine.requestSpent)
    }

    static func query(_ line:String) -> String {
        line.replacingOccurrences(of:#"(?<!\d)(?:\d{1,2}:)?\d{1,3}:[0-5]\d(?!\d)"#,with:"",options:.regularExpression)
            .trimmingCharacters(in:CharacterSet.whitespaces.union(CharacterSet(charactersIn:"-—·,，[]【】|~～")))
    }
}
