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
