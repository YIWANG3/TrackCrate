import SwiftUI
import AppKit
import Vision
import UniformTypeIdentifiers

/// 更多条件: how to look for a song, below the panel's input.
struct OptionsView: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var library: TrackCollection

    let expanded: Bool
    @State private var height: CGFloat = 0

    var body: some View {
        controls
            .padding(.horizontal, 22)
            .padding(.top, 4)
            .padding(.bottom, 12)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .modifier(PanelReveal(height: expanded ? height : 0))
            .opacity(expanded ? 1 : 0)
            .moves(with: expanded)
            .disabled(!expanded)
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            if lib.canChooseAgent {
                row(L("找法")) {
                    Chip(L("直接搜索"), selected: !lib.asksAgent) { lib.options.agent = false }
                    Chip(L("请 \(lib.agentName) 找"), selected: lib.asksAgent) { lib.options.agent = true }
                        .disabled(lib.backend.isEmpty)
                        .help(lib.manualAgent ? L("复制提问，粘贴 Agent 的回复") : L("按描述列出歌曲，使用订阅额度"))
                }
            }
            if lib.choosesSites {
                row(L("来源")) {
                    ForEach(Site.searched, id: \.self) { site in
                        let reachable = site.isOpen || lib.canSearchWeb
                        Chip(site.name, selected: reachable && lib.options.sites.contains(site)) { lib.toggle(site) }
                            .disabled(!reachable)
                            .help(site.isOpen ? L("直接搜索") : reachable ? L("单曲由 \(lib.agentName) 在网页搜索") : L("请选择支持网页搜索的 Agent"))
                    }
                    if lib.hasNoSite { hint(L("请选择来源")) }
                    else if !lib.canSearchWeb { hint(L("抖音需要支持网页搜索的 Agent")) }
                }
            }
            row(L("版本")) {
                ForEach(SearchOptions.Version.allCases, id: \.self) { version in
                    Chip(InterfaceLanguage.shared.text(version.rawValue), selected: lib.options.version == version) { lib.options.version = version }
                }
                Rectangle().fill(Color.ink.opacity(0.14)).frame(width: 1, height: 14).padding(.horizontal, 4)
                Chip(L("10 分钟内"), selected: lib.options.short) { lib.options.short.toggle() }
                    .help(L("不要合集、串烧和循环播放的长视频"))
            }
            row(L("参考")) {
                if lib.options.references.count < 3 { references }
                if lib.reading {
                    ProgressView().controlSize(.small).frame(width: 28)
                } else {
                    Button(action: readImage) {
                        Label { Text(lib.options.evidence.isEmpty ? L("识别图中文字") : L("更换图片")) } icon: { Glyph(.image, size: 16) }
                    }
                    .buttonStyle(ChipStyle(selected: false))
                    .help(L("只在本机读图里的文字。画面本身不参与找歌，也不会发送"))
                }
                if !lib.clueProblem.isEmpty {
                    Text(lib.clueProblem).foregroundStyle(.warning).lineLimit(1).help(lib.clueProblem)
                }
            }
            if !lib.options.references.isEmpty {
                row("") {
                    ForEach(lib.options.references, id: \.self) { song in
                        Button { lib.options.references.removeAll { $0 == song } } label: {
                            HStack(spacing: 5) {
                                Text(lib.options.references.count == 1 ? song.display : song.title).lineLimit(1)
                                Glyph(.remove, size: 13)
                            }
                        }
                        .buttonStyle(ChipStyle(selected: true))
                        .help(song.display)
                        .accessibilityLabel(L("移除参考曲 ") + song.display)
                    }
                }
            }
            if lib.hasVideo {
                row(L("时间点")) {
                    PromptField(prompt: "03:42", text: $lib.options.position)
                        .monospacedDigit().panelField().frame(width: 84)
                        .accessibilityLabel(L("视频里听到这首歌的时间点"))
                    hint(L("只找视频里这一刻的歌"))
                }
            }
        }
        .font(TrackFont.detail)
        .disabled(lib.working)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary).lineLimit(1).frame(width: 50, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func hint(_ text: String) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(text).font(TrackFont.detail).foregroundStyle(.inkMuted).fixedSize().padding(.leading, 4)
            Glyph(.info).foregroundStyle(.secondary).help(text).accessibilityLabel(text)
        }
    }

    private var references: some View {
        let songs = library.items.lazy.compactMap(SavedReference.init).filter { !lib.options.references.contains($0) }.prefix(30)
        return Menu {
            ForEach(Array(songs.enumerated()), id: \.offset) { _, song in
                Button(song.display) { lib.options.references.append(song) }
            }
        } label: { Text(lib.options.references.isEmpty ? L("相似歌曲…") : L("再加一首…")) }
            .menuStyle(.button)
            .buttonStyle(ChipStyle(selected: false))
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(songs.isEmpty)
            .help(L("从曲库选择参考曲"))
    }

    private func readImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = L("添加图片")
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
    /// What the capsule has when it isn't selected.
    var fill = 0.0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TrackFont.detail)
            .foregroundStyle(selected ? .primary : .secondary)
            .padding(.horizontal, InterfaceLanguage.shared.english ? 7 : 9)
            .frame(height: 24)
            .background(Color.ink.opacity(selected ? 0.11 + fill : fill), in: .capsule)
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .moves(Motion.fade, with: selected)
            .moves(Motion.press, with: configuration.isPressed)
            .pointerStyle(.link)
    }
}

private struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    init(_ title: String, selected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(title, action: action)
            .buttonStyle(ChipStyle(selected: selected))
            .fixedSize()
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
