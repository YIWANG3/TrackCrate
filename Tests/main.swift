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
_ = try engine.run("ffmpeg",["-v","error","-f","lavfi","-i","sine=frequency=440:duration=0.2","-c:a","aac",fixture.path])
let first = try engine.archive(key,query:"Test")
try fm.removeItem(at:fixture)
let second = try engine.archive(key,query:"Test")
precondition(first == second && fm.fileExists(atPath:second.path))
print("PASS: audio extraction, validation and duplicate detection")
