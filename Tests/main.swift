import Foundation

let title = "【地平线4】百万级录音棚听《Intro+A Moment Apart》—ODESZA《极限竞速：地平线4》BGM【Hi-Res】"
precondition(Bili.id("https://www.bilibili.com/video/BV12g4y137UA/?spm_id_from=333") == "BV12g4y137UA")
precondition(Bili.titleRows(title) == ["Intro — ODESZA","A Moment Apart — ODESZA"])
precondition(Bili.titleRows("《Song》—Artist") == ["Song — Artist"])
precondition(Bili.titleRows("游戏《地平线4》BGM").isEmpty)
precondition(Bili.timedRows("00:02 ABC\n03：54 Hello\n12:25 Song 13:01").count == 3)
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
let first = try engine.archive(key,query:"Test")
try fm.removeItem(at:fixture)
let second = try engine.archive(key,query:"Test")
precondition(first == second && fm.fileExists(atPath:second.path))
print("PASS: audio extraction, validation and duplicate detection")

// Names that a person typed plainly must not cost the job's only agent request.
let readable: [(String,[String]?)] = [
    ("Beyond 海阔天空 现场版",["Beyond 海阔天空 现场版"]), ("  晴天 - 周杰伦  ",["晴天 - 周杰伦"]), ("《晴天》周杰伦",["《晴天》周杰伦"]),
    ("1. 晴天 周杰伦\n2、十年 陈奕迅",["晴天 周杰伦","十年 陈奕迅"]), ("Fix You - Coldplay\n\nNumb - Linkin Park",["Fix You - Coldplay","Numb - Linkin Park"]),
    ("03：18 Meadow Iris\n04:06 Night Iris",["Meadow Iris","Night Iris"]),
    ("晴天、十年、海阔天空",nil), ("周杰伦的晴天和陈奕迅的十年",nil), ("昨天听到一首歌\n好像是周杰伦的",nil), ("歌名：晴天",nil),
    ("听听这首 https://youtu.be/ABC12345678",nil), ("看 BV12g4y137UA",nil), ("歌",nil), ("",nil)]
for (text,expected) in readable { precondition(Engine.plainQueries(text) == expected,text) }
let typed = try engine.interpret("Beyond 海阔天空")
precondition(!typed.asked && typed.items.count == 1 && typed.items[0]["browse"] == nil)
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
precondition(checked.songs[0].songs.map(\.id) == ["vid0001___4","vid0001___0"] && checked.songs[1].songs.map(\.id) == ["vid0002___9"])
precondition(checked.songs[2].failure == "未找到音源" && checked.songs[2].songs.isEmpty && checked.songs[3].songs.map(\.id) == ["vid0004___2"])
precondition(checked.songs[4].songs.map(\.id) == ["vid0005___0","vid0005___1","vid0005___2"] && checked.songs[5].songs.count == 3)
let long = try matching((1...30).map{("Song\($0)",false)},reply:#"{"songs":[]}"#)
precondition(requests().count == 1 && long.songs.count == 30 && long.problem != nil && long.songs.allSatisfy{!$0.certain && $0.songs.count == 3})
precondition(requests()[0].components(separatedBy:"\"channel\"").count - 1 == 150)
print("PASS: one request for the whole batch, strict per-song IDs, failed searches isolated")

let limited = try matching(batch,reply:"")
precondition(requests().count == 1 && limited.problem?.contains("额度") == true && limited.songs[0].songs.count == 3 && !limited.songs.contains{$0.certain})
let declined = try matching(batch,reply:"{}",allow:false)
precondition(requests().isEmpty && declined.problem == "已取消发送" && declined.songs[0].songs.count == 3)
let used = try matching(batch,reply:"{}",asking:false)
precondition(requests().isEmpty && used.problem != nil && used.songs[0].songs.count == 3)
let stopped = Engine(tools:fakeTools,backend:"codex",root:temp,report:{_ in})
stopped.cancellation.cancel()
do { _ = try stopped.match(batch); preconditionFailure("A cancelled batch continued") } catch is CancellationError {}
print("PASS: quota, refusal and a used request fall back to manual choices, cancellation stops the batch")

let root = temp.appendingPathComponent("local", isDirectory: true)
let cache = temp.appendingPathComponent("index.json")
let missing = try await TrackCatalog.load(from: root, index: cache).tracks
precondition(missing.isEmpty && !fm.fileExists(atPath: root.path))
let album = root.appendingPathComponent("album")
let stage = root.appendingPathComponent(".work-123")
let orphan = root.appendingPathComponent("orphan")
for dir in [album, stage, orphan] {
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
}
let manifest = Data(#"{"audio":"song.opus","title":"Video","track":"Song","artist":"Artist","duration":"123.200","album":"Café","release_year":2003,"tags":["現場","慢歌"]}"#.utf8)
try manifest.write(to: album.appendingPathComponent("track.json"))
try manifest.write(to: orphan.appendingPathComponent("track.json"))
try Data().write(to: stage.appendingPathComponent("partial.m4a"))
try Data().write(to: album.appendingPathComponent("song.opus"))
try Data().write(to: album.appendingPathComponent("other.FLAC"))
try Data().write(to: root.appendingPathComponent("Loose.mp3"))
try Data().write(to: root.appendingPathComponent("cover.png"))
try fm.createSymbolicLink(at: root.appendingPathComponent("alias.opus"), withDestinationURL: first)
try fm.createSymbolicLink(at: root.appendingPathComponent("outside"), withDestinationURL: first.deletingLastPathComponent())
let catalog = try await TrackCatalog.load(from: root, index: cache)
let local = catalog.tracks
precondition(local.count == 3 && Set(local.map(\.title)) == ["Song", "other", "Loose"])
let song = local.first { $0.title == "Song" }!
precondition(song.artist == "Artist" && song.duration == "2:03")
precondition(local.filter { $0.title != "Song" }.allSatisfy { $0.artist == nil })
precondition(catalog.search("cafe 现场 2003 ARTIST").map(\.title) == ["Song"])
precondition(catalog.search("Artist 1998").isEmpty)
let cached = try await TrackCatalog.load(from: root, index: cache)
precondition(cached.search("現場").map(\.file) == [song.file])
try fm.removeItem(at: root.appendingPathComponent("Loose.mp3"))
try Data("invalid".utf8).write(to: album.appendingPathComponent("track.json"))
let fallback = try await TrackCatalog.load(from: root, index: cache).tracks
precondition(fallback.count == 2 && fallback.contains { $0.title == "song" })
print("PASS: local archive, nested files, metadata, fallbacks, hidden and missing files")

let discovery = TrackMetadata.discovery(row: "02：31 Test 05:08", source: "B 站评论", video: "BV12g4y137UA", title: "Fixture playlist")
for _ in 0..<2 { _ = try engine.archive(key, query: "Test", discovery: discovery) }
let data = try Data(contentsOf: first.deletingLastPathComponent().appendingPathComponent("track.json"))
let metadata = try JSONSerialization.jsonObject(with: data) as! Object
let sources = metadata["discoveries"] as! [Object]
precondition(sources.count == 1 && sources[0]["timestamps"] as? [String] == ["02:31", "05:08"])
precondition(metadata["album"] as? String == "Blue Hour" && metadata["artist"] as? String == "Guest")
precondition(metadata["schema_version"] as? Int == 2 && metadata["sample_rate"] != nil)
let archived = try await TrackCatalog.load(from: engine.root, index: cache)
precondition(archived.tracks.count == 1 && archived.tracks[0].title == "Test")
precondition(archived.search("guest BLUE ambient 05:08 playlist").count == 1)
precondition(archived.search("https://www.bilibili.com/video/BV12g4y137UA/?spm_id_from=test").count == 1)
precondition(archived.search("https://youtu.be/" + key).count == 1)
try Data("corrupt cache".utf8).write(to: cache)
let rebuilt = try await TrackCatalog.load(from: engine.root, index: cache)
precondition(rebuilt.search("02:31").count == 1)
print("PASS: catalog refresh, embedded tags, source tracing, rebuild and mixed-language search")
