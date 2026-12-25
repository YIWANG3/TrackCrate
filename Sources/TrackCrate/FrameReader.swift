import Foundation
import Vision

extension Engine {
    func frameTracks(_ bv:String) throws -> TrackList {
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:folder)}
        report("正在获取视频画面 · 仅用于本地识别…")
        let url = "https://www.bilibili.com/video/"+bv+"/"
        _ = try run("yt-dlp",yt+["-f","bv[height<=720]/b[height<=720]/wv/w","--no-progress","-o","clip.%(ext)s","--",url],timeout:600,in:folder)
        guard let video = try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).first(where:{$0.deletingPathExtension().lastPathComponent=="clip"}) else {throw Failure("未能获取可读视频")}
        let interval = max(1, config.ocrInterval)
        let maxSeconds = max(60, config.ocrMaxMinutes * 60)
        report("每 \(interval) 秒抽取画面…")
        var filters = ["fps=1/\(interval)", "scale=1280:-2"]
        if let crop = config.ocrRegion.cropFilter { filters.append(crop) }
        filters += ["format=gray", "eq=contrast=1.8:brightness=0.06"]
        _ = try run("ffmpeg",["-nostdin","-v","error","-protocol_whitelist","file","-i",video.path,"-t",String(maxSeconds),"-vf",filters.joined(separator:","),"-q:v","3",folder.path+"/%05d.jpg"],timeout:300)
        let frames = try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).filter{$0.pathExtension=="jpg"}.sorted{$0.path<$1.path}
        var snippets = [String]()
        var seen = Set<String>()
        for (index,frame) in frames.enumerated() {
            try cancellation.check()
            if index % 10 == 0 { report("本地识别歌曲卡片 · "+String(index+1)+" / "+String(frames.count)) }
            let lines:[String] = try autoreleasepool {
                let request = VNRecognizeTextRequest()
                request.recognitionLanguages = ["zh-Hans","zh-Hant","en-US"]
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                try VNImageRequestHandler(url:frame).perform([request])
                return (request.results ?? []).compactMap { item in
                    guard let top = item.topCandidates(1).first, top.confidence > 0.22 else {return nil}
                    return top.string
                }
            }
            guard !lines.isEmpty else {continue}
            let text = lines.joined(separator:" | ")
            if seen.insert(text).inserted {
                let seconds = index*interval + interval/2
                snippets.append(String(format:"%02d:%02d ",seconds/60,seconds%60)+String(text.prefix(120)))
            }
        }
        guard !snippets.isEmpty else {throw Failure("未读到画面文字，请粘贴歌单评论")}
        report("正在核对画面中的曲名、艺人和版本…")
        let result = try ask(#"下面是按时间排列的视频画面 OCR。只提取明确出现的歌曲卡片，按时间排序，结合重复画面纠正错字。排除普通口播字幕、歌词、节目名和广告。不补写推测曲目。相同歌曲相同版本合并，Acoustic、Live、原版分开。返回 {"rows":["歌名 歌手 版本 mm:ss"]}，没有可确认曲目时返回空数组。"#,["frames":snippets])
        guard let rows = result["rows"] as? [String],!rows.isEmpty else {throw Failure("未识别到歌曲卡片，可粘贴歌单评论")}
        return TrackList(source:"画面识别 · 约每 \(interval) 秒抽帧",rows:rows)
    }
}
