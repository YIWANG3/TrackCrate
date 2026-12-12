import SwiftUI
import AppKit

let labels = ["codex":"Codex","claude":"Claude Code","gemini":"Gemini CLI"]
struct Entry:Identifiable {
    let id = UUID()
    let text:String
    let file:URL?
    let failed:Bool
}

@MainActor final class Downloader:ObservableObject {
    @Published var tools = Tools()
    @Published var backend = UserDefaults.standard.string(forKey:"provider") ?? "" {
        didSet {UserDefaults.standard.set(backend,forKey:"provider")}
    }
    @Published var note = "" {
        didSet { if oldValue != note { playlist = []; selected = []; status = ""; entries = [] } }
    }
    @Published var playlist:[String] = []
    @Published var selected = Set<Int>()
    var isPlaylist:Bool { Bili.id(note.trimmingCharacters(in:.whitespacesAndNewlines)) != nil || Bili.timedRows(note).count >= 3 }
    var action:String {
        if !playlist.isEmpty { return "下载所选 (\(selected.count))" }
        return isPlaylist ? "识别曲目" : "下载"
    }
    @Published var status = ""
    @Published var working = false
    @Published var choices:[Song] = []
    @Published var entries:[Entry] = []
    @Published var check = ""
    @Published var current = 0
    @Published var total = 0
    @Published var candidateTitle = ""
    @Published var stopAfterCurrent = false
    func stop() {
        stopAfterCurrent = true
        if !choices.isEmpty {select(nil)}
        status = "当前步骤结束后停止"
    }
    private var pending:CheckedContinuation<Song?,Never>?
    init() { refresh() }
    func refresh() {
        tools = Tools()
        if !tools.backends.contains(backend) {backend = tools.backends.first ?? ""}
        check = ""
    }
    func select(_ song:Song?) {
        choices = []
        pending?.resume(returning:song)
        pending = nil
    }
    func reveal() {
        do {
            try fm.createDirectory(at:music,withIntermediateDirectories:true)
            NSWorkspace.shared.open(music)
        } catch {status = error.localizedDescription}
    }
    func test() {
        let engine = Engine(tools:tools,backend:backend,root:music,report:{_ in})
        working = true
        check = "连接中…"
        Task {
            do {
                let ok = try await Task.detached {
                    try engine.ask(#"返回 {"ok":true}"#,[:])["ok"] as? Bool == true
                }.value
                check = ok ? "调用成功" : "响应异常"
            } catch {
                check = "调用失败"
                entries.insert(Entry(text:error.localizedDescription,file:nil,failed:true),at:0)
            }
            working = false
        }
    }
    func submit(frames:Bool = false, original:Bool = false) {
        let input = note.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !working && !input.isEmpty else {return}
        let engine = Engine(tools:tools,backend:backend,root:music) { message in
            DispatchQueue.main.async { self.status = message }
        }
        entries = []
        current = 0
        total = 0
        stopAfterCurrent = false
        working = true
        status = "正在解析…"
        Task {
            defer {
                working = false
                if stopAfterCurrent {status = "已停止";stopAfterCurrent = false}
            }
            var saved = 0, errors = 0, skipped = 0
            do {
                let items:[Object]
                if original, let bv = Bili.id(input) {
                    items = [["id":bv,"query":"视频音轨 · "+bv]]
                } else if !frames && !playlist.isEmpty {
                    items = selected.sorted().map { ["query":Bili.query(playlist[$0]),"browse":false] }
                    guard items.count <= 30 else {throw Failure("请一次选择最多 30 首")}
                    playlist = []
                    selected = []
                } else if isPlaylist {
                    let list:TrackList
                    let pasted = Bili.timedRows(input)
                    if frames, let bv = Bili.id(input) {
                        list = try await Task.detached {try engine.frameTracks(bv)}.value
                    } else if pasted.count >= 3 {
                        list = TrackList(source:"粘贴的歌单",rows:pasted)
                    } else if let id = Bili.id(input) {
                        list = try await Bili.fetch(id,engine:engine)
                    } else {throw Failure("未识别到 BV 号")}
                    if stopAfterCurrent {return}
                    playlist = list.rows
                    selected = Set(playlist.indices.prefix(30))
                    status = list.source+" · "+String(playlist.count)+" 首"
                    return
                } else {
                    items = try await Task.detached{try engine.interpret(input)}.value
                }
                guard items.count <= 30 else {throw Failure("一次最多 30 首，请分批添加")}
                total = items.count
                for (index,item) in items.enumerated() {
                    if stopAfterCurrent {return}
                    current = index + 1
                    let query = item["query"] as? String ?? item["id"] as? String ?? ""
                    do {
                        status = "处理第 \(index+1) / \(items.count) 首 · "+query
                        let key:String
                        if let id = item["id"] as? String {key=id}
                        else {
                            let browse = item["browse"] as? Bool ?? true
                            let (songs,certain) = try await Task.detached{try engine.match(query,browse:browse)}.value
                            if stopAfterCurrent {return}
                            if certain {key=songs[0].id}
                            else {
                                candidateTitle = query
                                status = "选择音源"
                                let chosen:Song? = await withCheckedContinuation { continuation in
                                    pending = continuation
                                    choices = songs
                                }
                                guard let chosen else {skipped+=1;continue}
                                key=chosen.id
                            }
                        }
                        let url = try await Task.detached {try engine.archive(key,query:query,bilibili:original)}.value
                        entries.removeAll{$0.file==url}
                        entries.insert(Entry(text:url.lastPathComponent,file:url,failed:false),at:0)
                        saved+=1
                    } catch {
                        errors+=1
                        entries.insert(Entry(text:query+" · "+error.localizedDescription,file:nil,failed:true),at:0)
                    }
                }
                status = "已下载 \(saved) 首"+(skipped>0 ? "  ·  跳过 \(skipped) 首":"")+(errors>0 ? "  ·  失败 \(errors) 首":"")
                if !stopAfterCurrent && errors==0 && skipped==0 {let summary = status; note=""; status = summary}
            } catch {
                status = "解析失败"
                entries.insert(Entry(text:error.localizedDescription,file:nil,failed:true),at:0)
            }
        }
    }
}

@main struct TrackCrateApp:App {
    @StateObject var downloader = Downloader()
    @Environment(\.openWindow) var openWindow
    var body:some Scene {
        Window("TrackCrate",id:"download") {Inbox(lib:downloader).preferredColorScheme(.dark)}
            .defaultSize(width:640,height:280).windowStyle(.hiddenTitleBar).windowResizability(.contentSize).windowBackgroundDragBehavior(.enabled)
        MenuBarExtra("TrackCrate",systemImage:"waveform") {
            Button("打开 TrackCrate"){openWindow(id:"download");NSApp.activate(ignoringOtherApps:true)}
            Button("打开下载目录"){downloader.reveal()}
            Divider()
            Button("退出"){NSApp.terminate(nil)}
        }
    }
}
