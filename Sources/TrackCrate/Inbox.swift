import SwiftUI
import AppKit

private let ink = Color(red:0.092,green:0.095,blue:0.105)
private let tile = Color.white.opacity(0.05)
private let accent = Color(red:1,green:0.61,blue:0.34)

struct Inbox:View {
    @ObservedObject var lib:Downloader
    @State private var settings = false
    @FocusState private var focused:Bool
    private var bv:String? {Bili.id(lib.note.trimmingCharacters(in:.whitespacesAndNewlines))}
    private var canSubmit:Bool {
        !lib.working && !lib.note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        (lib.playlist.isEmpty || !lib.selected.isEmpty) && (lib.tools.missing.isEmpty || (lib.isPlaylist && lib.playlist.isEmpty))
    }
    var body:some View {
        VStack(spacing:0) {
            header
            VStack(spacing:14) {
                editor
                actions
            }.padding(.horizontal,22).padding(.bottom,18)
            if !lib.status.isEmpty || !lib.entries.isEmpty || !lib.tools.missing.isEmpty {
                Divider()
                statusBar
                results
            }
        }.frame(width:640)
        .background(ink.ignoresSafeArea())
        .onAppear {focused=true}
    }
    private var header:some View {
        HStack(spacing:10) {
            HStack(spacing:2.5) {
                ForEach(Array([7,15,23,12,19,9].enumerated()),id:\.offset) { _,h in
                    Capsule().fill(accent).frame(width:3,height:CGFloat(h))
                }
            }.accessibilityHidden(true)
            Text("Track").font(.system(size:19,weight:.bold,design:.rounded)).tracking(0.4)
            Text("Crate").font(.system(size:19,weight:.regular)).foregroundStyle(.secondary).padding(.leading,-9)
            Spacer()
            Button {lib.reveal()} label:{Label("下载目录",systemImage:"folder").frame(height:28)}
                .help("~/Desktop/Music/BGM")
            Divider().frame(height:14)
            Button {settings.toggle()} label:{Image(systemName:"slider.horizontal.3").frame(width:28,height:28)}
                .help("模型与工具").accessibilityLabel("模型与工具")
                .popover(isPresented:$settings) {ToolSettings(lib:lib)}
        }.buttonStyle(.plain).padding(.horizontal,22).frame(height:56)
    }
    private var editor:some View {
        HStack(alignment:.top,spacing:10) {
            if let bv, !lib.note.contains("\n") {
                Image(systemName:"play.rectangle.fill").font(.title2).foregroundStyle(accent)
                VStack(alignment:.leading,spacing:5) {
                    Text("哔哩哔哩").font(.system(size:14,weight:.medium))
                    Text(bv).font(.system(size:12,design:.monospaced)).foregroundStyle(.secondary)
                }.help(lib.note)
                Spacer()
            } else {
                ZStack(alignment:.topLeading) {
                    TextEditor(text:$lib.note).focused($focused).scrollContentBackground(.hidden)
                        .font(.system(size:15)).lineSpacing(3).disabled(lib.working)
                        .accessibilityLabel("音乐描述、链接或歌单")
                    if lib.note.isEmpty {
                        Text("粘贴视频链接、歌单，或输入歌名和歌手")
                            .font(.system(size:15)).foregroundStyle(.secondary).padding(.leading,5).allowsHitTesting(false)
                    }
                }.frame(height:lib.note.contains("\n") ? 100:46)
            }
            Button {
                if let value=NSPasteboard.general.string(forType:.string) {lib.note=value.trimmingCharacters(in:.whitespacesAndNewlines);focused=true}
            } label:{Image(systemName:"doc.on.clipboard").frame(width:24,height:24)}
                .help("粘贴并替换").accessibilityLabel("粘贴并替换")
            if !lib.note.isEmpty {
                Button {lib.note="";focused=true} label:{Image(systemName:"xmark.circle.fill").frame(width:22,height:24)}
                    .help("清空").accessibilityLabel("清空")
            }
        }.disabled(lib.working).buttonStyle(.plain).padding(14)
        .background(tile,in:.rect(cornerRadius:10))
        .overlay(RoundedRectangle(cornerRadius:10).stroke(focused ? accent.opacity(0.55):.white.opacity(0.12)))
    }
    private var actions:some View {
        HStack(spacing:18) {
            Menu {
                ForEach(lib.tools.backends,id:\.self) {name in
                    Button(labels[name] ?? name){lib.backend=name;lib.check=""}
                }
            } label:{Label(labels[lib.backend] ?? "仅链接",systemImage:"cpu")}
                .menuStyle(.borderlessButton).fixedSize().disabled(lib.working || lib.tools.backends.isEmpty)
            Spacer()
            if lib.working {
                Button(lib.stopAfterCurrent ? "正在停止…" : "停止任务"){lib.stop()}.disabled(lib.stopAfterCurrent).frame(height:34)
            } else {
                if bv != nil {
                    Button("画面识别"){lib.submit(frames:true)}.help("本地抽帧识别前 60 分钟的曲名").disabled(!lib.tools.missing.isEmpty)
                    Button("保存视频音轨"){lib.submit(original:true)}.help("直接保存原视频音轨，不分曲").disabled(!lib.tools.missing.isEmpty)
                }
                Button {lib.submit()} label:{
                    HStack(spacing:8) {
                        Text(lib.action).fontWeight(.semibold)
                        Text("⌘↩").font(.caption).opacity(0.7)
                    }.padding(.horizontal,15).frame(height:34)
                    .foregroundStyle(canSubmit ? Color.black:Color.secondary)
                    .background(canSubmit ? accent:tile,in:.rect(cornerRadius:8))
                }.keyboardShortcut(.return,modifiers:.command).disabled(!canSubmit)
            }
        }.buttonStyle(.plain)
    }
    @ViewBuilder private var results:some View {
        if !lib.choices.isEmpty {
            VStack(spacing:5) {
                ForEach(lib.choices) {song in Candidate(song:song){lib.select(song)}}
            }.padding(.horizontal,16).padding(.bottom,16)
        } else if !lib.playlist.isEmpty && !lib.working {
            ScrollView {
                LazyVStack(spacing:1) {
                    ForEach(lib.playlist.indices,id:\.self) {index in
                        PlaylistRow(line:lib.playlist[index],selected:lib.selected.contains(index)) {
                            if lib.selected.contains(index) {lib.selected.remove(index)}
                            else if lib.selected.count < 30 {lib.selected.insert(index)}
                        }
                    }
                }
            }.frame(height:min(280,CGFloat(lib.playlist.count)*40)).padding(.horizontal,14).padding(.bottom,14)
        } else if lib.entries.count == 1 {
            DownloadResult(entry:lib.entries[0]).fixedSize(horizontal:false,vertical:true).padding(.horizontal,16).padding(.bottom,16)
        } else if !lib.entries.isEmpty {
            ScrollView {
                LazyVStack {ForEach(lib.entries){entry in DownloadResult(entry:entry)}}
            }.frame(height:min(260,CGFloat(lib.entries.count)*58)).padding(.horizontal,16).padding(.bottom,16)
        }
    }
    private var statusBar:some View {
        HStack(spacing:9) {
            if lib.working && lib.choices.isEmpty {ProgressView().controlSize(.small)}
            if !lib.tools.missing.isEmpty && lib.status.isEmpty {
                Text("缺少 "+lib.tools.missing.joined(separator:"、")).foregroundStyle(.orange)
            } else if lib.status.isEmpty {
                Image(systemName:"folder").foregroundStyle(.secondary)
                Text("~/Desktop/Music/BGM").foregroundStyle(.secondary)
                Spacer()
                Text("⌘ ↩  提交").foregroundStyle(.secondary)
            } else {
                Text(lib.choices.isEmpty ? lib.status : "选择音源 · "+lib.candidateTitle)
                    .lineLimit(1).truncationMode(.middle).help(lib.status)
                Spacer()
                if lib.working && lib.total>1 {
                    Text("\(lib.current) / \(lib.total)").monospacedDigit().foregroundStyle(.secondary)
                }
                if !lib.playlist.isEmpty && !lib.working {
                    Button(lib.selected.isEmpty ? (lib.playlist.count>30 ? "选择前 30 首":"全选"):"取消全选") {
                        lib.selected = lib.selected.isEmpty ? Set(lib.playlist.indices.prefix(30)):[]
                    }.buttonStyle(.plain)
                }
                if !lib.choices.isEmpty {Button("跳过"){lib.select(nil)}.buttonStyle(.glass)}
                if !lib.working && lib.playlist.isEmpty && !lib.entries.isEmpty {
                    Button("关闭"){lib.entries=[];lib.status="";focused=true}.buttonStyle(.plain)
                }
            }
        }.font(.system(size:12,weight:.medium)).frame(height:32)
            .padding(.horizontal,16).padding(.vertical,6)
    }
}

private struct PlaylistRow:View {
    let line:String
    let selected:Bool
    let toggle:()->Void
    @State private var hover = false
    var body:some View {
        Button(action:toggle) {
            HStack(spacing:12) {
                Image(systemName:selected ? "checkmark.circle.fill":"circle")
                    .font(.system(size:16)).foregroundStyle(selected ? accent:.gray)
                Text(Bili.query(line)).lineLimit(1)
                Spacer()
                Text(line.matches(of:/\d{1,3}:\d\d/).map{String($0.output)}.joined(separator:"  ·  "))
                    .monospacedDigit().font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal,12).frame(height:39)
                .background(.white.opacity(hover ? 0.115 : selected ? 0.035:0),in:.rect(cornerRadius:11))
        }.buttonStyle(.plain).onHover {hover=$0}.help(line)
    }
}

private struct Candidate:View {
    let song:Song
    let choose:()->Void
    var body:some View {
        HStack(spacing:12) {
            AsyncImage(url:URL(string:"https://i.ytimg.com/vi/"+song.id+"/mqdefault.jpg")) { image in
                image.resizable().scaledToFill()
            } placeholder:{Image(systemName:"music.note").foregroundStyle(.secondary)}
            .frame(width:100,height:56).background(.black.opacity(0.3)).clipShape(.rect(cornerRadius:9))
            VStack(alignment:.leading,spacing:4) {
                Text(song.title).fontWeight(.medium).lineLimit(2).help(song.title)
                Text(song.channel).foregroundStyle(.secondary).font(.caption).lineLimit(1)
            }
            Spacer()
            Link(destination:URL(string:youtube+song.id)!) {Label("试听",systemImage:"arrow.up.right")}
                .foregroundStyle(.secondary).help("在 YouTube 试听")
            Button("下载",action:choose).buttonStyle(.glass)
        }.padding(9).background(tile,in:.rect(cornerRadius:14))
    }
}

private struct DownloadResult:View {
    let entry:Entry
    var body:some View {
        HStack(spacing:12) {
            Image(systemName:entry.failed ? "exclamationmark.circle":"checkmark.circle")
                .foregroundStyle(entry.failed ? Color.orange:Color.mint)
            Text(entry.text).textSelection(.enabled).lineLimit(entry.failed ? nil:2).truncationMode(.middle)
            Spacer()
            if let url=entry.file {
                Button {NSWorkspace.shared.activateFileViewerSelecting([url])} label:{Image(systemName:"folder")}
                    .buttonStyle(.glass).help("在访达中显示")
            }
        }.padding(12).background(tile,in:.rect(cornerRadius:12))
    }
}

private struct ToolSettings:View {
    @ObservedObject var lib:Downloader
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("模型与工具").font(.headline)
                Spacer()
                Button("重新检测"){lib.refresh()}.disabled(lib.working)
            }
            ForEach(["codex","claude","gemini","yt-dlp","ffmpeg","ffprobe"],id:\.self) {tool in
                HStack {
                    Image(systemName:lib.tools.find(tool) == nil ? "minus.circle":"checkmark.circle.fill")
                        .foregroundStyle(lib.tools.find(tool) == nil ? Color.secondary:.mint)
                    Text(labels[tool] ?? tool).frame(width:90,alignment:.leading)
                    Text(lib.tools.find(tool) ?? "未检测到").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Divider()
            HStack {
                Button("测试 "+(labels[lib.backend] ?? "后端")) {lib.test()}.disabled(lib.working || lib.backend.isEmpty)
                Text(lib.check).font(.callout)
            }
        }.padding(20).frame(width:440).buttonStyle(.glass)
    }
}
