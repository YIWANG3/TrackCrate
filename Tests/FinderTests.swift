import Foundation

@main
struct FinderTests {
    static func refuses(_ block: () throws -> Void) {
        do { try block(); preconditionFailure("Expected a blocked operation") } catch {}
    }

    static func main() throws {
        if CommandLine.arguments.dropFirst().first == "--agent-fixture" { try agentFixture(); return }
        try checkDiscovery()
        try checkAgents()
        let codex = Subscription.codex, claude = Subscription.claude
        let status = try codex.verify("Logged in using ChatGPT\n")
        precondition(status == "ChatGPT 登录")
        let valid = #"{"loggedIn":true, "authMethod":"claude.ai", "apiProvider":"firstParty", "subscriptionType":"max"}"#
        let name = try claude.verify(valid)
        precondition(name == "Claude Max")
        for bad in ["", "Logged in using an API key", "ChatGPT", "Logged in using ChatGPT\nkey also provided"] {
            refuses { _ = try codex.verify(bad) }
        }
        for bad in ["{}", valid.replacingOccurrences(of: "true", with: "false"),
                    valid.replacingOccurrences(of: "claude.ai", with: "apiKey"),
                    valid.replacingOccurrences(of: "firstParty", with: "bedrock"),
                    valid.replacingOccurrences(of: "max", with: "other"),
                    String(valid.dropLast()) + #","apiKeySource":"apiKeyHelper"}"#] {
            refuses { _ = try claude.verify(bad) }
        }
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CONFIG_DIR"] {
            refuses { _ = try claude.environment([key:"fake"], path: "/bin") }
        }
        for key in ["OPENAI_API_KEY", "OPENAI_BASE_URL", "CODEX_API_KEY", "CODEX_HOME"] {
            refuses { _ = try codex.environment([key:"fake"], path: "/bin") }
        }
        let env = try codex.environment(["HOME":"/tmp", "EXAMPLE_SECRET":"sensitive", "ANTHROPIC_API_KEY":"unused"], path: "/bin")
        precondition(env["HOME"] == "/tmp" && env["EXAMPLE_SECRET"] == nil && env["ANTHROPIC_API_KEY"] == nil)
        precondition(codex.requestArguments().contains("forced_login_method=\"chatgpt\"") && !claude.requestArguments().contains("--bare"))
        let file = URL(fileURLWithPath: "/tmp/picture.jpg"), dots = Data([1, 2, 3])
        precondition(codex.requestArguments(picture: file).starts(with: ["exec", "--image", file.path, "--ignore-user-config"]) && codex.requestArguments(picture: file).last == "-")
        precondition(codex.requestArguments()[1] == "--ignore-user-config" && !claude.requestArguments().contains("stream-json"))
        let looking = claude.requestArguments(picture: file)
        precondition(looking.contains("--input-format") && looking.contains("--verbose") && looking[looking.firstIndex(of: "--tools")! + 1].isEmpty && !looking.contains(file.path))
        let line = try claude.requestInput("find\nit", picture: dots), plain = try (claude.requestInput("find", picture: nil), codex.requestInput("find", picture: dots))
        let message = (try JSONSerialization.jsonObject(with: Data(line.utf8)) as! Object)["message"] as! Object, content = message["content"] as! [Object]
        precondition(plain == ("find", "find") && line.split(separator: "\n").count == 1 && line.hasSuffix("\n"))
        precondition((content[0]["source"] as? Object)?["data"] as? String == "AQID" && content[1]["text"] as? String == "find\nit")
        let answered = try claude.reply(in: #"{"type":"system"}"# + "\n" + #"{"type":"result","is_error":false,"result":"{\"songs\":[]}"}"# + "\n", picture: true)
        let untouched = try claude.reply(in: "{}", picture: false)
        precondition(answered == #"{"songs":[]}"# && untouched == "{}")
        for bad in ["", #"{"type":"system"}"#, #"{"type":"result","is_error":true,"result":"usage limit reached"}"#] {
            refuses { _ = try claude.reply(in: bad, picture: true) }
        }
        // Claude Code reads such a message only from a pipe.
        let shell = Engine(tools: Tools(), backend: "", root: URL(fileURLWithPath: NSTemporaryDirectory()), report: { _ in }), long = String(repeating: "x", count: 900_000)
        let count = try shell.run("sh", ["-c", "[ -p /dev/stdin ] && wc -c"], input: long, piped: true, timeout: 10, executable: "/bin/sh")
        let early = try shell.run("sh", ["-c", "echo done"], input: long, piped: true, timeout: 10, executable: "/bin/sh")
        precondition(count.trimmingCharacters(in: .whitespacesAndNewlines) == "900000" && early == "done\n")
        precondition(Subscription.requestError("quota exceeded").message.contains("额度"))
        // The app's own reasons are recognized in both languages of the interface.
        for (reason, message) in [("已取消", "已取消"), ("Cancelled", "已取消"), ("codex 超时，请检查登录和网络连接", "超时"), ("codex timed out. Check your sign-in and connection.", "超时")] {
            precondition(Subscription.requestError(reason).message.contains(message), reason)
        }
        print("PASS: only positive subscription status accepted, alternate billing blocked, no credentials forwarded")

        let video = "https://www.bilibili.com/video/BV12g4y137UA/?p=2&t=222"
        var input = SongClues(video)
        input.evidence = "00:00 Intro\n03：18 Meadow\n04:06 Night\n01:00:00 Finale"
        let cases: [(String, String?)] = [("00:00","Intro"), ("00:01","Intro"), ("03:00","Intro"), ("03:17","Intro"),
            ("03:18","Meadow"), ("03:19","Meadow"), ("03：42","Meadow"), ("04:05","Meadow"),
            ("04:06","Night"), ("04:07","Night"), ("05:00","Night"), ("12:01","Night"), ("59:59","Night"),
            ("00:59:59","Night"), ("60:00","Finale"), ("01:00:00","Finale"), ("01:00:01","Finale"),
            ("01:33:45","Finale"), ("03:45:59","Finale"), ("120:00","Finale")]
        for (time, expected) in cases {
            input.position = time
            precondition(input.activeCue.map { Bili.query($0.caption) } == expected, time)
        }
        input.position = "03:42"
        precondition(input.origin?.destination?.absoluteString == video)
        precondition(!input.matchedExcerpt.contains("Finale"))
        var outOfBounds = input
        outOfBounds.evidence = "04:06 Night"
        precondition(outOfBounds.activeCue == nil)
        outOfBounds.position = "01:99"
        precondition(outOfBounds.problem != nil)
        print("PASS: 20 timeline cases, traditional/full-width punctuation, multi-part source and adjacent evidence")
    }
}
