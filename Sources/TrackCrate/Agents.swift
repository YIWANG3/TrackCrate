import Foundation

/// Discovery never launches a process. Only entries with a reviewed login policy
/// may run, and only after the user selects one. Other clients use copy & paste.
struct AgentClient: Identifiable {
    let id: String
    let name: String
    let commands: [String]
    let apps: [String]
    var subscription: Subscription? { Subscription(rawValue: id) }

    private init(_ id: String, _ name: String, aliases: [String] = [], apps: [String] = []) {
        self.id = id
        self.name = name
        commands = [id] + aliases
        self.apps = apps
    }

    static let catalog: [Self] = [
        .init("codex", "Codex", apps: ["Codex", "ChatGPT"]),
        .init("claude", "Claude Code", apps: ["Claude"]),
        .init("dsh", "DeepSeek Harness", apps: ["DeepSeek Harness"]),
        .init("opencode", "OpenCode", aliases: ["opencode2"], apps: ["OpenCode"]),
        .init("agy", "Antigravity", apps: ["Antigravity", "Antigravity IDE"]),
        .init("copilot", "GitHub Copilot", apps: ["GitHub Copilot"]),
        .init("grok", "Grok Build", apps: ["Grok Build"]),
        .init("grokbot", "Grok Bot", apps: ["Grok Bot", "GrokBot"]),
        .init("codebuddy", "CodeBuddy Code", aliases: ["cbc"], apps: ["CodeBuddy", "CodeBuddy CN"]),
        .init("workbuddy", "WorkBuddy", apps: ["WorkBuddy"]),
        .init("dsh-tui", "DSH TUI", aliases: ["dst"]),
        .init("gemini", "Gemini CLI"),
        .init("kiro-cli", "Kiro", apps: ["Kiro"]),
        .init("cursor-agent", "Cursor", apps: ["Cursor"]),
        .init("kimi", "Kimi Code", aliases: ["kimi-code"], apps: ["Kimi Code"]),
        .init("qwen", "Qwen Code"),
        .init("traecli", "TRAE", apps: ["Trae", "Trae CN"]),
        .init("qodercli", "Qoder", aliases: ["qoder", "qoderclicn", "qodercn"], apps: ["Qoder"]),
        .init("amp", "Amp", apps: ["Amp"]),
        .init("vibe", "Mistral Vibe", aliases: ["mistral-vibe"]),
        .init("droid", "Factory Droid", apps: ["Factory"]),
        .init("goose", "Goose", apps: ["Goose"]),
        .init("cline", "Cline", apps: ["Cline"]),
        .init("pi", "Pi"),
        .init("aider", "Aider"),
        .init("kilo", "Kilo Code"),
        .init("crush", "Crush"),
        .init("auggie", "Augment"),
        .init("junie", "Junie"),
        .init("openhands", "OpenHands"),
        .init("openclaw", "OpenClaw", apps: ["OpenClaw"]),
        .init("hermes", "Hermes Agent"),
        .init("devin", "Devin"),
        .init("mcode", "MiniMax Code"),
        .init("mimo", "MiMo Code"),
        .init("zcode", "ZCode", apps: ["ZCode"]),
        .init("codebuff", "Codebuff"),
        .init("jcode", "Jcode"),
        .init("windsurf", "Windsurf", apps: ["Windsurf"])
    ]

    static func named(_ id: String) -> Self? { catalog.first { $0.id == id } }
    static let manual = "manual"
    static func isManual(_ id: String) -> Bool { id == manual || id.hasPrefix(manual + "/") }
    static func title(_ id: String) -> String {
        if id == manual { return L("手动交接") }
        if isManual(id) {
            return (named(String(id.dropFirst(manual.count + 1)))?.name ?? "Agent") + L("（手动）")
        }
        return named(id)?.name ?? "Agent"
    }
}

struct AgentInstallation: Identifiable {
    let client: AgentClient
    let location: String
    let executable: Bool
    let brokenLink: Bool
    var id: String { client.id }
    var automatic: Bool { executable && client.subscription != nil }
    var detail: String {
        if brokenLink { return L("命令链接失效 · 手动交接") }
        if !executable { return L("仅检测到应用 · 手动交接") }
        guard let policy = client.subscription else { return L("无法核实订阅通道 · 手动交接") }
        return policy.supportsWeb ? L("文字、图片与网页搜索") : policy == .agy ? L("文字与图片") : L("文字")
    }
}

extension Tools {
    func executable(for client: AgentClient) -> String? {
        client.commands.lazy.compactMap { find($0) }.first
    }

    func detectAgents(appFolders: [String] = ["/Applications", home.path + "/Applications"]) -> [AgentInstallation] {
        AgentClient.catalog.compactMap { client in
            if let path = executable(for: client) {
                return AgentInstallation(client: client, location: path, executable: true, brokenLink: false)
            }
            for command in client.commands {
                for dir in dirs {
                    let path = dir + "/" + command
                    if !fm.fileExists(atPath: path), (try? fm.destinationOfSymbolicLink(atPath: path)) != nil {
                        return AgentInstallation(client: client, location: path, executable: false, brokenLink: true)
                    }
                }
            }
            for app in client.apps {
                for folder in appFolders {
                    let path = folder + "/" + app + ".app"
                    if fm.fileExists(atPath: path + "/Contents/Info.plist") {
                        return AgentInstallation(client: client, location: path, executable: false, brokenLink: false)
                    }
                }
            }
            return nil
        }
    }
}
