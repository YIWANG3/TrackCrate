import Foundation

@main
struct CollectionTests {
    @MainActor static func main() async throws {
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let place = temp.appendingPathComponent("test.tccatalog")
        func reopen() -> TrackCollection { TrackCollection(at: place, folder: temp.appendingPathComponent("music")) }
        let library = reopen()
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
        let told = Discovery(link: video.link, seconds: 290, caption: "04:50 Shade，鼓点进来很舒服")
        precondition(track.remark(of: track.sources[0]).isEmpty && other.remark(of: other.sources[0]).isEmpty, "The time and the name are shown already")
        precondition(other.remark(of: told) == "Shade，鼓点进来很舒服" && other.remark(of: Discovery(link: nil, seconds: nil, caption: "3:4 比例")) == "3:4 比例")
        let firstID = try library.add([track, other])
        precondition(library.items.map(\.title) == ["Morning — Iris", "Shade"])
        let duplicateID = try library.add([track])
        precondition(duplicateID == firstID && library.items.count == 2)
        var edited = library.items[0]
        edited.note = "冬天 Drone"
        try library.edit(edited)
        precondition(reopen().items.first?.matches("iris 冬天 BV12g4 01:02:03") == true)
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
        let saved = reopen().items.first { $0.id == firstID }!
        precondition(saved.sources.count == 2 && saved.note == edited.note && saved.recording == recording.recording)
        try library.remove(firstID)
        precondition(reopen().items.map(\.id) == [other.id])
        print("PASS: playable source addresses, cue identity, merge, searchable notes, edit, reload and removal")

        try await checkCatalogs()
        try await checkCatalogSafety()
        try await checkCatalogAccess()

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

        var climb = Favorite(title: "Later", artist: "Iris")
        climb.note = "雪山航拍"
        let corner = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: corner, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: corner) }
        let shelf = TrackCollection(at: corner.appendingPathComponent("shelf.tccatalog"), folder: corner.appendingPathComponent("music"))
        try shelf.add([climb, Favorite(title: "Unrelated")])
        precondition(shelf.search("上次拍雪山用的那首").isEmpty && shelf.closest(to: "上次拍雪山用的那首").map(\.title) == ["Later"])
        precondition(shelf.closest(to: "完全没有").isEmpty)
        precondition(shelf.closest(to: "上次去雪山航拍時聽的").map(\.title) == ["Later"], "Traditional and simplified characters are the same")
        print("PASS: benchmark catalog parsing, URL safety, and songs found by part of a note")
    }
}
