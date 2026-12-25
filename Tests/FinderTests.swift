import Foundation

@main
struct FinderTests {
    static func refuses(_ block: () throws -> Void) {
        do { try block(); preconditionFailure("Expected a blocked operation") } catch {}
    }

    @MainActor static func settle(_ session: FinderSession) async throws {
        for _ in 0..<250 {
            if !session.busy { return }
            try await Task.sleep(for: .milliseconds(8))
        }
        preconditionFailure("Session never completed")
    }

    @MainActor static func main() async throws {
        try await checkDiscovery()
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let library = TrackCollection(file: temp.appendingPathComponent("library.json"))
        let engine = Engine(tools: Tools(), backend: "codex", root: temp, report: { _ in })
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
        precondition(codex.requestArguments.contains("forced_login_method=\"chatgpt\"") && !claude.requestArguments.contains("--bare"))
        precondition(Subscription.requestError("quota exceeded").message.contains("额度"))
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
        precondition(outOfBounds.validation != nil)
        print("PASS: 20 timeline cases, traditional/full-width punctuation, multi-part source and adjacent evidence")

        let candidates = try MusicCatalog.decode(Data(#"""
        {"results":[
          {"trackId":1,"trackName":"Meadow","artistName":"Fiction","trackViewUrl":"https://music.apple.com/us/song/first/11","trackTimeMillis":200000},
          {"trackId":2,"trackName":"Meadow (Live)","artistName":"Fiction","trackViewUrl":"https://music.apple.com/us/song/second/22"}
        ]}
        """#.utf8))
        var requested: [String] = []
        var count = 0
        let session = FinderSession(lookup: { query in requested.append(query); return candidates }, ask: { client, prompt in
            count += 1
            precondition(client.backend == "codex" && prompt["videoPosition"] as? String == "03:42")
            precondition(!(String(describing: prompt).contains("bilibili.com")))
            if count == 1 { return ["next":"Meadow Live", "picks":[["id":"FAKE","reason":"https://invalid.example"]]] }
            return ["picks":[["id":"C2", "reason":"明确标有 Live"], ["id":"C1","reason":"其他版本"]]]
        })
        session.input = input
        session.collect(from: [])
        try await settle(session)
        precondition(requested == ["Meadow"] && count == 0 && session.options.count == 2)
        session.suppressed.insert("C1")
        session.analyze(with: engine)
        try await settle(session)
        precondition(count == 1 && session.decision.picks.isEmpty && !session.allowAnalysis)
        session.analyze(with: engine)
        precondition(count == 1)
        session.collect(from: [], extra: "Meadow Live")
        try await settle(session)
        precondition(requested == ["Meadow","Meadow Live"] && session.options.count == 2)
        session.analyze(with: engine)
        try await settle(session)
        precondition(count == 2 && session.decision.picks == ["C2"] && !session.allowAnalysis)
        try session.save(session.orderedOptions[0], to: library)
        precondition(library.items[0].recording == candidates[1].link && library.items[0].sources[0].destination?.absoluteString == video)
        session.collect(from: library.items)
        precondition(!session.busy && session.options.first?.local == true && requested.count == 2)
        session.prepare(video)
        session.collect(from: library.items)
        precondition(session.options.first?.track.id == library.items.first?.id && session.submitted && !session.allowAnalysis)
        session.prepare(video.replacingOccurrences(of: "222", with: "333"))
        session.collect(from: library.items)
        precondition(session.options.isEmpty && !session.busy && !session.allowAnalysis && requested.count == 2)
        var unresolved = Favorite.bookmark(session.input.origin!)
        unresolved.note = "保留原备注"
        try library.add([unresolved])
        session.input.keywords = "Meadow"
        session.collect(from: library.items)
        try await settle(session)
        let knownTrack = session.options.first { $0.track.recording == candidates[1].link }!
        precondition(knownTrack.local && session.canLink(knownTrack))
        precondition(!session.reviewable.contains(where: { $0.track.id == unresolved.id }))
        try session.save(knownTrack, to: library)
        precondition(library.items.count == 1 && library.items[0].sources.count == 2 && library.items[0].note == "保留原备注")
        print("PASS: URL-only recall skips catalog and model, linking a saved cue preserves notes and merges sources")
        var item = library.items[0]
        item.note = "航拍雪山 my secret"
        try library.edit(item)
        session.prepare("找上次拍雪山的曲子")
        session.input.intent = .memory
        session.collect(from: library.items)
        try await settle(session)
        precondition(session.options.first?.local == true && requested.count == 2)
        precondition(!String(describing: session.payload()).contains("my secret"))
        session.sendingNotes = true
        precondition(String(describing: session.payload()).contains("my secret"))
        session.prepare("")
        session.input.intent = .playlist
        session.input.evidence = "00:00 Alpha\n02:00 Beta\n04:00 Alpha"
        session.collect(from: [])
        try await settle(session)
        precondition(session.options.count == 4 && requested.suffix(2) == ["Alpha","Beta"])
        print("PASS: catalog-only search, manual follow-up, strict ID validation, two-round cap, memory privacy and playlist grouping")

        let slow = FinderSession(lookup: { _ in try? await Task.sleep(for: .milliseconds(80)); return candidates })
        slow.prepare("source")
        slow.collect(from: [])
        await Task.yield()
        slow.input.question = "changed"
        try await Task.sleep(for: .milliseconds(120))
        precondition(!slow.submitted && !slow.busy && slow.options.isEmpty)
        let denied = FinderSession(lookup: { _ in candidates }, ask: { _,_ in throw Subscription.requestError("quota") })
        denied.prepare("source")
        denied.collect(from: [])
        try await settle(denied)
        denied.analyze(with: engine)
        try await settle(denied)
        precondition(denied.notice.contains("额度") && denied.calls == 1 && denied.options.count == 2)
        try denied.save(denied.options[0], to: library)
        precondition(library.items.count == 2)
        print("PASS: stale responses ignored, quota failure keeps manual actions")

        for (folder, filename) in [("ok","missing.m4a"), ("bad","../unrelated.m4a")] {
            let dir = temp.appendingPathComponent(folder)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            let raw = try JSONSerialization.data(withJSONObject: ["title":"Example","audio":filename,"url":candidates[0].link!.absoluteString])
            try raw.write(to: dir.appendingPathComponent("track.json"))
        }
        let archive = try ArchiveIndex.scan(temp)
        precondition(archive.rows.count == 1 && archive.invalid == 1)
        try library.add(archive.rows)
        try library.add(archive.rows)
        precondition(library.items.count == 2 && library.items.first(where: { $0.recording == candidates[0].link })?.files?.count == 1)
        print("PASS: opt-in archive merge, missing file reference, no paths outside the selected archive")
    }
}
