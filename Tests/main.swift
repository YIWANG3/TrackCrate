import Foundation

let title = "【地平线4】百万级录音棚听《Intro+A Moment Apart》—ODESZA《极限竞速：地平线4》BGM【Hi-Res】"
precondition(Bili.id("https://www.bilibili.com/video/BV12g4y137UA/?spm_id_from=333") == "BV12g4y137UA")
precondition(Bili.titleRows(title) == ["Intro — ODESZA","A Moment Apart — ODESZA"])
precondition(Bili.titleRows("《Song》—Artist") == ["Song — Artist"])
precondition(Bili.titleRows("游戏《地平线4》BGM").isEmpty)
precondition(Bili.timedRows("00:02 ABC\n03：54 Hello\n12:25 Song 13:01").count == 3)
precondition(Bili.timedRows("00:03 Rain\n04:30 Rain\n04:30 Rain") == ["00:03 Rain", "04:30 Rain"])
precondition(Bili.query("12:25 Song 13:01") == "Song")
precondition(OCRRegion.bottom.cropFilter == "crop=iw:ih*0.44:0:ih*0.56")
precondition(OCRRegion.full.cropFilter == nil)
precondition(OCRRegion.top.cropFilter == "crop=iw:ih*0.44:0:0")
precondition(EngineConfig().cliTimeout == 150 && EngineConfig().ocrInterval == 6 && EngineConfig().ocrMaxMinutes == 60)
print("PASS: links, titles, medleys and timestamps")

let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try fm.createDirectory(at:temp,withIntermediateDirectories:true)
defer {try? fm.removeItem(at:temp)}
let engine = Engine(tools:Tools(),backend:"",root:temp.appendingPathComponent("BGM"),report:{_ in})
let key = "ABC12345678"
let fixture = temp.appendingPathComponent("Test ["+key+"].m4a")
_ = try engine.run("ffmpeg",["-v","error","-f","lavfi","-i","anullsrc=d=0.5","-c:a","aac",
                             "-metadata","album=Blue Hour","-metadata","genre=Ambient","-metadata","artist=Guest",fixture.path])
let first = try engine.archive(Video(.youtube,key)!,query:"Test")
try fm.removeItem(at:fixture)
let second = try engine.archive(Video(.youtube,key)!,query:"Test")
precondition(first == second && fm.fileExists(atPath:second.path))
/// The names in a file, as other players read them.
func names(in file: URL) throws -> [String] {
    let info = try engine.parse(engine.run("ffprobe", ["-v", "error", "-show_entries", "format_tags:stream_tags", "-of", "json", file.path]))
    let tags = ([info["format"] as? Object] + (info["streams"] as? [Object] ?? [])).compactMap { $0?["tags"] as? Object }
        .reduce(into: [String: String]()) { all, some in for (key, value) in some { all[key.lowercased()] = value as? String } }
    return [tags["title"] ?? "", tags["artist"] ?? ""]
}
precondition(try! names(in: first) == ["Test", "Guest"])
// The source has names of its own, in the place Ogg has for them.
let named = "ABC1234567N", old = temp.appendingPathComponent("Old [" + named + "].opus")
_ = try engine.run("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "anullsrc=d=0.5", "-c:a", "libopus", "-metadata:s:a:0", "title=Old", "-metadata:s:a:0", "artist=Old", old.path])
let renamed = try engine.archive(Video(.youtube, named)!, query: "Test", title: "夜=航\n $1", artist: "陈绮贞")
precondition(renamed.pathExtension == "opus" && (try! names(in: renamed)) == ["夜=航 $1", "陈绮贞"], "\(try! names(in: renamed))")
try fm.removeItem(at: old)
try fm.removeItem(at: renamed.deletingLastPathComponent())
for (title, channel, artist, track) in [("Ariana Grande - past life (lyric visualizer)", "Ariana Grande", "Ariana Grande", "past life (lyric visualizer)"),
    ("Ariana Grande – past life", "ArianaGrandeVEVO", "Ariana Grande", "past life"), ("陳綺貞 - 旅行的意義", "陈绮贞", "陳綺貞", "旅行的意義"),
    ("Meadow", "Iris - Topic", "Iris", "Meadow"), ("Iris - Meadow - Live", "Iris - Topic", "Iris", "Meadow - Live")] {
    let found = TrackMetadata.names(in: title, on: channel)
    precondition(found?.artist == artist && found?.track == track, "\(title): \(String(describing: found))")
}
for (title, channel) in [("Iris - Meadow", "Some Uploader"), ("Iris-Meadow", "Iris"), ("Iris", "Iris"), ("Meadow - Iris", "Iris"), ("Meadow", ""), (" - Meadow", ""), ("Meadow", "VEVO")] {
    precondition(TrackMetadata.names(in: title, on: channel) == nil, title)
}
print("PASS: audio extraction, validation, names in the file and duplicate detection")

// Names that a person typed plainly must not cost the job's only agent request.
let readable: [(String,[String]?)] = [
    ("Beyond 海阔天空 现场版",["Beyond 海阔天空 现场版"]), ("  晴天 - 周杰伦  ",["晴天 - 周杰伦"]), ("《晴天》周杰伦",["《晴天》周杰伦"]),
    ("1. 晴天 周杰伦\n2、十年 陈奕迅",["晴天 周杰伦","十年 陈奕迅"]), ("Fix You - Coldplay\n\nNumb - Linkin Park",["Fix You - Coldplay","Numb - Linkin Park"]),
    ("03：18 Meadow Iris\n04:06 Night Iris",["Meadow Iris","Night Iris"]),
    ("晴天、十年、海阔天空",nil), ("周杰伦的晴天和陈奕迅的十年",nil), ("昨天听到一首歌\n好像是周杰伦的",nil), ("歌名：晴天",nil),
    ("听听这首 https://youtu.be/ABC12345678",nil), ("看 BV12g4y137UA",nil), ("歌",nil), ("",nil)]
for (text,expected) in readable { precondition(Engine.plainQueries(text) == expected,text) }
precondition(Engine.links(" https://youtu.be/ABC12345678?t=3 \n\nhttps://www.youtube.com/watch?v=ABC12345679")!.map(\.id) == ["ABC12345678","ABC12345679"])
for text in ["", "晴天", "听 https://youtu.be/ABC12345678", "https://youtu.be/ABC12345678\n晴天", "https://example.com/ABC12345678"] { precondition(Engine.links(text) == nil,text) }
let typed = try engine.interpret("Beyond 海阔天空")
precondition(!typed.asked && typed.songs.map(\.query) == ["Beyond 海阔天空"] && typed.songs[0].browse == nil)
for text in ["想找一首适合航拍的歌","有没有类似 golden hour 的","帮我找周杰伦的歌","适合雪山的配乐"] { precondition(Engine.plainQueries(text) == nil,text) }
for text in ["有没有人告诉你 陈楚生","JVKE的热门BGM"] { precondition(Engine.plainQueries(text) == [text],text) }
do { _ = try engine.interpret("【】 03:42",asking:false); preconditionFailure("Nothing is left to search for, and no agent may be asked") } catch let error as Failure { precondition(error.message.contains("歌名")) }
let direct = try engine.interpret("晴天 周杰伦\n十年，陈奕迅",asking:false)
precondition(!direct.asked && direct.songs.count == 2,"Every line is searched when the user wants no agent")
print("PASS: typed names and plain lists are read without an agent")

// Fake command line tools. The scripts log every agent request, so the count is the real one.
for name in ["CODEX_API_KEY","OPENAI_API_KEY","OPENAI_BASE_URL","CODEX_HOME","OPENAI_API_BASE"] {unsetenv(name)}
let bin = temp.appendingPathComponent("bin"), log = temp.appendingPathComponent("requests"), answer = temp.appendingPathComponent("answer")
try fm.createDirectory(at:bin,withIntermediateDirectories:true)
func script(_ name:String, _ body:String) throws {
    let file = bin.appendingPathComponent(name)
    try Data(("#!/bin/sh\n"+body).utf8).write(to:file)
    try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:file.path)
}
try script("yt-dlp","""
for last; do :; done
case "$last" in
*Broken*) echo '{"entries":[]}';;
*) k=$(printf '%s' "$last" | sed 's/.*Song\\([0-9]*\\).*/\\1/'); printf '{"entries":['
   for i in 0 1 2 3 4 5 6 7 8 9; do [ $i = 0 ] || printf ,; printf '{"id":"vid%04d___%d","title":"Song%s take %d","channel":"C"}' "$k" $i "$k" $i; done; printf ']}';;
esac
""")
try script("codex","""
if [ "$1" = login ]; then echo 'Logged in using ChatGPT' >&2; exit 0; fi
cat >> '\(log.path)'; printf '\\n#END\\n' >> '\(log.path)'
[ -s '\(answer.path)' ] || { echo 'quota exceeded' >&2; exit 1; }
cat '\(answer.path)'
""")
var fakeTools = Tools()
fakeTools.dirs = [bin.path,"/usr/bin","/bin"]
func requests() -> [String] {
    let text = (try? String(contentsOf:log,encoding:.utf8)) ?? ""
    return text.components(separatedBy:"\n#END\n").filter{!$0.isEmpty}
}
func matching(_ songs:[(query:String,browse:Bool?)], reply:String, allow:Bool = true, asking:Bool = true) throws -> (songs:[SongMatch],problem:String?) {
    try? fm.removeItem(at:log)
    try Data(reply.utf8).write(to:answer)
    var config = EngineConfig()
    config.review = {_,_ in allow}
    return try Engine(tools:fakeTools,backend:"codex",root:temp,config:config,report:{_ in}).match(songs,asking:asking)
}
let batch: [(query:String,browse:Bool?)] = [("Song1",false),("Song2",nil),("Broken",false),("Song4",true),("Song5",false),("Song6",false)]
let checked = try matching(batch,reply:#"""
{"songs":[{"id":"S1","picks":["vid0001___4","vid0001___4","vid0001___0"],"certain":true},{"id":"S2","picks":["vid0002___9"],"certain":true},
{"id":"S3","picks":["vid0001___1"],"certain":true},{"id":"S4","picks":["vid0004___2"],"certain":true},{"id":"S5","picks":["vid0001___1"],"certain":true},
{"id":"S1","picks":["vid0001___7"],"certain":true},{"id":"S99","picks":["vid0001___1"],"certain":true}]}
"""#)
let sent = requests()
precondition(sent.count == 1 && checked.problem == nil && checked.songs.map(\.query) == batch.map(\.query))
precondition([1,2,4,5,6].allSatisfy{sent[0].contains("\"S\($0)\"")} && !sent[0].contains("Broken"))
precondition(checked.songs.map(\.certain) == [true,true,false,false,false,false])
precondition(checked.songs[0].songs.map(\.id) == ["vid0001___4","vid0001___0","vid0001___1","vid0001___2","vid0001___3"] && checked.songs[1].songs[0].id == "vid0002___9")
precondition(checked.songs[2].failure == "未找到音源" && checked.songs[2].songs.isEmpty && checked.songs[3].songs[0].id == "vid0004___2")
precondition(checked.songs[4].songs.map(\.id) == (0..<5).map{"vid0005___\($0)"} && checked.songs[5].songs.count == 5)
let long = try matching((1...30).map{("Song\($0)",false)},reply:#"{"songs":[]}"#)
precondition(requests().count == 1 && long.songs.count == 30 && long.problem != nil && long.songs.allSatisfy{!$0.certain && $0.songs.count == 5})
precondition(requests()[0].components(separatedBy:"\"channel\"").count - 1 == 150)
precondition(checked.songs.map(\.checked) == [true,true,false,true,false,false])
print("PASS: one request for the whole batch, strict per-song IDs, failed searches isolated")

let limited = try matching(batch,reply:"")
precondition(requests().count == 1 && limited.problem?.contains("额度") == true && limited.songs[0].songs.count == 5 && !limited.songs.contains{$0.certain})
let declined = try matching(batch,reply:"{}",allow:false)
precondition(requests().isEmpty && declined.problem == "已取消发送" && declined.songs[0].songs.count == 5)
let used = try matching(batch,reply:"{}",asking:false)
precondition(requests().isEmpty && used.problem != nil && used.songs[0].songs.count == 5)
let stopped = Engine(tools:fakeTools,backend:"codex",root:temp,report:{_ in})
stopped.cancellation.cancel()
do { _ = try stopped.match(batch); preconditionFailure("A cancelled batch continued") } catch is CancellationError {}
// Reading a playlist takes the request too, so whoever matches it afterwards is told.
try Data(#"{"rows":["Song1 — Iris"]}"#.utf8).write(to:answer)
do {
    let reader = Engine(tools:fakeTools,backend:"codex",root:temp,report:{_ in})
    let list = try await Bili.fromMetadata(["title":"Mix","description":"no times"],engine:reader)
    precondition(list.rows == ["Song1 — Iris"] && list.spent == Engine.requestSpent)
    let plain = try await Bili.fromMetadata(["title":"《晴天》 - 周杰伦"],engine:reader)
    precondition(plain.spent == nil)
}
print("PASS: quota, refusal and a used request fall back to manual choices, cancellation stops the batch")

let discovery = TrackMetadata.discovery(row: "02：31 Test 05:08", source: "B 站评论", video: "BV12g4y137UA", title: "Fixture playlist")
for _ in 0..<2 { _ = try engine.archive(Video(.youtube, key)!, query: "Test", discovery: discovery) }
let data = try Data(contentsOf: first.deletingLastPathComponent().appendingPathComponent("track.json"))
let metadata = try JSONSerialization.jsonObject(with: data) as! Object
let sources = metadata["discoveries"] as! [Object]
precondition(sources.count == 1 && sources[0]["timestamps"] as? [String] == ["02:31", "05:08"])
precondition(metadata["album"] as? String == "Blue Hour" && metadata["artist"] as? String == "Guest")
precondition(metadata["schema_version"] as? Int == 2 && metadata["sample_rate"] != nil)
let archived = TrackCollection(at: temp.appendingPathComponent("test.tccatalog"), folder: engine.root)
await archived.sync()
precondition(archived.items.count == 1 && archived.items[0].title == "Test" && archived.items[0].files == [first.canonical])
precondition(archived.search("guest BLUE ambient 05:08 playlist").count == 1)
precondition(archived.search("https://www.bilibili.com/video/BV12g4y137UA/?spm_id_from=test").count == 1)
precondition(archived.search("https://youtu.be/" + key).count == 1 && archived.search("02:31").count == 1)
print("PASS: a download is found again by its tags, recording and playlist")


// Rate limits are shared across jobs, but only within one platform.
// A cancellation, login requirement or missing video never penalises a different recording.
do {
    var now = 0.0, attempts = 0
    let session = SiteSession(now: { now })
    let failure = SiteFailure.parse("HTTP Error 429: Too Many Requests\nRetry-After: 40")!
    precondition(failure.reason == .limited && failure.cooldown == 40)
    do { try session.perform(.bilibili) { throw failure } } catch {}
    now += 39
    _ = try? session.perform(.bilibili) { attempts += 1 }
    precondition(attempts == 0)
    try session.perform(.youtube) { attempts += 1 }
    now += 2
    try session.perform(.bilibili) { attempts += 1 }
    for error: Error in [CancellationError(), SiteFailure(reason: .unavailable), SiteFailure(reason: .login)] {
        do { try session.perform(.bilibili) { throw error } } catch {}
        try session.perform(.bilibili) { attempts += 1 }
    }
    precondition(attempts == 5)
    var without = Tools()
    without.dirs = [bin.path]
    let absent = Engine(tools: without, backend: "", root: temp, config: EngineConfig(sites: [.bilibili]), report: { _ in })
    let missing = try absent.find([("Song1", false)], limit: 5)
    precondition(missing.first?.failure?.contains("bilibili-cli") == true && missing[0].songs.isEmpty)
    print("PASS: separate platform cooldowns, retry-after, missing bili-cli is explicit")
}
