import Foundation

/// The `.tccatalog` package on disk: what is in it, and how it follows the music folder.
@MainActor
func checkCatalogs() async throws {
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = temp.appendingPathComponent("BGM", isDirectory: true)
    let place = temp.appendingPathComponent("我的曲库.tccatalog")
    try fm.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temp) }
    func write(_ path: String, _ text: String = "") throws -> URL {
        let file = folder.appendingPathComponent(path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file.canonical
    }
    func rows(_ sql: String) throws -> [Object] { try Database(CatalogFile(url: place).database).rows(sql) }

    let library = TrackCollection(at: place, folder: folder)
    await library.sync()
    precondition(library.items.isEmpty && !fm.fileExists(atPath: place.path), "Looking must not create a catalog")

    // One folder per download, a loose file, and things that aren't songs.
    let manifest = #"{"audio":"song.opus","title":"Video","track":"Song","artist":"Artist","duration":"123.200","album":"Café","release_year":2003,"genres":["Rock"],"tags":["現場","慢歌"],"id":"ABC12345678","url":"https://www.youtube.com/watch?v=ABC12345678"}"#
    let song = try write("album/song.opus", "song")
    _ = try write("album/track.json", manifest)
    _ = try write("album/other.FLAC", "other")
    let loose = try write("Loose.mp3", "loose")
    _ = try write(".work-123/partial.m4a")
    _ = try write("orphan/track.json", manifest)
    _ = try write("cover.png")
    try fm.createSymbolicLink(at: folder.appendingPathComponent("alias.opus"), withDestinationURL: song)
    await library.sync()
    precondition(library.problem == nil && library.scanProblem == nil && Set(library.items.map(\.title)) == ["Song", "other", "Loose"])
    let first = library.items.first { $0.title == "Song" }!
    precondition(first.artist == "Artist" && first.album == "Café" && first.recording?.absoluteString.hasSuffix("ABC12345678") == true)
    precondition(library.audio(first) == song && library.local[song]?.duration == "2:03" && library.download(of: first.recording) == song)
    precondition(library.search("cafe 现场 2003 ARTIST").map(\.id) == [first.id] && library.search("Artist 1998").isEmpty)
    precondition(library.search("https://youtu.be/ABC12345678").map(\.id) == [first.id] && library.search("").count == 3)
    print("PASS: catalog scan, metadata, fallbacks, hidden and linked files, mixed-language search")

    // What AfterFrame reads. The fingerprint was computed with AfterFrame's own Python code.
    let asset = try rows("SELECT * FROM assets WHERE extension='.opus'")[0]
    let path = asset["canonical_path"] as! String
    precondition(asset["asset_type"] as? String == "audio" && asset["stem"] as? String == "song" && asset["file_size"] as? Int == 4)
    precondition(asset["fingerprint"] as? String == "d2ee5d57553664cc436a471885df772b358c3e7f")
    precondition(asset["asset_id"] as? String == "audio_" + LocalTrack.sha1("\(asset["fingerprint"]!):\(path)").prefix(24))
    precondition(path.hasPrefix("/private/") || !song.path.hasPrefix("/var/"), "Paths are stored the way the file system resolves them")
    let shown = try JSONSerialization.jsonObject(with: Data((asset["metadata_json"] as! String).utf8)) as! Object
    precondition(shown["title"] as? String == "Song" && shown["artist"] as? String == "Artist" && shown["duration"] as? Double == 123.2)
    let info = try rows("SELECT * FROM catalog_info")
    let tags = try rows("SELECT tag, source FROM asset_tags"), listed = try rows("SELECT * FROM image_lookup_registry WHERE match_status='unmatched'")
    precondition(info.count == 1 && info[0]["schema_version"] as? Int == 17 && listed.count == 3)
    precondition(tags.count == 1 && tags[0]["tag"] as? String == "Rock")
    let stored = try rows("SELECT value FROM tc_info WHERE key='music_folder'")
    precondition(stored[0]["value"] as? String == "BGM")
    let files = try fm.contentsOfDirectory(atPath: place.path)
    precondition(files == ["catalog.sqlite3"], "No journal may be left behind, AfterFrame would call the catalog busy")
    print("PASS: catalog package uses AfterFrame's tables, IDs and fingerprints")

    // Saved songs and downloads meet in one entry.
    let cue = Favorite.cue("02:31 Rain — Iris", from: Discovery.from("BV12g4y137UA"))
    let wish = Favorite(title: "Later", artist: "Iris", recording: URL(string: youtube + "LATER123456"))
    let rain = try library.add([cue])
    let later = try library.add([wish])
    precondition(library.items.count == 5 && library.audio(library.items[0]) == nil && library.summary(library.file) == "5 首 · 2 首未下载")
    let downloaded = try write("rain/rain.opus", "rain")
    _ = try write("rain/track.json", #"{"audio":"rain.opus","title":"Rain (Official)","artist":"Iris","url":"https://www.youtube.com/watch?v=RAIN1234567"}"#)
    let named = try write("later.m4a", "later")
    await library.sync([.init(file: downloaded, origin: cue.sources[0]), .init(file: named, item: later)])
    let merged = library.items.first { $0.id == rain }!
    precondition(library.items.count == 5 && merged.files == [downloaded] && merged.title == "Rain — Iris" && merged.sources == cue.sources)
    precondition(merged.recording?.absoluteString.hasSuffix("RAIN1234567") == true)
    precondition(library.items.first { $0.id == later }?.files == [named] && library.summary(library.file) == "5 首")

    // A moved file keeps its song, notes and asset. A changed one is read again.
    var noted = library.items.first { $0.files == [loose] }!
    noted.note = "片尾"
    try library.edit(noted)
    let before = try rows("SELECT asset_id FROM assets WHERE extension='.mp3'")[0]["asset_id"] as? String
    let moved = folder.appendingPathComponent("Moved.mp3")
    try fm.moveItem(at: loose, to: moved)
    await library.sync()
    let kept = library.items.first { $0.id == noted.id }!
    precondition(kept.files == [moved.canonical] && kept.note == "片尾" && library.items.count == 5)
    let after = try rows("SELECT asset_id FROM assets WHERE extension='.mp3'")
    precondition(after.map { $0["asset_id"] as? String } == [before])
    // Two files that trade names collide on the path both of them had.
    let other = folder.appendingPathComponent("album/other.FLAC")
    try fm.removeItem(at: moved)
    try fm.removeItem(at: other)
    try Data("loose".utf8).write(to: other)
    await library.sync()
    precondition(library.scanProblem == nil && library.items.count == 5 && library.summary(library.file) == "5 首 · 1 首未下载")
    try Data("invalid".utf8).write(to: folder.appendingPathComponent("album/track.json"))
    await library.sync()
    precondition(library.local[song]?.title == "song" && library.items.first { $0.id == first.id }?.title == "Song", "The user's catalog wins over a damaged file")
    print("PASS: saved songs and downloads merge, moved, renamed and missing files keep their entry")

    // Removing a song leaves the file alone and doesn't bring it back, until it is downloaded again.
    try library.remove(later)
    await library.sync()
    precondition(library.items.count == 4 && fm.fileExists(atPath: named.path) && !library.items.contains { $0.files == [named] })
    let removed = try rows("SELECT * FROM assets WHERE canonical_path LIKE '%later.m4a'")
    precondition(removed.isEmpty)
    await library.sync([.init(file: named)])
    precondition(library.items.count == 5 && library.items[0].files == [named])

    let reloaded = TrackCollection(at: place, folder: temp)
    precondition(reloaded.items == library.items && reloaded.folder == folder.canonical && reloaded.local == library.local)
    // Both can move to another disk together.
    let away = temp.appendingPathComponent("disk", isDirectory: true)
    try fm.createDirectory(at: away, withIntermediateDirectories: true)
    try fm.copyItem(at: place, to: away.appendingPathComponent("copy.tccatalog"))
    let copy = TrackCollection(at: away.appendingPathComponent("copy.tccatalog"), folder: temp)
    precondition(copy.folder == away.appendingPathComponent("BGM").canonical && copy.items.count == 5)
    print("PASS: removal keeps files, a repeated download returns, catalogs reload and move with their folder")

    // Create, switch, forget, and remember the open one.
    let name = "trackcrate-tests-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(folder.path, forKey: "archivePath")
    let app = TrackCollection(defaults: defaults)
    precondition(app.file.url.path == place.path && app.folder.path == folder.path, "The folder chosen in 1.0 stays in use")
    try app.open(place)
    try fm.createDirectory(at: temp.appendingPathComponent("雪山"), withIntermediateDirectories: true)
    try app.create(at: temp.appendingPathComponent("雪山"))
    precondition(app.file.name == "雪山" && app.items.isEmpty && app.folder.lastPathComponent == "雪山 音乐")
    precondition(app.catalogs.map(\.name) == ["雪山", "我的曲库"] && app.summary(app.catalogs[1]) == "5 首" && app.summary(app.file) == "0 首")
    do { try app.create(at: place); preconditionFailure("An existing catalog was replaced") } catch {}
    precondition(app.file.name == "雪山")
    try app.add([wish])
    try app.open(place)
    precondition(app.items.count == 5)
    let again = TrackCollection(defaults: defaults)
    precondition(again.file == app.file && again.items.isEmpty)
    again.load()
    precondition(again.items.count == 5 && again.summary(again.catalogs[1]) == "1 首")
    again.forget(again.catalogs[1])
    precondition(again.catalogs.count == 1)
    // The first launch knows its catalog before there is one.
    defaults.removePersistentDomain(forName: name)
    defaults.set(temp.appendingPathComponent("first/BGM").path, forKey: "archivePath")
    let fresh = TrackCollection(defaults: defaults)
    fresh.load()
    let original = fresh.file
    precondition(!original.exists && fresh.catalogs == [original])
    try fresh.add([wish])
    try fresh.create(at: temp.appendingPathComponent("second"))
    try fresh.open(URL(fileURLWithPath: original.url.path))
    precondition(fresh.file == original && fresh.catalogs.map(\.name) == [original.name, "second"], "A catalog is listed twice")
    print("PASS: new, open, switch, forget and restore catalogs")

    // Never write to something that isn't understood.
    let damaged = temp.appendingPathComponent("broken.tccatalog"), broken = Data("{broken".utf8)
    try fm.createDirectory(at: damaged, withIntermediateDirectories: true)
    try broken.write(to: CatalogFile(url: damaged).database)
    let protected = TrackCollection(at: damaged, folder: folder)
    precondition(protected.problem != nil)
    do { try protected.add([wish]); preconditionFailure("A damaged catalog was overwritten") } catch {}
    await protected.sync()
    let bytes = try Data(contentsOf: CatalogFile(url: damaged).database)
    precondition(bytes == broken)
    let db = try Database(CatalogFile(url: place).database)
    try db.run("UPDATE tc_tracks SET recording_url='file:///etc/passwd', sources_json=? WHERE track_id=?",
               [#"[{"link":"file:///etc/passwd","caption":""}]"#, rain.uuidString])
    precondition(TrackCollection(at: place, folder: folder).items.first { $0.id == rain }.map { $0.recording == nil && $0.sources.isEmpty } == true)
    try db.run("UPDATE tc_info SET value='2' WHERE key='format_version'")
    do { try app.open(place); preconditionFailure("A newer catalog was opened") } catch { precondition(error.localizedDescription.contains("更新")) }
    try fm.removeItem(at: temp.appendingPathComponent("雪山.tccatalog"))
    do { try app.open(temp.appendingPathComponent("雪山.tccatalog")); preconditionFailure("A missing catalog was opened") } catch {}
    print("PASS: damaged, newer, missing and foreign catalogs are refused or cleaned")
}
