import Foundation

@main
struct CollectionTests {
    @MainActor static func main() async throws {
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let file = temp.appending(path: "test.json")
        let library = TrackCollection(file: file)
        let source = Discovery.from("山谷航拍 https://youtu.be/ABC12345678?si=test&t=1h2m3s")!
        precondition(source.caption == "山谷航拍" && source.seconds == 3723)
        precondition(source.destination?.absoluteString == "https://www.youtube.com/watch?v=ABC12345678&t=3723")
        precondition(Discovery.from("file:///tmp/test") == nil)
        precondition(Discovery.from("https://someone:password@example.com/") == nil)
        precondition(Discovery.from("BV12g4y137UA")?.platform == "哔哩哔哩")
        let video = Discovery.from("https://www.bilibili.com/video/BV12g4y137UA/?p=2&spm_id_from=a&t=3")!
        let track = Favorite.cue("01：02：03  Morning — Iris", from: video)
        precondition(track.title == "Morning — Iris")
        precondition(track.primaryURL?.absoluteString == "https://www.bilibili.com/video/BV12g4y137UA/?p=2&t=3723")
        let other = Favorite.cue("04:50 Shade", from: video)
        let firstID = try library.add([track, other])
        precondition(library.items.map(\.title) == ["Morning — Iris", "Shade"])
        let duplicateID = try library.add([track])
        precondition(duplicateID == firstID && library.items.count == 2)
        var edited = library.items[0]
        edited.note = "冬天 Drone"
        try library.edit(edited)
        precondition(TrackCollection(file: file).items.first?.matches("iris 冬天 BV12g4 01:02:03") == true)
        let standalone = try library.add([.bookmark(source)])
        let recording = Favorite(title: "Morning", artist: "Iris", recording: URL(string: "https://music.apple.com/us/song/morning/111")!)
        try library.add([recording], replacing: firstID)
        let combined = try library.add([recording], replacing: standalone)
        precondition(combined == firstID && library.items.count == 2)
        let again = try library.add([.bookmark(source)])
        precondition(again == firstID && library.items.count == 2)
        let otherName = URL(string: "https://music.apple.com/cn/album/morning/212?i=111")!
        let sameID = try library.add([Favorite(title: "早晨", recording: otherName)])
        precondition(sameID == firstID && library.items.count == 2)
        precondition(!recording.hasRecording(URL(string: "https://music.apple.com/us/album/morning/111")))
        precondition(!recording.hasRecording(URL(string: "https://music.apple.com/us/album/morning/111?i=112")))
        precondition(!recording.hasRecording(URL(string: "https://music.apple.com.example.com/us/song/morning/111")))
        let saved = TrackCollection(file: file).items.first { $0.id == firstID }!
        precondition(saved.sources.count == 2 && saved.note == edited.note && saved.recording == recording.recording)
        try library.remove(firstID)
        precondition(TrackCollection(file: file).items.map(\.id) == [other.id])
        let broken = Data("{broken".utf8)
        try broken.write(to: file)
        let protected = TrackCollection(file: file)
        precondition(protected.problem != nil)
        do { try protected.add([track]); preconditionFailure("A damaged collection was overwritten") } catch {}
        let bytes = try Data(contentsOf: file)
        precondition(bytes == broken)
        print("PASS: playable source addresses, cue identity, merge, searchable notes, edit, reload, removal and corrupt file protection")

        let url = try MusicCatalog.request(for: "C++ & 東京", country: "US").url!
        precondition(url.absoluteString.contains("C%2B%2B%20%26%20") && url.absoluteString.contains("entity=song"))
        let sample = Data(#"""
        {"results":[
          {"trackId":1, "trackName":"Morning", "artistName":"Iris","trackViewUrl":"https://music.apple.com/us/album/test/101?i=111&uo=4"},
          {"trackId":1, "trackName":"Morning", "artistName":"Iris","trackViewUrl":"https://music.apple.com/other"},
          {"trackId":3, "trackName":"Blocked", "artistName":"Iris","trackViewUrl":"https://music.apple.com.example.org/music"}
        ]}
        """#.utf8)
        let results = try MusicCatalog.decode(sample)
        precondition(results.count == 1 && results.first?.link?.absoluteString == "https://music.apple.com/us/album/test/101?i=111")
        let search = CatalogSearch { term in
            if term == "old" {
                try? await Task.sleep(for: .milliseconds(40))
                return []
            }
            return results
        }
        search.prepare("old")
        search.submit()
        await Task.yield()
        search.query = "new"
        search.submit()
        try await Task.sleep(for: .milliseconds(100))
        precondition(search.rows == results && !search.busy)
        search.query = "https://example.com"
        search.submit()
        precondition(!search.message.isEmpty && search.rows.isEmpty && !search.busy)
        print("PASS: catalog parsing, URL safety, escaping and latest search wins")
    }
}
