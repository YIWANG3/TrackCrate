import SwiftUI
import AppKit
import Vision
import UniformTypeIdentifiers

/// 更多条件: how to look for a song, below the panel's input.
struct OptionsView: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var library: TrackCollection

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if lib.canChooseAgent {
                row("找法") {
                    Chip("直接搜索", selected: !lib.asksAgent) { lib.options.agent = false }
                    Chip("请 \(lib.agentName) 找", selected: lib.asksAgent) { lib.options.agent = true }
                        .disabled(lib.backend.isEmpty)
                    hint(!lib.asksAgent ? "用输入的文字直接搜" : lib.manualAgent ? "复制提问，粘贴 Agent 的回复" : "按描述列出歌曲，发送前会问你")
                }
            }
            if lib.choosesSites {
                row("来源") {
                    ForEach(Site.allCases, id: \.self) { site in
                        let reachable = site.isOpen || lib.canSearchWeb
                        Chip(site.name, dot: site.color, selected: reachable && lib.options.sites.contains(site)) { lib.toggle(site) }
                            .disabled(!reachable)
                            .help(site.isOpen ? "直接搜索" : reachable ? "\(site.name)不让外人搜，由 \(lib.agentName) 上网找。只在搜一首歌时用。" : "请选择支持网页搜索的 Agent")
                    }
                    hint(lib.hasNoSite ? "请先勾上一个来源" : !lib.canSearchWeb ? "抖音和 TikTok 需要支持网页搜索的 Agent" : "抖音、TikTok 由 \(lib.agentName) 上网找")
                }
            }
            row("版本") {
                ForEach(SearchOptions.Version.allCases, id: \.self) { version in
                    Chip(version.rawValue, selected: lib.options.version == version) { lib.options.version = version }
                }
                Rectangle().fill(Color.ink.opacity(0.14)).frame(width: 1, height: 14).padding(.horizontal, 4)
                Chip("10 分钟内", selected: lib.options.short) { lib.options.short.toggle() }
                    .help("不要合集、串烧和循环播放的长视频")
            }
            row("像这首") {
                ForEach(lib.options.references, id: \.self) { song in
                    Button { lib.options.references.removeAll { $0 == song } } label: {
                        HStack(spacing: 5) {
                            Text(lib.options.references.count == 1 ? song.display : song.title).lineLimit(1)
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                    }
                    .buttonStyle(ChipStyle(selected: true))
                    .help(song.display)
                    .accessibilityLabel("移除参考曲 " + song.display)
                }
                if lib.options.references.count < 3 { references }
                if lib.options.references.isEmpty { hint("请 \(lib.agentName) 推荐类似的歌") }
            }
            if lib.hasVideo {
                row("时间点") {
                    PromptField(prompt: "03:42", text: $lib.options.position)
                        .monospacedDigit().panelField().frame(width: 84)
                        .accessibilityLabel("视频里听到这首歌的时间点")
                    hint("只找视频里这一刻的歌")
                }
            }
            row("线索") {
                PromptField(prompt: "画面文字、评论或歌单，不知道歌名时用", text: $lib.options.evidence, axis: .vertical)
                    .lineLimit(1...4)
                    .accessibilityLabel("线索")
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(Color.ink.opacity(0.05), in: .rect(cornerRadius: 10))
                if lib.reading { ProgressView().controlSize(.small).frame(width: 28) }
                else { GhostIconButton(symbol: "text.viewfinder", help: "从截图识别文字", size: 14, action: readImage) }
            }
            if !lib.clueProblem.isEmpty { Text(lib.clueProblem).foregroundStyle(.warning).padding(.leading, 56) }
        }
        .font(.system(size: 12))
        .disabled(lib.working)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary).frame(width: 50, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(.inkMuted).lineLimit(1).padding(.leading, 4)
    }

    private var references: some View {
        let songs = library.items.compactMap(SavedReference.init).filter { !lib.options.references.contains($0) }
        return Menu {
            ForEach(Array(songs.prefix(30).enumerated()), id: \.offset) { _, song in
                Button(song.display) { lib.options.references.append(song) }
            }
        } label: { Text(lib.options.references.isEmpty ? "从曲库选…" : "再加一首…") }
            .menuStyle(.button)
            .buttonStyle(ChipStyle(selected: false))
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(songs.isEmpty)
    }

    private func readImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "识别文字"
        guard inFront(panel.runModal) == .OK, let url = panel.url else { return }
        lib.readClues {
            try await Task.detached {
                let request = VNRecognizeTextRequest()
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                request.recognitionLevel = .accurate
                try VNImageRequestHandler(url: url).perform([request])
                return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }.value
        }
    }
}

struct ChipStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: selected ? .medium : .regular))
            .foregroundStyle(selected ? .primary : .secondary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Color.ink.opacity(selected ? 0.18 : 0.05), in: .capsule)
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .pointerStyle(.link)
    }
}

private struct Chip: View {
    let title: String
    let dot: Color?
    let selected: Bool
    let action: () -> Void

    init(_ title: String, dot: Color? = nil, selected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.dot = dot
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot.opacity(selected ? 1 : 0.4)).frame(width: 6, height: 6) }
                Text(title)
            }
        }
            .buttonStyle(ChipStyle(selected: selected))
            .fixedSize()
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
