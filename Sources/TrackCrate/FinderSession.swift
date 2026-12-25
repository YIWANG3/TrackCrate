import Foundation
import Combine

@MainActor
final class FinderSession: ObservableObject {
    typealias Read = (VideoSource) async throws -> VideoClues
    typealias Lookup = (String) async throws -> [CatalogTrack]
    typealias Ask = (Engine, Object) async throws -> Object

    @Published var input = SongClues() {
        didSet { if oldValue != input { reset() } }
    }
    @Published private(set) var options: [FindingOption] = []
    @Published private(set) var decision = FindingDecision()
    @Published private(set) var submitted = false
    @Published private(set) var progress = ""
    @Published private(set) var notice = ""
    @Published private(set) var calls = 0
    @Published private(set) var provider = ""
    @Published private(set) var followUp = ""
    @Published private(set) var matchingID: UUID?
    @Published private(set) var page = 0
    private static let pageSize = 8
    var pages: Int {
        input.intent == .playlist ? (input.batch.count + Self.pageSize - 1) / Self.pageSize : 1
    }
    @Published var showOtherTitles = false
    @Published var suppressed = Set<String>()
    @Published var sendingNotes = false
    @Published var bookmarkIDs: [String: UUID] = [:]
    private var work: Task<Void, Never>?
    private var cancellation: JobCancellation?
    private let read: Read
    private let lookup: Lookup
    private let ask: Ask
    private var generation = UUID()
    private var cache: [String: [CatalogTrack]] = [:]

    init(lookup: @escaping Lookup = MusicCatalog.search, read: @escaping Read = { try await $0.read() },
         ask: @escaping Ask = { engine, data in
        try await Task.detached { try engine.ask(FindingDecision.instruction, data) }.value
    }) {
        self.read = read
        self.lookup = lookup
        self.ask = ask
    }

    var busy: Bool { !progress.isEmpty }
    var otherCount: Int {
        guard options.contains(where: { !$0.local && !$0.fit.otherTitle }) else { return 0 }
        return options.filter { $0.fit.otherTitle && !decision.picks.contains($0.id) }.count
    }
    private var visible: [FindingOption] {
        if showOtherTitles || otherCount == 0 { return options }
        return options.filter { !$0.fit.otherTitle || decision.picks.contains($0.id) }
    }
    var candidates: [FindingOption] {
        visible.filter { !$0.fit.excluded && !$0.confirmed && (input.intent != .identify || !$0.local || $0.track.recording != nil) }
    }
    var reviewable: [FindingOption] {
        candidates.filter { !suppressed.contains($0.id) }
    }
    var allowAnalysis: Bool {
        guard submitted, !busy, calls < 2, !input.sourceOnly else { return false }
        if calls == 1 && followUp.isEmpty { return false }
        if input.intent == .playlist || input.intent == .memory { return !reviewable.isEmpty }
        return true
    }
    var orderedOptions: [FindingOption] {
        guard input.intent != .playlist else { return options }
        return decision.picks.compactMap { id in options.first { $0.id == id } }
            + visible.filter { !decision.picks.contains($0.id) }
    }

    func prepare(_ text: String, item: Favorite? = nil) {
        reset()
        input = SongClues(text, item: item)
        matchingID = item?.id
    }

    func cancel() {
        generation = UUID()
        cancellation?.cancel()
        work?.cancel()
        cancellation = nil
        work = nil
        progress = ""
    }

    func editClues() { reset() }

    private func reset() {
        cancel()
        notice = ""
        options = []
        decision = FindingDecision()
        calls = 0
        page = 0
        provider = ""
        submitted = false
        suppressed = []
        showOtherTitles = false
        bookmarkIDs = [:]
        sendingNotes = false
        followUp = ""
    }

    private func cached(_ term: String) async throws -> [CatalogTrack] {
        let key = term.lowercased()
        if let rows = cache[key] { return rows }
        let result = try await lookup(term)
        try Task.checkCancellation()
        if cache.count >= 64 { cache.removeAll() }
        cache[key] = result
        return result
    }

    func readVideo() {
        guard !busy, let source = input.videoSource else { return }
        reset()
        let token = generation
        progress = "读取视频公开文字…"
        work = Task { [weak self, read] in
            do {
                let result = try await read(source)
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.work = nil
                self.progress = ""
                self.input.video = result
            } catch {
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.work = nil
                self.progress = ""
                self.notice = "读取失败，\(error.localizedDescription) 仍可粘贴线索。"
            }
        }
    }

    func collect(from items: [Favorite], extra: String? = nil, page requestedPage: Int = 0) {
        guard !busy, requestedPage >= 0, requestedPage == 0 || requestedPage < pages else { return }
        if let extra {
            guard calls == 1, !extra.isEmpty, extra == decision.next, followUp.isEmpty, input.intent != .memory else { return }
            followUp = extra
        } else {
            reset()
            if let reason = input.validation { notice = reason; return }
            page = requestedPage
        }
        let snapshot = input
        let token = generation
        let playlist = snapshot.intent == .playlist
        let similar = snapshot.intent == .similar
        if extra == nil && !playlist && !similar {
            let local = snapshot.localMatches(in: items)
            let ranker = RecordingRanker(term: snapshot.term, request: snapshot.question)
            options = local.enumerated().map { i, item in
                let fit = snapshot.intent == .identify ? ranker.evaluate(item) : RecordingFit()
                return FindingOption(id: "L\(i+1)", track: item, local: true, fit: fit)
            }
            if let source = snapshot.origin, source.link != nil, snapshot.intent == .identify,
               snapshot.keywords.isEmpty, matchingID == nil, snapshot.video == nil, snapshot.timeWarning == nil,
               snapshot.question.isEmpty || snapshot.sourceOnly,
               let found = local.first(where: { $0.recording != nil && $0.includes(.bookmark(source)) }) {
                notice = "这个来源已关联「\(found.title)」，可直接查看或重新核对。"
                submitted = true
                return
            }
            if snapshot.sourceOnly {
                notice = local.isEmpty ? "这个时间点还没有记录。可以先存线索，或补充歌单、截图文字再查。" : "曲库里有这个来源。补充歌单或截图文字可以核对版本。"
                submitted = true
                return
            }
        }
        progress = "查找候选…"
        notice = ""
        let queries: [(String, Discovery?)]
        if playlist {
            queries = snapshot.batch.dropFirst(page * Self.pageSize).prefix(Self.pageSize).map { (Bili.query($0.caption), $0) }
        } else if extra == nil && !snapshot.seeds.isEmpty && snapshot.term.isEmpty {
            queries = snapshot.seeds.map { ($0.artist, nil) }
        } else {
            queries = [(extra ?? snapshot.term, nil)]
        }
        work = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generation == token {
                    self.progress = ""
                    self.work = nil
                    self.submitted = true
                }
            }
            var failures = 0
            var missing = 0
            var seenTitles = Set<String>()
            if similar {
                // Exclude known recordings and variants of the selected reference.
                for item in items where item.recording != nil {
                    seenTitles.insert(RecordingRanker.baseTitle(item.title))
                }
                for seed in snapshot.seeds { seenTitles.insert(RecordingRanker.baseTitle(seed.title)) }
                for option in self.options { seenTitles.insert(RecordingRanker.baseTitle(option.track.title)) }
            }
            for (index, query) in queries.enumerated() {
                let (raw, cue) = query
                if Task.isCancelled || self.generation != token { return }
                if snapshot.intent == .memory { break }
                if let cue {
                    self.progress = "核对歌单 \(index+1) / \(queries.count)"
                    if let known = items.first(where: { $0.recording != nil && $0.includes(.bookmark(cue)) }) {
                        self.options.append(FindingOption(id: "L\(index+1)", track: known, local: true, cue: cue, confirmed: true))
                        continue
                    }
                }
                let term = SongClues.sanitized(raw, limit: 140)
                guard !term.isEmpty else { continue }
                do {
                    let results = try await self.cached(term)
                    guard !Task.isCancelled && self.generation == token else { return }
                    if results.isEmpty { missing += 1 }
                    let isExact = playlist && snapshot.question.isEmpty && results.count == 1 &&
                        results[0].trackName.localizedCaseInsensitiveCompare(term) == .orderedSame
                    let ranker = RecordingRanker(term: term, request: snapshot.question)
                    let focus = snapshot.intent == .identify && extra == nil ? ranker.exactTitle(in: results) : nil
                    let limit = playlist || queries.count > 1 ? 3 : 8
                    var added = 0
                    for (row, assessment) in ranker.ranked(results) {
                        var fit = assessment
                        if let focus { fit.otherTitle = !RecordingRanker.normalized(row.trackName).contains(focus) }
                        guard !self.options.contains(where: { $0.track.hasRecording(row.link) && $0.cue == cue }) else { continue }
                        if similar {
                            let key = RecordingRanker.baseTitle(row.trackName)
                            guard !fit.excluded, !key.isEmpty, seenTitles.insert(key).inserted else { continue }
                        }
                        self.options.append(FindingOption(id: "C\(self.options.count + 1)", track: row.favorite,
                            cue: cue, year: String((row.releaseDate ?? "").prefix(4)),
                            duration: row.trackTimeMillis.map { Discovery.clock($0 / 1000) } ?? "",
                            confirmed: isExact && !fit.excluded && fit.warnings.isEmpty, fit: fit))
                        added += 1
                        if added >= limit { break }
                    }
                } catch {
                    guard !Task.isCancelled && self.generation == token else { return }
                    failures += 1
                    if !playlist { self.notice = error.localizedDescription }
                }
            }
            if playlist {
                self.notice = "本批 \(queries.count) 首 · 无结果 \(missing) 首 · 查询失败 \(failures) 首"
            } else if snapshot.intent == .identify && !self.options.isEmpty && self.notice.isEmpty &&
                        self.visible.allSatisfy({ $0.fit.excluded || !$0.fit.warnings.isEmpty }) {
                self.notice = "目录未能核实你要的版本。下方保留相关曲目供手动比较。"
            } else if similar && !snapshot.seeds.isEmpty && !self.options.isEmpty && self.notice.isEmpty {
                self.notice = "已跳过曲库里的同名曲目。可请 Agent 对照参考曲筛选。"
            } else if self.options.isEmpty && self.notice.isEmpty {
                self.notice = snapshot.intent == .memory ? "曲库里没有匹配的歌，试试其他备注或关键词。" : "暂无候选，可请 Agent 根据线索整理搜索词。"
            }
        }
    }

    func payload() -> Object {
        var rows = [Object]()
        for item in reviewable {
            var row: Object = item.publicFields
            if item.local && sendingNotes { row["note"] = SongClues.sanitized(item.track.note, limit: 150) }
            rows.append(row)
        }
        let question = SongClues.sanitized(input.question, limit: 350)
        var data: Object = ["intent": input.intent.rawValue, "request": question,
                "videoPosition": input.intent == .memory || input.intent == .playlist ? "" : input.seconds.map(Discovery.clock) ?? "",
                "evidence": input.intent == .playlist || input.intent == .memory ? "" : input.matchedExcerpt,
                "keywords": input.intent == .memory || input.intent == .playlist ? "" : SongClues.sanitized(followUp.isEmpty ? input.term : followUp, limit: 140),
                "candidates": rows]
        if !input.seeds.isEmpty {
            data["references"] = input.seeds.map(\.display).joined(separator: "\n")
        }
        return data
    }

    func analyze(with engine: Engine) {
        guard allowAnalysis, Subscription(rawValue: engine.backend) != nil else { return }
        guard provider.isEmpty || provider == engine.backend else {
            notice = "本次查找已绑定原先的订阅，请切回该工具或重新查找。"
            return
        }
        let data = payload()
        let sent = reviewable
        let token = generation
        cancellation = engine.cancellation
        provider = engine.backend
        calls += 1
        notice = ""
        progress = "正在用 \(engine.backend == "codex" ? "Codex" : "Claude Code") 核对版本…"
        work = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generation == token {
                    self.progress = ""
                    self.cancellation = nil
                    self.work = nil
                }
            }
            do {
                let raw = try await self.ask(engine, data)
                guard !Task.isCancelled && self.generation == token else { return }
                self.decision = FindingDecision.from(raw, candidates: sent, intent: self.input.intent)
                if self.input.intent == .playlist || self.input.intent == .memory || self.calls == 2 {
                    self.decision.next = ""
                }
                if self.decision.picks.isEmpty && self.decision.next.isEmpty && self.decision.question.isEmpty {
                    self.notice = "证据不足，未确认版本。你仍可以手动选择。"
                }
            } catch {
                guard !Task.isCancelled && self.generation == token else { return }
                self.notice = error.localizedDescription
            }
        }
    }

    func canLink(_ option: FindingOption) -> Bool {
        guard input.intent == .identify, option.track.recording != nil else { return false }
        if let matchingID { return matchingID != option.track.id }
        guard option.local, let origin = input.origin, origin.link != nil else { return false }
        return !option.track.includes(.bookmark(origin))
    }

    func save(_ option: FindingOption, to library: TrackCollection) throws {
        if option.local {
            guard library.items.contains(where: { $0.id == option.track.id }) else { throw Failure("这首歌已从曲库移除，请重新查找。") }
            if !canLink(option) { library.select(option.track.id); return }
        }
        var item = option.track
        if option.local { item.note = "" }
        if let origin = option.cue ?? input.origin, input.intent != .similar {
            item.sources = [origin]
            if input.intent == .identify && input.activeCue != nil && !input.question.isEmpty {
                item.note = input.question
            }
        }
        var replacement = input.intent == .identify ? matchingID : nil
        if replacement == nil, let cue = item.sources.first, cue.link != nil, cue.seconds != nil {
            replacement = library.items.first { $0.recording == nil && $0.includes(.bookmark(cue)) }?.id
        }
        let id = try library.add([item], replacing: replacement)
        bookmarkIDs[option.id] = id
        if replacement != nil && matchingID == replacement { matchingID = nil; library.select(id) }
    }
}
