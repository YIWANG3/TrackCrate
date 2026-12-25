import Foundation

let home = FileManager.default.homeDirectoryForCurrentUser
let fm = FileManager.default
let music = home.appendingPathComponent("Desktop/Music/BGM")
let youtube = "https://www.youtube.com/watch?v="
typealias Object = [String:Any]
struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
struct Song: Identifiable, Equatable {
    let id: String
    let title: String
    let channel: String
    var duration: Double?

    var link: URL? { URL(string: youtube + id) }
}
/// One song of a download job, with the candidates its own search returned.
struct SongMatch {
    let query: String
    /// nil until somebody has judged whether the query names one recording.
    let browse: Bool?
    var songs = [Song]()
    /// The agent put the versions it picked first.
    var checked = false
    var certain = false
    var failure: String?
}
enum TrackMetadata {
    static let fields = [
        "title", "artist", "artists", "track", "album", "album_artist", "album_artists",
        "track_number", "disc_number", "composer", "genre", "genres", "tags", "categories",
        "release_date", "release_year", "language", "channel", "channel_id", "uploader",
        "upload_date", "isrc", "year", "tempo", "track number"
    ]

    static func discovery(row: String, source: String, video: String?, title: String?) -> Object {
        var result: Object = ["source": source, "query": Bili.query(row)]
        result["video_id"] = video
        result["video_title"] = title
        let stamps = row.replacingOccurrences(of: "：", with: ":")
            .matches(of: /(?:\d{1,2}:)?\d{1,3}:[0-5]\d/).map { String($0.output) }
        if !stamps.isEmpty { result["timestamps"] = stamps }
        return result
    }

    // Keep distinct playlist appearances when the same recording is found again.
    static func existingFile(in dir: URL, discovery: Object?) throws -> URL? {
        let sidecar = dir.appendingPathComponent("track.json")
        guard (try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              (try? sidecar.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let data = try? Data(contentsOf: sidecar),
              var metadata = try? JSONSerialization.jsonObject(with: data) as? Object,
              let name = metadata["audio"] as? String, !name.contains("/") else { return nil }
        let file = dir.appendingPathComponent(name)
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        if let discovery {
            var sources = metadata["discoveries"] as? [Object] ?? []
            if !sources.contains(where: { NSDictionary(dictionary: $0).isEqual(to: discovery) }) {
                sources.append(discovery)
                metadata["discoveries"] = sources
                try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
                    .write(to: sidecar, options: .atomic)
            }
        }
        return file.resolvingSymlinksInPath()
    }
}
struct Tools {
    var dirs = ["/opt/homebrew/bin","/usr/local/bin",home.path+"/.local/bin",home.path+"/.bun/bin",
                home.path+"/.volta/bin","/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin",
                "/Applications/Codex.app/Contents/Resources","/Applications/Ollama.app/Contents/Resources"]
    init() {
        let folder = home.path+"/.nvm/versions/node"
        dirs += ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted().reversed().map { folder+"/"+$0+"/bin" }
        dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin").components(separatedBy:":").filter{$0.hasPrefix("/")}
    }
    func find(_ tool: String) -> String? {
        dirs.map{$0+"/"+tool}.first{fm.isExecutableFile(atPath:$0)}
    }
    var backends: [String] { Subscription.allCases.map(\.rawValue).filter{find($0) != nil} }
    var missing: [String] { ["yt-dlp","ffmpeg","ffprobe"].filter{find($0) == nil} }
}
enum OCRRegion: String, CaseIterable, Identifiable {
    case bottom = "bottom"
    case full = "full"
    case top = "top"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .bottom: return "底部 44%（推荐）"
        case .full: return "全画面"
        case .top: return "顶部 44%"
        }
    }
    var cropFilter: String? {
        switch self {
        case .bottom: return "crop=iw:ih*0.44:0:ih*0.56"
        case .full: return nil
        case .top: return "crop=iw:ih*0.44:0:0"
        }
    }
}
struct EngineConfig {
    var review: ((String, String) -> Bool)?
    var cliTimeout: Double = 150
    var ocrInterval: Int = 6
    var ocrMaxMinutes: Int = 60
    var ocrRegion: OCRRegion = .bottom
}
// Shared by the detached parsing, matching and extraction steps of one submission.
final class JobCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    func cancel() { lock.withLock { stopped = true } }
    func check() throws {
        if lock.withLock({ stopped }) { throw CancellationError() }
    }
}

struct Engine {
    var cancellation = JobCancellation()
    let tools: Tools
    let backend: String
    let root: URL
    var config: EngineConfig = EngineConfig()
    let report: (String)->Void
    func run(_ tool: String, _ args: [String], input: String = "", timeout: Double = 150, executable: String? = nil,
             environment: [String:String]? = nil, useErrorOutput: Bool = false, in folder: URL? = nil) throws -> String {
        try cancellation.check()
        guard let path = executable ?? tools.find(tool) else { throw Failure("未检测到 "+tool) }
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:temp,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:temp) }
        let task = Process()
        task.executableURL = URL(fileURLWithPath:path)
        task.arguments = args
        task.currentDirectoryURL = folder ?? temp
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = tools.dirs.joined(separator:":")
        task.environment = environment ?? env
        func file(_ name:String) -> URL { temp.appendingPathComponent(name) }
        try Data(input.utf8).write(to:file("in"))
        let reader = try FileHandle(forReadingFrom:file("in"))
        try Data().write(to:file("out"))
        try Data().write(to:file("err"))
        let out = try FileHandle(forWritingTo:file("out"))
        let err = try FileHandle(forWritingTo:file("err"))
        defer { try? out.close(); try? err.close(); try? reader.close() }
        task.standardInput = reader
        task.standardOutput = out
        task.standardError = err
        let done = DispatchSemaphore(value:0)
        task.terminationHandler = { _ in done.signal() }
        try task.run()
        let deadline = DispatchTime.now() + timeout
        do {
            while done.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
                try cancellation.check()
                if DispatchTime.now() >= deadline {
                    throw Failure(tool + " 超时，请检查登录和网络连接")
                }
            }
        } catch {
            if task.isRunning { task.terminate() }
            if done.wait(timeout: .now() + 1) == .timedOut, task.isRunning {
                kill(task.processIdentifier, SIGKILL)
                task.waitUntilExit()
            }
            throw error
        }
        try cancellation.check()
        let output = try String(contentsOf:file("out"),encoding:.utf8)
        guard task.terminationStatus == 0 else {
            let detail = (try? String(contentsOf:file("err"),encoding:.utf8)) ?? ""
            throw Failure(tool+" · "+String((detail.isEmpty ? output : detail).suffix(450)))
        }
        if useErrorOutput {
            let diagnostic = try String(contentsOf: file("err"), encoding: .utf8)
            return output + diagnostic
        }
        return output
    }
    func parse(_ text:String) throws -> Object {
        guard let start = text.firstIndex(of:"{"),let end = text.lastIndex(of:"}"), start < end,
              let dict = try? JSONSerialization.jsonObject(with:Data(text[start...end].utf8)) as? Object
        else { throw Failure("无法解析返回内容 · "+String(text.prefix(160))) }
        return dict
    }
    static func valid(_ key:String) -> Bool {
        key.count == 11 && key.range(of:"^[a-zA-Z0-9_-]{11}$",options:.regularExpression) != nil
    }
    static func videoID(_ url:URL) -> String? {
        let host = url.host?.lowercased() ?? ""
        let segments = url.path.split(separator:"/")
        var key: String?
        if host == "youtu.be" { key = segments.first.map(String.init) }
        if ["youtube.com","www.youtube.com","music.youtube.com","m.youtube.com"].contains(host) {
            key = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first{$0.name == "v"}?.value
            if segments.count >= 2 && ["shorts","embed","live"].contains(String(segments[0])) { key = String(segments[1]) }
        }
        return key.flatMap{valid($0) ? $0 : nil}
    }
    let yt = ["--ignore-config","--no-playlist","--socket-timeout","15","--retries","2"]
    /// Song names that can be read without a model. A job gets a single agent request, so leave it for
    /// matching whenever possible. Anything that could be prose or several songs in a line returns nil.
    static func plainQueries(_ note:String) -> [String]? {
        guard note.range(of:#"(?i)://|www\.|\.com/|\bBV[a-z0-9]{10}\b"#,options:.regularExpression) == nil else {return nil}
        let lines = note.replacingOccurrences(of:"：",with:":").components(separatedBy:.newlines)
            .map{$0.trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty}
        // ASCII digits only. \d also covers 十 here, which would break titles such as 十年.
        let numbering = #"^[0-9]{1,3}[.、)）]\s*(?![0-9])"#
        let unclear = lines.count == 1 ? #"[、，,；;。！？]|\p{Han}:|和|以及|还有"# : #"[、，；;。！？]|\p{Han}:"#
        var queries = [String]()
        for line in lines {
            if lines.count > 1 {
                let entry = numbering + #"|\s[-–—]+\s|《[^《》]+》"#
                guard line.range(of:entry,options:.regularExpression) != nil || !Bili.timedRows(line).isEmpty else {return nil}
            }
            let name = lines.count > 1 ? line.replacingOccurrences(of:numbering,with:"",options:.regularExpression) : line
            let query = Bili.query(name)
            guard (2...80).contains(query.count), query.range(of:unclear,options:.regularExpression) == nil else {return nil}
            queries.append(query)
        }
        return queries.isEmpty ? nil : queries
    }
    /// The videos of a note that consists of nothing but YouTube links.
    static func links(_ note:String) -> [String]? {
        let lines = note.components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty}
        let ids = lines.compactMap{line in URL(string:line).flatMap{["http","https"].contains($0.scheme) ? videoID($0) : nil}}
        return ids.isEmpty || ids.count != lines.count ? nil : ids
    }
    /// Links are taken as they are before this, see `links`. `asked` tells the caller that reading the input already took the job's agent request.
    func interpret(_ note:String) throws -> (items:[Object],asked:Bool) {
        if let queries = Self.plainQueries(note) {return (queries.map{["query":$0]},false)}
        var context:Object = ["note":note]
        if let range = note.range(of:#"https?://[^\s，。！？）<>]+"#,options:.regularExpression),
           let url = URL(string:String(note[range])) {
            context["note"] = note.replacingCharacters(in:range,with:"[链接]")
            if url.host == "open.spotify.com" {
                var parts = URLComponents(string:"https://open.spotify.com/oembed")!
                parts.queryItems = [URLQueryItem(name:"url",value:"https://open.spotify.com"+url.path)]
                context["title"] = try parse(run("curl",["-fsS","--max-time","15",parts.url!.absoluteString]))["title"]
            } else {
                let link:String
                if let id = Self.videoID(url) { link = youtube+id }
                else if ["www.bilibili.com","b23.tv","m.bilibili.com"].contains(url.host ?? "") {
                    link = "https://"+(url.host ?? "")+url.path
                } else { throw Failure("支持 YouTube、B 站视频及 Spotify 单曲链接") }
                let meta = try parse(run("yt-dlp",yt+["-J","--skip-download","--",link]))
                for k in ["title","artist","track","description","uploader"] {
                    if let value = meta[k] as? String { context[k] = String(value.prefix(1800)) }
                }
            }
        }
        report("正在用 " + backend + " 解析曲名…")
        let result = try ask(#"按曲目解析 {"queries":["艺人 歌名 版本"],"browse":false}。只有歌手、风格、场景、模糊推荐、或用户只给了歌名未写歌手时，保留原关键词作为搜索短语并设 browse=true（让用户选择具体歌手/版本），不要返回空数组。歌单逐首输出，忽略时间戳，保留不同版本。仅当输入完全无意义或空白时返回空数组。"#,context)
        if let list = result["queries"] as? [String], !list.isEmpty {
            return (list.map{["query":$0,"browse":result["browse"] as? Bool ?? true]},true)
        }
        let plain = note.trimmingCharacters(in:.whitespacesAndNewlines)
        if !plain.contains("http://") && !plain.contains("https://") && plain.count >= 2 && plain.count <= 80 && !plain.contains("\n") {
            return ([["query":plain,"browse":true]],true)
        }
        throw Failure("请补充歌名、歌手或歌单评论")
    }
    private func search(_ query:String, limit:Int) throws -> [Song] {
        let data = try parse(run("yt-dlp",yt+["--flat-playlist","-J","--","ytsearch10:"+query]))
        var songs = [Song]()
        for row in data["entries"] as? [Object] ?? [] where songs.count < limit {
            guard let id = row["id"] as? String, Self.valid(id),let title = row["title"] as? String,
                  row["live_status"] as? String != "is_live", !songs.contains(where:{$0.id == id}) else {continue}
            let channel = row["channel"] as? String ?? row["uploader"] as? String ?? ""
            songs.append(Song(id:id,title:title,channel:channel,duration:(row["duration"] as? NSNumber)?.doubleValue))
        }
        guard !songs.isEmpty else {throw Failure("未找到音源")}
        return songs
    }

    /// Search YouTube for every song. A search that finds nothing only fails its own song.
    func find(_ requests:[(query:String,browse:Bool?)], limit:Int) throws -> [SongMatch] {
        var matches = [SongMatch]()
        for (index,request) in requests.enumerated() {
            report("搜索 YouTube" + (requests.count > 1 ? " \(index+1) / \(requests.count)" : "") + " · " + request.query)
            var match = SongMatch(query:request.query,browse:request.browse)
            do {
                match.songs = try search(request.query,limit:limit)
            } catch {
                try cancellation.check()
                match.failure = error.localizedDescription
            }
            matches.append(match)
        }
        return matches
    }

    /// Search every song first, then check the whole batch in one agent request.
    /// Without a usable reply each song keeps its first search results for a manual choice.
    func match(_ requests:[(query:String,browse:Bool?)], asking:Bool = true) throws -> (songs:[SongMatch],problem:String?) {
        // Long playlists send fewer candidates per song to keep the request reviewable.
        let found = try find(requests,limit:max(5,min(10,120 / max(1,requests.count))))
        var reply:(songs:[SongMatch],problem:String?) = asking ? try check(found) : (found,Self.requestSpent)
        for index in reply.songs.indices {reply.songs[index].songs = Array(reply.songs[index].songs.prefix(5))}
        return reply
    }

    /// One agent request for all songs. Those it can't judge come back unchanged.
    func check(_ found:[SongMatch]) throws -> (songs:[SongMatch],problem:String?) {
        var matches = found
        var payload = [Object]()
        for (index,match) in found.enumerated() where !match.songs.isEmpty {
            var row:Object = ["id":"S\(index+1)","query":match.query,"candidates":match.songs.map{
                ["id":$0.id,"title":$0.title,"channel":$0.channel,"duration":$0.duration ?? 0] as Object}]
            if let browse = match.browse {row["browse"] = browse}
            payload.append(row)
        }
        guard !payload.isEmpty else {return (found,nil)}
        report("核对歌手和版本" + (payload.count > 1 ? " · 共 \(payload.count) 首" : " · " + found[0].query))
        let reply:Object
        do {
            reply = try ask(Self.matchInstruction,["songs":payload])
        } catch {
            try cancellation.check()
            return (found,error.localizedDescription)
        }
        var seen = Set<String>()
        for row in reply["songs"] as? [Object] ?? [] {
            guard let id = row["id"] as? String, let index = matches.indices.first(where:{"S\($0+1)" == id}),
                  seen.insert(id).inserted else {continue}
            // Only this song's own candidates count, whatever the reply claims.
            var known = Dictionary(uniqueKeysWithValues:matches[index].songs.map{($0.id,$0)})
            let picks = (row["picks"] as? [String] ?? []).compactMap{known.removeValue(forKey:$0)}
            guard !picks.isEmpty else {continue}
            matches[index].songs = picks + matches[index].songs.filter{!picks.contains($0)}
            matches[index].checked = true
            matches[index].certain = matches[index].browse != true && row["certain"] as? Bool == true
        }
        return (matches,seen.isEmpty ? "Agent 未返回可用结果" : nil)
    }

    static let requestSpent = "本次 Agent 调用已用于解析曲名"

    static let matchInstruction = """
    songs 是同一批要下载的歌曲，逐首独立核对，每个 id 返回一条。picks 只能用该首自己的 candidates 中的 id，最合适的放在首位。
    优先 Topic 和官方纯音频，排除串烧、解说、剧情 MV 和错误版本。
    只有歌手、歌名、版本都确认才能 certain=true。不确定时 certain=false 并列最多三个备选，全部无关则 picks 为空。
    browse 为 true，或 query 只有歌手、风格、场景，或只有歌名未写歌手时，certain 必须为 false，并推荐最多三首不同歌曲或不同歌手的版本。
    仅返回 {"songs":[{"id":"S1","picks":["候选ID"],"certain":true}]}
    """
    func archive(_ key:String, query:String, bilibili:Bool = false, discovery: Object? = nil) throws -> URL {
        guard (bilibili ? Bili.id(key) == key : Self.valid(key)) else {throw Failure("视频 ID 无效")}
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        let link = bilibili ? "https://www.bilibili.com/video/"+key+"/" : youtube+key
        let target = root.appendingPathComponent(key)
        if let file = try TrackMetadata.existingFile(in: target, discovery: discovery) { return file }
        for dir in try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) where dir.lastPathComponent.hasSuffix("["+key+"]") {
            if let file = try TrackMetadata.existingFile(in: dir, discovery: discovery) { return file }
        }
        let stage = root.appendingPathComponent(".work-"+UUID().uuidString)
        try fm.createDirectory(at:stage,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:stage)}
        func isFile(_ url:URL) -> Bool {
            var folder:ObjCBool = false
            return fm.fileExists(atPath:url.path,isDirectory:&folder) && !folder.boolValue
        }
        let files = (try? fm.contentsOfDirectory(at:root.deletingLastPathComponent(),includingPropertiesForKeys:nil)) ?? []
        let source:URL
        var meta = Object()
        if let local = files.first(where:{$0.deletingPathExtension().lastPathComponent.hasSuffix("["+key+"]") && ["webm","opus","mp4","m4a"].contains($0.pathExtension) && isFile($0)}) {
            source = local
            meta["title"] = String(local.deletingPathExtension().lastPathComponent.dropLast(key.count + 2)).trimmingCharacters(in:.whitespaces)
        } else {
            report("正在下载 · "+query)
            // yt-dlp fills in % and $ in an output path, so it gets the name only.
            let data = try parse(run("yt-dlp",yt+["--no-simulate","--no-progress","-f","bestaudio/best","-J","-o","source.%(ext)s","--",link],timeout:600,in:stage))
            guard (bilibili || data["id"] as? String == key), let file = try fm.contentsOfDirectory(at:stage,includingPropertiesForKeys:nil).first(where:{$0.deletingPathExtension().lastPathComponent=="source"}) else {throw Failure("音源下载不完整")}
            source = file
            for k in TrackMetadata.fields where !(data[k] is NSNull) { meta[k] = data[k] }
        }
        report("提取并校验音频 · "+query)
        let probeFields = "stream=codec_name,sample_rate,channels:format=duration,bit_rate:format_tags:stream_tags"
        let info = try parse(run("ffprobe",["-v","error","-protocol_whitelist","file","-select_streams","a:0","-show_entries",probeFields,"-of","json",source.path]))
        guard let stream = (info["streams"] as? [Object])?.first, let codec = stream["codec_name"] as? String else {throw Failure("文件没有音轨")}
        let format = info["format"] as? Object
        let tagKeys = ["title":"track", "artist":"artist", "album":"album", "album_artist":"album_artist",
                       "genre":"genre", "composer":"composer", "date":"release_date", "track":"track_number",
                       "disc":"disc_number", "isrc":"isrc", "bpm":"tempo", "language":"language"]
        for tags in [format?["tags"], stream["tags"]].compactMap({ $0 as? Object }) {
            for (name, value) in tags {
                if let field = tagKeys[name.lowercased()], meta[field] == nil { meta[field] = value }
            }
        }
        meta["schema_version"] = 2
        meta["platform"] = bilibili ? "Bilibili" : "YouTube"
        meta["archived_at"] = ISO8601DateFormatter().string(from: Date())
        meta["sample_rate"] = stream["sample_rate"]
        meta["channels"] = stream["channels"]
        if let discovery { meta["discoveries"] = [discovery] }
        let ext = ["opus":"opus","aac":"m4a","mp3":"mp3","flac":"flac"][codec] ?? "mka"
        var title = meta["title"] as? String ?? key
        if let artist = meta["artist"] as? String, let track = meta["track"] as? String {title=artist+" - "+track}
        // A leading dot would hide the file.
        title = String(title.components(separatedBy:CharacterSet(charactersIn:"/:").union(.controlCharacters).union(.newlines)).joined(separator:"-").prefix(52))
            .replacingOccurrences(of:#"^[\s.]+|\s+$"#,with:"",options:.regularExpression)
        if title.isEmpty {title = key}
        let name = title+" ["+key+"]."+ext
        let audio = stage.appendingPathComponent(name)
        _ = try run("ffmpeg",["-nostdin","-v","error","-n","-protocol_whitelist","file","-i",source.path,"-map","0:a:0","-c:a","copy",audio.path])
        _ = try run("ffmpeg",["-v","error","-nostdin","-xerror","-protocol_whitelist","file","-i",audio.path,"-f","null","-"],timeout:300)
        if source.deletingLastPathComponent().resolvingSymlinksInPath().path == stage.resolvingSymlinksInPath().path {try fm.removeItem(at:source)}
        meta["duration"] = format?["duration"]
        meta["audio"]=name
        meta["codec"]=codec
        meta["id"]=key
        meta["query"]=query
        meta["url"]=link
        try JSONSerialization.data(withJSONObject:meta,options:[.prettyPrinted,.sortedKeys]).write(to:stage.appendingPathComponent("track.json"))
        // The folder is still there when only its audio was deleted.
        var final = root.appendingPathComponent(title+" ["+key+"]"), copy = 2
        while fm.fileExists(atPath:final.path) {
            final = root.appendingPathComponent(title+" (\(copy)) ["+key+"]")
            copy += 1
        }
        try fm.moveItem(at:stage,to:final)
        return final.appendingPathComponent(name).resolvingSymlinksInPath()
    }
}
