import SwiftUI
import AppKit

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return L("自动")
        case .light: return L("浅色")
        case .dark: return L("深色")
        }
    }

    var symbol: CrateIcon {
        switch self {
        case .system: return .automatic
        case .light: return .light
        case .dark: return .dark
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

enum WindowMode: String, CaseIterable, Identifiable {
    case floating
    case notch

    var id: String { rawValue }

    var label: String {
        switch self {
        case .floating: return L("页面悬浮")
        case .notch: return L("刘海吸顶")
        }
    }

    var subtitle: String {
        switch self {
        case .floating: return L("置顶悬浮，自由拖动")
        case .notch: return L("贴合刘海，悬停弹出")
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
        case .general: return L("通用")
        case .ai: return L("AI 与工具")
        case .mcp: return "MCP"
        case .download: return L("下载与识别")
        }
    }

    var symbol: CrateIcon {
        switch self {
        case .general: return .settings
        case .ai: return .processor
        case .mcp: return .connection
        case .download: return .waveform
        }
    }
}

struct SettingsView: View {
    @ObservedObject var lib: Downloader
    @ObservedObject var library: TrackCollection
    @ObservedObject var settings: AppSettings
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
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ForEach(SettingsTab.allCases) { item in
                    let active = tab == item
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) { tab = item }
                    } label: {
                        HStack(spacing: 6) {
                            Glyph(item.symbol, size: 17)
                                .foregroundStyle(active ? .primary : .secondary)
                                .frame(width: 14, height: 14)
                            Text(item.label)
                                .font(active ? TrackFont.emphasis : TrackFont.body)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                        .foregroundStyle(active ? .primary : .secondary)
                        .background {
                            if active {
                                Capsule()
                                    .fill(Color.ink.opacity(0.11))
                                    .matchedGeometryEffect(id: "settingsTab", in: tabNamespace)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
            }
            .padding(3)
            .background(Color.ink.opacity(0.05), in: .capsule)
            Spacer(minLength: 0)
        }
        .padding(.leading, 92).padding(.trailing, 16)
        .frame(height: 56)
        .background { WindowDragArea() }
    }

    // MARK: - General Tab

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionLabel(L("窗口形态"))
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

            BrowserSettings(service: lib.browser)

            SettingsSectionLabel(L("偏好设置"))
            SettingsCard {
                SettingRow(title: L("「\(library.file.name)」的音乐文件夹"), subtitle: library.folder.tildePath, monospacedSubtitle: true) {
                    HStack(spacing: 6) {
                        GhostButton(L("更改…")) { CatalogPanels.chooseFolder(for: library) }.disabled(lib.working)
                        GhostIconButton(symbol: .folder, help: L("在访达中打开"), size: 14) { lib.reveal() }
                    }
                }

                SettingsRowDivider()

                SettingRow(title: L("语言")) {
                    @Bindable var language = InterfaceLanguage.shared
                    Picker(L("语言"), selection: $language.choice) {
                        ForEach(AppLanguage.allCases, id: \.self) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                }

                SettingsRowDivider()

                SettingRow(title: L("外观")) {
                    HStack(spacing: 2) {
                        ForEach(AppAppearance.allCases) { mode in
                            let selected = settings.appearance == mode
                            Button {
                                settings.appearance = mode
                            } label: {
                                HStack(spacing: 4) {
                                    Glyph(mode.symbol, size: 14)
                                    Text(mode.label)
                                        .font(TrackFont.detail)
                                }
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .contentShape(Rectangle())
                                .foregroundStyle(selected ? .primary : .secondary)
                                .background {
                                    if selected {
                                        Capsule()
                                            .fill(Color.ink.opacity(0.11))
                                            .matchedGeometryEffect(id: "appearanceTab", in: appearanceNamespace)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .pointerStyle(.link)
                        }
                    }
                    .padding(2)
                    .background(Color.ink.opacity(0.05), in: .capsule)
                    .animation(.easeOut(duration: 0.14), value: settings.appearance)
                }

                SettingsRowDivider()

                SettingRow(title: L("界面深浅"), subtitle: settings.windowMode == .notch ? L("刘海浮窗保持黑色") : "") {
                    HStack(spacing: 8) {
                        Text(L("浅"))
                        Slider(value: Binding(get: { settings.depth }, set: { settings.depth = abs($0) < 0.08 ? 0 : $0 }), in: -1...1)
                            .controlSize(.small)
                            .tint(Color.inkSecondary)
                            .frame(width: 150)
                            .accessibilityLabel(L("界面深浅"))
                        Text(L("深"))
                    }
                    .font(TrackFont.detail)
                    .foregroundStyle(.secondary)
                }

                SettingsRowDivider()

                SettingRow(title: L("单次批量上限")) {
                    Menu {
                        ForEach([10, 20, 30, 50, 100], id: \.self) { count in
                            Button(L("\(count) 首")) { settings.maxBatchSize = count }
                        }
                    } label: {
                        Text(L("\(settings.maxBatchSize) 首"))
                            .monospacedDigit()
                            .font(TrackFont.emphasis)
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

                SettingRow(title: L("下载后清空输入")) {
                    Toggle(L("下载后清空输入"), isOn: $settings.autoClearInput)
                        .toggleStyle(GlassSwitch())
                }
            }
        }
    }

    // MARK: - AI & Tools Tab

    private var aiTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionLabel(L("Agent 与登录"))
            SettingsCard {
                SettingRow(title: L("本机 Agent"), subtitle: lib.manualAgent ? L("自行复制和粘贴，不会自动发送") : L("检查登录不会发送搜歌请求")) {
                    HStack(spacing: 8) {
                        Menu {
                            AgentMenuItems(lib: lib)
                        } label: {
                            Text(lib.agentTitle)
                                .font(TrackFont.emphasis)
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 6)
                                .frame(height: 26)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .disabled(lib.testing || lib.working)

                        Button(lib.check.isEmpty ? L("检查登录") : lib.check) { lib.test() }
                            .buttonStyle(PanelButtonStyle(prominent: true))
                            .disabled(lib.testing || lib.working || lib.backend.isEmpty || lib.manualAgent)
                    }
                }

                SettingsRowDivider()

                SettingRow(title: L("请求超时"), subtitle: L("单次 CLI 推理最长等待时间")) {
                    Menu {
                        ForEach([60, 120, 150, 240, 300], id: \.self) { sec in
                            Button(L("\(sec) 秒")) { settings.cliTimeout = Double(sec) }
                        }
                    } label: {
                        Text(L("\(Int(settings.cliTimeout)) 秒"))
                            .monospacedDigit()
                            .font(TrackFont.emphasis)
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

            VStack(alignment: .leading, spacing: 5) {
                if lib.canSearchWeb {
                    Text(L("勾选抖音或 TikTok 后，搜单曲会自动向 \(lib.agentName) 发送搜索词和所选站点，使用订阅额度。"))
                }
                Text(L("仅通过已登录的订阅调用，超额费用由服务商管理。"))
            }
            .font(TrackFont.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !lib.check.isEmpty && !lib.checkError.isEmpty {
                Text(lib.checkError)
                    .font(TrackFont.detail)
                    .foregroundStyle(.warning)
                    .textSelection(.enabled)
            }

            HStack {
                SettingsSectionLabel(L("已检测到的 Agent · \(lib.agents.count)"))
                Spacer()
                GhostButton(L("重新检测"), symbol: .refresh) {
                    lib.refresh()
                }
                .disabled(lib.testing || lib.working)
            }

            if lib.agents.isEmpty {
                Text(L("未检测到本机客户端，仍可直接搜索或手动交接。"))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                SettingsCard {
                    ForEach(lib.agents) { agent in
                        if agent.id != lib.agents.first?.id { SettingsRowDivider() }
                        SettingRow(title: agent.client.name, subtitle: agent.location, monospacedSubtitle: true) {
                            Text(agent.automatic && (lib.backend != agent.id || lib.check.isEmpty)
                                 ? L("待检查 · ") + agent.detail : agent.detail)
                                .font(TrackFont.detail)
                                .foregroundStyle(agent.automatic ? Color.ink : Color.inkSecondary)
                                .fixedSize()
                        }
                        .help(agent.location)
                    }
                }
            }

            SettingsSectionLabel(L("本地依赖检测"))
            SettingsCard {
                ForEach(["yt-dlp", "bili", "ffmpeg", "ffprobe"], id: \.self) { tool in
                    if tool != "yt-dlp" { SettingsRowDivider() }
                    DependencyRow(name: tool == "bili" ? "bili-cli" : tool, path: lib.tools.find(tool))
                }
            }
            if lib.tools.find("bili") == nil { InstallBiliHelp() }
        }
    }

    // MARK: - Download & OCR Tab

    private var downloadTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionLabel(L("B 站画面 OCR 识曲"))
            SettingsCard {
                SettingRow(title: L("抽帧间隔"), subtitle: L("间隔越短越不易漏歌名卡片，耗时略增")) {
                    Menu {
                        ForEach([3, 6, 10, 15], id: \.self) { sec in
                            Button(L("每 \(sec) 秒")) { settings.ocrInterval = sec }
                        }
                    } label: {
                        Text(L("每 \(settings.ocrInterval) 秒"))
                            .monospacedDigit()
                            .font(TrackFont.emphasis)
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

                SettingRow(title: L("识别最大时长"), subtitle: L("超长合集视频的抽帧截断上限")) {
                    Menu {
                        ForEach([15, 30, 60, 120], id: \.self) { mins in
                            Button(L("\(mins) 分钟")) { settings.ocrMaxMinutes = mins }
                        }
                    } label: {
                        Text(L("\(settings.ocrMaxMinutes) 分钟"))
                            .monospacedDigit()
                            .font(TrackFont.emphasis)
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

                SettingRow(title: L("画面裁剪区域"), subtitle: L("歌名卡片出现在上方或全屏时可切换")) {
                    Menu {
                        ForEach(OCRRegion.allCases) { region in
                            Button(region.label) { settings.ocrRegion = region }
                        }
                    } label: {
                        Text(settings.ocrRegion.label)
                            .font(TrackFont.emphasis)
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

private struct GlassSwitch: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            let on = configuration.isOn
            let tint = on ? Color.success : Color.ink
            Capsule()
                .fill(.linearGradient(
                    colors: [tint.opacity(on ? 0.48 : 0.06), tint.opacity(on ? 0.8 : 0.16)],
                    startPoint: .top, endPoint: .bottom
                ))
                .frame(width: 40, height: 23)
                .glassEffect(.regular.interactive(), in: .capsule)
                .overlay {
                    Capsule().strokeBorder(.linearGradient(
                        colors: [.white.opacity(0.95), .white.opacity(0.08), .white.opacity(0.5)],
                        startPoint: .top, endPoint: .bottom
                    ), lineWidth: 1)
                }
                .overlay {
                    Circle()
                        .fill(.linearGradient(
                            colors: [.white.opacity(0.94), .white.opacity(0.55)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        .frame(width: 19, height: 19)
                        .glassEffect(.regular, in: .circle)
                        .overlay { Circle().strokeBorder(.white.opacity(0.85), lineWidth: 0.9) }
                        .shadow(color: .black.opacity(0.24), radius: 2, y: 1)
                        .offset(x: on ? 8.5 : -8.5)
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: on)
                .frame(width: 44, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}

@MainActor enum DependencyClipboard {
    static let install = "uv tool install --python 3.13 --with bilibili-api-python==17.1.4 --with aiohttp==3.14.3 'bilibili-cli @ https://github.com/jackwener/bilibili-cli/archive/0bb2470d44fb26b794d4e160411f36ea7c07d832.zip'"
    static func copy(_ value: String, to board: NSPasteboard = .general) -> Bool {
        board.clearContents()
        return board.setString(value, forType: .string)
    }
}

private struct DependencyRow: View {
    let name: String
    let path: String?

    var body: some View {
        HStack(spacing: 9) {
            Circle().fill(path == nil ? Color.inkSecondary.opacity(0.4) : Color.success)
                .frame(width: 6, height: 6)
            Text(name).font(TrackFont.body).fixedSize()
            Spacer(minLength: 6)
            if let path {
                let bundled = URL(fileURLWithPath: path).deletingLastPathComponent().path == Tools.bundledBin?.path
                Text(bundled ? L("已内置") : path).font(TrackFont.detail.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(path)
                    .textSelection(.enabled)
                CopyAction(text: path, label: L("复制 \(name) 路径"), iconOnly: true)
            } else {
                Text(L("未检测到")).font(TrackFont.detail).foregroundStyle(.secondary)
                    .padding(.trailing, 37)
            }
        }
        .padding(.leading, 14).padding(.trailing, 9)
        .frame(height: 38)
    }
}

private struct InstallBiliHelp: View {
    var body: some View {
        HStack(spacing: 10) {
            Text(L("在终端安装 bili-cli 后，点「重新检测」。"))
                .font(TrackFont.detail).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            CopyAction(text: DependencyClipboard.install, label: L("复制安装命令"))
        }
        .padding(.horizontal, 4)
    }
}

private struct CopyAction: View {
    let text: String
    let label: String
    var iconOnly = false
    @State private var result: Bool?

    var body: some View {
        let title = result.map { $0 ? L("已复制") : L("复制失败") } ?? label
        let symbol: CrateIcon = result.map { $0 ? CrateIcon.check : .warning } ?? .copy
        Button { result = DependencyClipboard.copy(text) } label: {
            HStack(spacing: 5) {
                Glyph(symbol)
                if !iconOnly { Text(title) }
            }
            .font(TrackFont.detail)
            .foregroundStyle(iconOnly && result == nil ? .secondary : .primary)
            .frame(width: iconOnly ? 28 : (InterfaceLanguage.shared.english ? 164 : 108), height: 28)
            .background(Color.ink.opacity(iconOnly ? 0 : 0.065), in: .rect(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).pointerStyle(.link)
        .fixedSize().help(result == nil ? text : title)
        .accessibilityLabel(title)
        .task(id: result) {
            guard result != nil else { return }
            do { try await Task.sleep(for: .seconds(1.6)); result = nil } catch {}
        }
    }
}

private struct BrowserSettings: View {
    @ObservedObject var service: BrowserService

    private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([service.registration.folder])
    }

    var body: some View {
        SettingsSectionLabel(L("浏览器扩展"))
        SettingsCard {
            SettingRow(title: "Google Chrome", subtitle: L("点扩展图标，将当前视频的音轨存入曲库")) {
                Toggle(L("连接 Chrome 扩展"), isOn: Binding(get: { service.enabled }, set: { on in
                    service.setEnabled(on)
                    if on && service.enabled { reveal() }
                })).toggleStyle(GlassSwitch())
            }
            if service.enabled {
                SettingsRowDivider()
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 4) {
                        Text(L("在 Chrome 打开"))
                        Text("chrome://extensions").font(TrackFont.detail.monospaced()).textSelection(.enabled)
                        CopyAction(text: "chrome://extensions", label: L("复制地址"), iconOnly: true)
                        Spacer(minLength: 0)
                        GhostButton(L("显示扩展文件夹")) { reveal() }
                    }
                    Text(L("开启「开发者模式」，将访达中的 TrackCrate for Chrome 文件夹拖入扩展页。固定图标后，点击即可下载，也可按 ⌥⇧M。"))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(TrackFont.detail)
                .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 12)
            }
            if !service.issue.isEmpty {
                Text(service.issue).font(TrackFont.detail).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 12)
            }
        }
    }
}

private struct SettingsSectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(TrackFont.detail)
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
        .background(Color.ink.opacity(0.045), in: .rect(cornerRadius: 14))
    }
}

private struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.ink.opacity(0.065))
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
                        .fill(Color.ink.opacity(0.06))
                        .frame(height: 54)
                    if mode == .floating {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.ink.opacity(selected ? 0.3 : 0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(Color.ink.opacity(selected ? 0.8 : 0.2), lineWidth: 1)
                            )
                            .frame(width: 92, height: 26)
                            .padding(.top, 14)
                    } else {
                        NotchShape(topCornerRadius: 4, bottomCornerRadius: 7)
                            .fill(selected ? Color.black : Color.ink.opacity(0.32))
                            .overlay(
                                NotchShape(topCornerRadius: 4, bottomCornerRadius: 7)
                                    .stroke(Color.ink.opacity(selected ? 0.8 : 0), lineWidth: 1)
                            )
                            .frame(width: 84, height: 22)
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mode.label)
                            .font(TrackFont.emphasis)
                            .foregroundStyle(.primary)
                        Text(mode.subtitle)
                            .font(TrackFont.detail)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Glyph(selected ? .selected : .unselected, size: 18)
                        .foregroundStyle(selected ? Color.ink : Color.inkSecondary.opacity(0.35))
                }
            }
            .padding(12)
            .contentShape(Rectangle())
            .background(
                Color.ink.opacity(selected ? 0.08 : (hover ? 0.06 : 0.04)),
                in: .rect(cornerRadius: 14)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.ink.opacity(selected ? 0.45 : 0), lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hover = $0 }
    }
}

private struct SettingRow<Control: View>: View {
    let title: String
    var subtitle = ""
    var monospacedSubtitle: Bool = false
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(TrackFont.emphasis)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(monospacedSubtitle ? TrackFont.detail.monospaced() : TrackFont.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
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
            if id == lib.backend { Label { Text(title) } icon: { Glyph(.check) } }
            else { Text(title) }
        }
    }

    var body: some View {
        choice(L("不使用 Agent"), "")
        let automatic = lib.agents.filter(\.automatic)
        if !automatic.isEmpty {
            Divider()
            ForEach(automatic) { agent in
                choice(agent.client.name + " · " + agent.detail, agent.id)
            }
        }
        Divider()
        Menu(L("手动交接")) {
            ForEach(lib.agents) { agent in
                choice(agent.client.name, AgentClient.manual + "/" + agent.id)
            }
            choice(L("其他 Agent"), AgentClient.manual)
        }
        Button(L("重新检测")) { lib.refresh() }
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

    // Keep the persisted raw values stable across label changes.
    private var accessRows: [(access: MCPService.Access, title: String, detail: String)] {
        [
            (.read, L("只读"), L("查歌、查看曲库和队列")),
            (.ask, L("写入前询问"), L("下载、取消或修改前确认")),
            (.direct, L("直接写入"), L("仅删除歌曲或歌单时确认"))
        ]
    }

    private var accessPicker: some View {
        SettingsCard {
            ForEach(accessRows, id: \.access) { row in
                if row.access != .read { SettingsRowDivider() }
                Button { service.access = row.access } label: {
                    HStack(spacing: 12) {
                        Glyph(row.access == service.access ? .selected : .unselected, size: 18)
                            .foregroundStyle(row.access == service.access ? Color.ink : Color.inkMuted)
                            .frame(width: 16)
                            .accessibilityHidden(true)
                        Text(row.title).font(TrackFont.body)
                            .frame(width: 88, alignment: .leading)
                        Text(row.detail).font(TrackFont.detail).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .accessibilityAddTraits(row.access == service.access ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("访问权限"))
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
                    message = "\(client.name) " + (client.installed ? L("已移除") : L("已配置")) + L("，请重启客户端。")
                } catch {
                    failed = true
                    message = (error as? Failure)?.message ?? L("操作失败，请检查配置文件和读写权限。")
                }
            }
            clients = await Task.detached { MCPClient.discover(tools: tools) }.value
            busy = false
        }
    }

    private func copy(_ text: String) {
        failed = !DependencyClipboard.copy(text)
        message = failed ? L("复制失败") : L("已复制")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard {
                SettingRow(title: L("MCP 服务"), subtitle: L("开启后，本机客户端可读取曲库和备注")) {
                    Toggle(L("MCP 服务"), isOn: Binding(get: { service.enabled }, set: { service.setEnabled($0) }))
                        .toggleStyle(GlassSwitch())
                        .disabled(busy)
                }
            }
            SettingsSectionLabel(L("访问权限"))
            accessPicker
            if !service.issue.isEmpty { Text(service.issue).font(TrackFont.detail).foregroundStyle(.warning) }
            HStack {
                SettingsSectionLabel(L("本机客户端 · \(clients.count)"))
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                GhostButton(L("重新检测"), symbol: .refresh) { refresh() }.disabled(busy)
            }
            if !message.isEmpty {
                Text(message).font(TrackFont.detail).foregroundStyle(failed ? Color.warning : Color.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !busy && clients.isEmpty {
                Text(L("未检测到客户端")).font(TrackFont.detail).foregroundStyle(.secondary)
            } else if !clients.isEmpty {
                SettingsCard {
                    ForEach(clients) { client in
                        if client.id != clients.first?.id { SettingsRowDivider() }
                        SettingRow(title: client.name, subtitle: client.problem ?? client.file.tildePath,
                                   monospacedSubtitle: client.problem == nil) {
                            if client.problem == nil {
                                if client.installed {
                                    Text(L("已配置")).font(TrackFont.detail).foregroundStyle(.secondary).fixedSize()
                                }
                                GhostButton(client.installed ? L("移除") : service.enabled ? L("一键配置") : L("配置并开启")) {
                                    refresh(client)
                                }.disabled(busy)
                            }
                        }
                        .help(client.problem ?? client.file.path)
                    }
                }
            }
            SettingsSectionLabel(L("手动配置"))
            SettingsCard {
                SettingRow(title: "stdio", subtitle: L("启动参数 --mcp")) {
                    GhostButton(L("复制路径")) { copy(MCPClient.executable) }
                    GhostButton(L("复制 JSON")) {
                        if let config = try? MCPClient.snippet() { copy(config) }
                    }
                }
            }
        }
        .onAppear { refresh() }
    }
}
