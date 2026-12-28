import SwiftUI
import AppKit

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "自动"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Black or white over the usual background, for -1 (light) to 1 (dark) in the settings.
/// The limits keep the text readable in both appearances.
struct Shade {
    let color: NSColor
    let opacity: Double

    init(depth: Double, dark: Bool) {
        color = depth > 0 ? .black : .white
        opacity = abs(depth) * (depth > 0 ? (dark ? 0.75 : 0.12) : (dark ? 0.18 : 0.8))
    }
}

/// The glass of a panel, as light or dark as the user set it.
private struct PanelGlass: ViewModifier {
    let depth: Double
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let shade = Shade(depth: depth, dark: scheme == .dark)
        content
            .background(Color(nsColor: shade.color).opacity(shade.opacity), in: shape)
            .glassEffect(.regular, in: shape)
    }
}

extension View {
    func panelGlass(depth: Double) -> some View { modifier(PanelGlass(depth: depth)) }
}

enum WindowMode: String, CaseIterable, Identifiable {
    case floating
    case notch

    var id: String { rawValue }

    var label: String {
        switch self {
        case .floating: return "页面悬浮"
        case .notch: return "刘海吸顶"
        }
    }

    var subtitle: String {
        switch self {
        case .floating: return "置顶悬浮，自由拖动"
        case .notch: return "贴合刘海，悬停弹出"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var windowMode: WindowMode {
        didSet { defaults.set(windowMode.rawValue, forKey: "windowMode") }
    }
    @Published var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: "appearance") }
    }
    /// From -1, lighter than usual, to 1, darker.
    @Published var depth: Double {
        didSet { defaults.set(depth, forKey: "depth") }
    }
    @Published var autoClearInput: Bool {
        didSet { defaults.set(autoClearInput, forKey: "autoClearInput") }
    }
    @Published var maxBatchSize: Int {
        didSet { defaults.set(maxBatchSize, forKey: "maxBatchSize") }
    }
    @Published var cliTimeout: Double {
        didSet { defaults.set(cliTimeout, forKey: "cliTimeout") }
    }
    /// Ask before the agent looks for a song on the web.
    @Published var asksBeforeWeb: Bool {
        didSet { defaults.set(asksBeforeWeb, forKey: "asksBeforeWeb") }
    }
    @Published var ocrInterval: Int {
        didSet { defaults.set(ocrInterval, forKey: "ocrInterval") }
    }
    @Published var ocrMaxMinutes: Int {
        didSet { defaults.set(ocrMaxMinutes, forKey: "ocrMaxMinutes") }
    }
    @Published var ocrRegion: OCRRegion {
        didSet { defaults.set(ocrRegion.rawValue, forKey: "ocrRegion") }
    }

    init() {
        self.windowMode = WindowMode(rawValue: defaults.string(forKey: "windowMode") ?? "") ?? .floating
        self.appearance = AppAppearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        self.depth = min(1, max(-1, defaults.double(forKey: "depth")))
        self.autoClearInput = defaults.object(forKey: "autoClearInput") as? Bool ?? true
        let savedBatch = defaults.integer(forKey: "maxBatchSize")
        self.maxBatchSize = savedBatch > 0 ? savedBatch : 30
        let savedTimeout = defaults.double(forKey: "cliTimeout")
        self.cliTimeout = savedTimeout > 0 ? savedTimeout : 150
        self.asksBeforeWeb = defaults.object(forKey: "asksBeforeWeb") as? Bool ?? true
        let savedInterval = defaults.integer(forKey: "ocrInterval")
        self.ocrInterval = savedInterval > 0 ? savedInterval : 6
        let savedMinutes = defaults.integer(forKey: "ocrMaxMinutes")
        self.ocrMaxMinutes = savedMinutes > 0 ? savedMinutes : 60
        self.ocrRegion = OCRRegion(rawValue: defaults.string(forKey: "ocrRegion") ?? "") ?? .bottom
    }

    var engineConfig: EngineConfig {
        EngineConfig(
            cliTimeout: cliTimeout,
            ocrInterval: ocrInterval,
            ocrMaxMinutes: ocrMaxMinutes,
            ocrRegion: ocrRegion
        )
    }
}

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case ai
    case mcp
    case download

    var id: String { rawValue }

    var label: String {
        switch self {
        case .general: return "通用"
        case .ai: return "AI 与工具"
        case .mcp: return "MCP"
        case .download: return "下载与识别"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .ai: return "cpu.fill"
        case .mcp: return "cable.connector"
        case .download: return "waveform"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var library: TrackCollection
    @ObservedObject var settings: AppSettings
    let onClose: () -> Void
    @State private var tab: SettingsTab = .general
    @Namespace private var tabNamespace
    @Namespace private var appearanceNamespace

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    switch tab {
                    case .general: generalTab
                    case .ai: aiTab
                    case .mcp: MCPSettings(lib: lib, service: lib.mcp)
                    case .download: downloadTab
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 22)
            }
            .id(tab)
        }
        .frame(minWidth: 500, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .panelGlass(depth: settings.depth)
    }

    private var header: some View {
        HStack {
            Color.clear.frame(width: 28, height: 28)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ForEach(SettingsTab.allCases) { item in
                    let active = tab == item
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) { tab = item }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                .frame(width: 14, height: 14)
                            Text(item.label)
                                .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                        .foregroundStyle(active ? .primary : .secondary)
                        .background {
                            if active {
                                Capsule()
                                    .fill(Color.primary.opacity(0.11))
                                    .matchedGeometryEffect(id: "settingsTab", in: tabNamespace)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
            }
            .padding(3)
            .background(Color.primary.opacity(0.05), in: .capsule)
            Spacer(minLength: 0)
            CloseButton(help: "关闭设置", action: onClose)
        }
        .padding(.horizontal, 20)
        .frame(height: 58)
        .background { WindowDragArea() }
    }

    // MARK: - General Tab

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionLabel("窗口形态")
            HStack(spacing: 10) {
                ForEach(WindowMode.allCases) { mode in
                    WindowModeCard(
                        mode: mode,
                        selected: settings.windowMode == mode
                    ) {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                            settings.windowMode = mode
                        }
                    }
                }
            }

            SettingsSectionLabel("偏好设置")
            SettingsCard {
                SettingRow(title: "「\(library.file.name)」的音乐文件夹", subtitle: library.folder.tildePath, monospacedSubtitle: true) {
                    HStack(spacing: 6) {
                        GhostButton("更改…") { CatalogPanels.chooseFolder(for: library) }.disabled(lib.working)
                        GhostIconButton(symbol: "folder.fill", help: "在访达中打开", size: 14) { lib.reveal() }
                    }
                }

                SettingsRowDivider()

                SettingRow(title: "外观模式", subtitle: "悬浮窗液态玻璃随主题适配") {
                    HStack(spacing: 2) {
                        ForEach(AppAppearance.allCases) { mode in
                            let selected = settings.appearance == mode
                            Button {
                                settings.appearance = mode
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: mode.symbol)
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(mode.label)
                                        .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                                }
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .contentShape(Rectangle())
                                .foregroundStyle(selected ? .primary : .secondary)
                                .background {
                                    if selected {
                                        Capsule()
                                            .fill(Color.primary.opacity(0.11))
                                            .matchedGeometryEffect(id: "appearanceTab", in: appearanceNamespace)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .pointerStyle(.link)
                        }
                    }
                    .padding(2)
                    .background(Color.primary.opacity(0.05), in: .capsule)
                    .animation(.easeOut(duration: 0.14), value: settings.appearance)
                }

                SettingsRowDivider()

                SettingRow(title: "界面深浅", subtitle: settings.windowMode == .notch ? "中间是默认，刘海浮窗保持黑色" : "底色的深浅，中间是默认") {
                    HStack(spacing: 8) {
                        Text("浅")
                        Slider(value: Binding(get: { settings.depth }, set: { settings.depth = abs($0) < 0.08 ? 0 : $0 }), in: -1...1)
                            .controlSize(.small)
                            .tint(trackAccent)
                            .frame(width: 150)
                            .accessibilityLabel("界面深浅")
                        Text("深")
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                }

                SettingsRowDivider()

                SettingRow(title: "单次批量上限", subtitle: "一次最多搜索和下载的歌曲数") {
                    Menu {
                        ForEach([10, 20, 30, 50, 100], id: \.self) { count in
                            Button("\(count) 首") { settings.maxBatchSize = count }
                        }
                    } label: {
                        Text("\(settings.maxBatchSize) 首")
                            .monospacedDigit()
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 6)
                            .frame(height: 26)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .pointerStyle(.link)
                }

                SettingsRowDivider()

                SettingRow(title: "完成后自动清空输入", subtitle: "没有剩下的歌要下载时清空输入框") {
                    Toggle("", isOn: $settings.autoClearInput)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(trackAccent)
                        .pointerStyle(.link)
                }
            }
        }
    }

    // MARK: - AI & Tools Tab

    private var aiTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionLabel("Agent 与登录")
            SettingsCard {
                SettingRow(title: "本机 Agent", subtitle: lib.manualAgent ? "自行复制和粘贴，不会自动发送" : "检查登录不会发送搜歌请求") {
                    HStack(spacing: 8) {
                        Menu {
                            AgentMenuItems(lib: lib)
                        } label: {
                            Text(lib.agentTitle)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 6)
                                .frame(height: 26)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .disabled(lib.testing || lib.working)

                        WhisperActionButton(
                            title: lib.check.isEmpty ? "检查登录" : lib.check,
                            enabled: !lib.testing && !lib.working && !lib.backend.isEmpty && !lib.manualAgent
                        ) {
                            lib.test()
                        }
                    }
                }

                SettingsRowDivider()

                SettingRow(title: "搜抖音和 TikTok 前先问我", subtitle: lib.canSearchWeb ? "只发送歌名，切换 Agent 后重新确认" : "当前未选择支持网页搜索的 Agent") {
                    Toggle("", isOn: $settings.asksBeforeWeb).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        .disabled(!lib.canSearchWeb)
                        .accessibilityLabel("搜抖音和 TikTok 前先问我")
                }

                SettingsRowDivider()

                SettingRow(title: "请求超时", subtitle: "单次 CLI 推理最长等待时间") {
                    Menu {
                        ForEach([60, 120, 150, 240, 300], id: \.self) { sec in
                            Button("\(sec) 秒") { settings.cliTimeout = Double(sec) }
                        }
                    } label: {
                        Text("\(Int(settings.cliTimeout)) 秒")
                            .monospacedDigit()
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 6)
                            .frame(height: 26)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .pointerStyle(.link)
                }
            }

            Text("自动调用前会检查账号通道，无法确认时停止，不切换到付费 API。超额计费由服务商管理。手动交接时请自行确认所选服务的计费方式。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !lib.check.isEmpty && !lib.checkError.isEmpty {
                Text(lib.checkError)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }

            HStack {
                SettingsSectionLabel("已检测到的 Agent · \(lib.agents.count)")
                Spacer()
                GhostButton("重新检测", symbol: "arrow.clockwise") {
                    lib.refresh()
                }
                .disabled(lib.testing || lib.working)
            }

            if lib.agents.isEmpty {
                Text("未检测到本机客户端，仍可直接搜索或手动交接。")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                SettingsCard {
                    ForEach(lib.agents) { agent in
                        if agent.id != lib.agents.first?.id { SettingsRowDivider() }
                        SettingRow(title: agent.client.name, subtitle: agent.location, monospacedSubtitle: true) {
                            Text(agent.automatic && (lib.backend != agent.id || lib.check.isEmpty)
                                 ? "待检查 · " + agent.detail : agent.detail)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(agent.automatic ? Color.primary : Color.secondary)
                                .fixedSize()
                        }
                        .help(agent.location)
                    }
                }
            }

            SettingsSectionLabel("本地依赖检测")
            SettingsCard {
                let allTools = ["yt-dlp", "bili", "ffmpeg", "ffprobe"]
                ForEach(Array(allTools.enumerated()), id: \.element) { idx, tool in
                    let path = lib.tools.find(tool)
                    HStack(spacing: 10) {
                        Circle()
                            .fill(path == nil ? Color.secondary.opacity(0.32) : Color.mint)
                            .frame(width: 7, height: 7)
                        Text(tool == "bili" ? "bili-cli" : tool)
                            .font(.system(size: 12.5, weight: .medium))
                            .frame(width: 90, alignment: .leading)
                        if tool == "bili" {
                            Button("复制安装命令") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("uv tool install --python 3.13 --with bilibili-api-python==17.1.4 --with aiohttp==3.14.3 'bilibili-cli @ https://github.com/jackwener/bilibili-cli/archive/0bb2470d44fb26b794d4e160411f36ea7c07d832.zip'", forType: .string)
                            }
                            .buttonStyle(.link)
                            .controlSize(.small)
                            .help("在终端中用 uv 安装或更新支持分段下载的 bilibili-cli")
                        }
                        Spacer()
                        Text(path ?? "未检测到")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(path == nil ? .tertiary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    if tool == "bili" && path == nil {
                        Text("B 站搜索和下载需要 bilibili-cli。复制命令到终端，用 uv 安装后点重新检测。")
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled).padding(.horizontal, 14).padding(.bottom, 9)
                    }
                    if idx < allTools.count - 1 {
                        SettingsRowDivider()
                    }
                }
            }
        }
    }

    // MARK: - Download & OCR Tab

    private var downloadTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionLabel("B 站画面 OCR 识曲")
            SettingsCard {
                SettingRow(title: "抽帧间隔", subtitle: "间隔越短越不易漏歌名卡片，耗时略增") {
                    Menu {
                        ForEach([3, 6, 10, 15], id: \.self) { sec in
                            Button("每 \(sec) 秒") { settings.ocrInterval = sec }
                        }
                    } label: {
                        Text("每 \(settings.ocrInterval) 秒")
                            .monospacedDigit()
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 6)
                            .frame(height: 26)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .pointerStyle(.link)
                }

                SettingsRowDivider()

                SettingRow(title: "识别最大时长", subtitle: "超长合集视频的抽帧截断上限") {
                    Menu {
                        ForEach([15, 30, 60, 120], id: \.self) { mins in
                            Button("\(mins) 分钟") { settings.ocrMaxMinutes = mins }
                        }
                    } label: {
                        Text("\(settings.ocrMaxMinutes) 分钟")
                            .monospacedDigit()
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 6)
                            .frame(height: 26)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .pointerStyle(.link)
                }

                SettingsRowDivider()

                SettingRow(title: "画面裁剪区域", subtitle: "歌名卡片出现在上方或全屏时可切换") {
                    Menu {
                        ForEach(OCRRegion.allCases) { region in
                            Button(region.label) { settings.ocrRegion = region }
                        }
                    } label: {
                        Text(settings.ocrRegion.label)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 6)
                            .frame(height: 26)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .pointerStyle(.link)
                }
            }
        }
    }
}

// MARK: - Settings Components

private struct SettingsSectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }
}

private struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 0.5)
        )
    }
}

private struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.065))
            .frame(height: 0.5)
            .padding(.leading, 14)
    }
}

private struct WindowModeCard: View {
    let mode: WindowMode
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                // Mini macOS desktop wireframe preview
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 54)
                    if mode == .floating {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(selected ? trackAccent.opacity(0.28) : Color.primary.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(selected ? trackAccent : Color.primary.opacity(0.2), lineWidth: 1)
                            )
                            .frame(width: 92, height: 26)
                            .padding(.top, 14)
                    } else {
                        NotchShape(topCornerRadius: 4, bottomCornerRadius: 7)
                            .fill(selected ? Color.black : Color.primary.opacity(0.32))
                            .overlay(
                                NotchShape(topCornerRadius: 4, bottomCornerRadius: 7)
                                    .stroke(selected ? trackAccent : Color.clear, lineWidth: 1)
                            )
                            .frame(width: 84, height: 22)
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mode.label)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(mode.subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? trackAccent : Color.secondary.opacity(0.35))
                }
            }
            .padding(12)
            .contentShape(Rectangle())
            .background(
                Color.primary.opacity(selected ? 0.08 : (hover ? 0.06 : 0.04)),
                in: .rect(cornerRadius: 14)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(selected ? trackAccent.opacity(0.75) : Color.primary.opacity(0.08), lineWidth: selected ? 1.2 : 0.5)
            )
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hover = $0 }
    }
}

private struct SettingRow<Control: View>: View {
    let title: String
    let subtitle: String
    var monospacedSubtitle: Bool = false
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(subtitle)
                    .font(monospacedSubtitle ? .system(size: 11.5, design: .monospaced) : .system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
/// The panel and settings expose the same choices. A failed automatic run never
/// turns into a manual request (or a request to a different provider).
struct AgentMenuItems: View {
    @ObservedObject var lib: Downloader

    private func choice(_ title: String, _ id: String) -> some View {
        Button { lib.backend = id } label: {
            if id == lib.backend { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }

    var body: some View {
        choice("不使用 Agent", "")
        let automatic = lib.agents.filter(\.automatic)
        if !automatic.isEmpty {
            Divider()
            ForEach(automatic) { agent in
                choice(agent.client.name + " · " + agent.detail, agent.id)
            }
        }
        Divider()
        Menu("手动交接") {
            ForEach(lib.agents) { agent in
                choice(agent.client.name, AgentClient.manual + "/" + agent.id)
            }
            choice("其他 Agent", AgentClient.manual)
        }
        Button("重新检测") { lib.refresh() }
    }
}
// MARK: - Local MCP clients

private struct MCPSettings: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var service: MCPService
    @State private var clients = [MCPClient]()
    @State private var busy = false
    @State private var message = ""
    @State private var failed = false

    private var detail: String {
        switch service.access {
        case .ask: "查歌和查看曲库无需确认。下载、取消任务或改动曲库时会在 Mac 上询问。"
        case .read: "客户端可以查歌、读曲目资料和歌单、看队列，不能下载或修改。"
        case .direct: "任何可在本机启动 TrackCrate 的程序都能下载、取消任务或修改曲库。删除曲目或整个歌单仍会询问。"
        }
    }

    private func refresh(_ client: MCPClient? = nil) {
        guard !busy else { return }
        busy = true
        failed = false
        message = ""
        let tools = Tools()
        Task {
            if let client {
                do {
                    try await Task.detached { try client.apply(install: !client.installed, tools: tools) }.value
                    if !client.installed { service.setEnabled(true) }
                    message = "\(client.name) " + (client.installed ? "已移除配置。" : "已写入配置。") + "请重新加载客户端的 MCP 服务或重启客户端。"
                } catch {
                    failed = true
                    message = (error as? Failure)?.message ?? "操作失败，请检查配置文件和读写权限。"
                }
            }
            clients = await Task.detached { MCPClient.discover(tools: tools) }.value
            busy = false
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        failed = false
        message = "已复制。手动配置后，请确认上方的本机服务已开启。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsSectionLabel("本机服务")
            SettingsCard {
                SettingRow(title: "启用 MCP Server", subtitle: "仅限本机 · 允许客户端按需启动 TrackCrate") {
                    Toggle("启用 MCP Server", isOn: Binding(get: { service.enabled }, set: { service.setEnabled($0) }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(trackAccent)
                        .disabled(busy)
                }
                SettingsRowDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Picker("访问权限", selection: $service.access) {
                        ForEach(MCPService.Access.allCases, id: \.self) { access in
                            Text(access.rawValue).tag(access)
                        }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
            }
            if !service.issue.isEmpty { Text(service.issue).font(.caption).foregroundStyle(.orange) }
            HStack {
                SettingsSectionLabel("本机客户端 · \(clients.count)")
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                GhostButton("重新检测", symbol: "arrow.clockwise") { refresh() }.disabled(busy)
            }
            if !message.isEmpty {
                Text(message).font(.caption).foregroundStyle(failed ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !busy && clients.isEmpty {
                Text("未检测到可配置的客户端，可以在下方复制本地命令。").font(.callout).foregroundStyle(.secondary)
            } else if !clients.isEmpty {
                SettingsCard {
                    ForEach(clients) { client in
                        if client.id != clients.first?.id { SettingsRowDivider() }
                        SettingRow(title: client.name, subtitle: client.problem ?? client.file.tildePath,
                                   monospacedSubtitle: client.problem == nil) {
                            if client.problem == nil {
                                if client.installed {
                                    Text("已配置").font(.caption).foregroundStyle(.secondary).fixedSize()
                                }
                                GhostButton(client.installed ? "移除" : service.enabled ? "一键配置" : "配置并开启") {
                                    refresh(client)
                                }.disabled(busy)
                            }
                        }
                        .help(client.problem ?? client.file.path)
                    }
                }
            }
            Text("仅修改所选客户端的用户配置。开启后，客户端可读取当前曲库资料和备注。关闭服务会阻止新请求，已入队的下载会继续。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsSectionLabel("其他本地客户端")
            SettingsCard {
                SettingRow(title: "标准输入输出（stdio）", subtitle: "将路径填入 command，参数为 --mcp") {
                    GhostButton("复制路径") { copy(MCPClient.executable) }
                    GhostButton("复制 JSON") {
                        if let config = try? MCPClient.snippet() { copy(config) }
                    }
                }
            }
        }
        .onAppear { refresh() }
    }
}
