import Foundation

// An opt-in metadata retrieval benchmark. Each catalog query is the same
// before and after ranking. Additional clues are for the local ranker only.
// IDs were labelled against the US storefront on 2026-12-24.
// Omit vanished tracks from the ranking denominator, but report the misses.
@main
struct CatalogBenchmark {
    static let cases: [(String, String, Set<Int64>)] = [
        ("Hotel California Eagles", "1994 MTV 现场", [1453925093]),
        ("告白氣球 周杰倫", "2016 和 LOKEY 合唱的现场", [1601722335]),
        ("海闊天空 Beyond", "海阔天空，2003 年的现场版", [1792344995]),
        ("Bad Guy Billie Eilish", "Billie Eilish 2019 年的独唱原版", [1450695739]),
        ("Viva La Vida Coldplay", "Live in Paris", [1579715662]),
        ("Take On Me a-ha", "Kygo 混音", [1032913975, 1087629600]),
        ("Hallelujah", "Jeff Buckley 的版本", [1046187586]),
        ("Shape of You Ed Sheeran", "木吉他 Acoustic 版", [1202046879]),
        ("Blinding Lights The Weeknd", "2019 原版，不要混音也不要现场", [1499378607, 1499386265, 1505683988, 1505683967, 1550875220]),
        ("Fast Car", "Passenger 翻唱", [1253048175]),
        ("天空之城 久石讓", "Carrying You，井上杏美 Azumi Inoue 演唱", [882407940]),
        ("Rolling in the Deep Adele", "找 Linkin Park 现场翻唱", [449087660]),
        ("Summertime Sadness Lana Del Rey", "Cedric Gervais Remix", [1445306992, 1445314644]),
        ("Numb Linkin Park", "Live in Texas", [1668486270]),
        ("Fix You Coldplay", "2005 的录音室版本", [1123076826, 693488530]),
        ("青花瓷", "琵琶演奏版", [1649967161]),
        ("River Flows in You Yiruma", "Yiruma 的管弦乐版", [1552158324]),
        ("夜空中最亮的星", "张杰的现场版，2014", [1705813777]),
        ("昨日重現", "乔维怡的伴奏", [1620344324]),
        ("Someone Like You Adele", "Adele 2011 录音室版", [1544491998])
    ]

    static func main() async throws {
        let clock = ContinuousClock()
        var base = [0, 0], ranked = [0, 0], available = 0, fetched = 0
        var total = Duration.zero
        for (index, example) in cases.enumerated() {
            let (term, hint, answers) = example
            let request = try MusicCatalog.request(for: term, country: "US")
            let results: [CatalogTrack]
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("Catalog unavailable") }
                results = try MusicCatalog.decode(data)
                fetched += 1
            } catch {
                print("Request failed:", term, error.localizedDescription)
                if index < cases.count - 1 { try await Task.sleep(for: .seconds(3.5)) }
                continue
            }
            let start = clock.now
            let clues = RecordingRanker(term: term, request: hint)
            let sorted = clues.sorted(results)
            total += start.duration(to: clock.now)
            let first = results.firstIndex { answers.contains($0.trackId) }
            let after = sorted.firstIndex { answers.contains($0.trackId) }
            if let first, let after {
                available += 1
                for (i, cutoff) in [1, 3].enumerated() {
                    if first < cutoff { base[i] += 1 }
                    if after < cutoff { ranked[i] += 1 }
                }
                print("\(term)  \(hint)  #\(first+1) → #\(after+1)")
            } else { print("Target unavailable:", term) }
            if index < cases.count - 1 { try await Task.sleep(for: .seconds(3.5)) }
        }
        print("Queries \(cases.count), fetched \(fetched), available \(available), top 1 / 3 from \(base) to \(ranked), local ranking \(total), model calls 0")
        precondition(available > 0)
    }
}

private extension RecordingRanker {
    func ranked(_ rows: [CatalogTrack]) -> [(track: CatalogTrack, fit: RecordingFit)] {
        rows.map { row in
            (track: row, fit: evaluate(row.favorite, year: String((row.releaseDate ?? "").prefix(4))))
        }.sorted { $0.fit.score > $1.fit.score }
    }

    func sorted(_ rows: [CatalogTrack]) -> [CatalogTrack] { ranked(rows).map(\.track) }
}
