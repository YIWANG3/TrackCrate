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

/// Nothing the user saved may get lost, and a catalog that isn't ours to write stays as it is.
@MainActor
func checkCatalogSafety() async throws {
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let home = temp.appendingPathComponent("home"), folder = home.appendingPathComponent("BGM", isDirectory: true)
    let place = home.appendingPathComponent("songs.tccatalog")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temp) }
    func write(_ file: URL, _ text: String) throws -> URL {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file.canonical
    }
    func rows(_ sql: String, _ catalog: URL? = nil) throws -> [Object] {
        try Database(CatalogFile(url: catalog ?? place).database).rows(sql)
    }
    func assets(_ name: String) throws -> Int { try rows("SELECT 1 FROM assets WHERE canonical_path LIKE '%/\(name)'").count }
    let library = TrackCollection(at: place, folder: folder)
    func item(_ file: URL) -> Favorite? { library.items.first { $0.files?.contains(file) == true } }

    // Linking a version that is already in the catalog merges two entries. The file changes hands, it isn't removed.
    let foo = try write(folder.appendingPathComponent("foo.mp3"), "foo")
    await library.sync()
    var scanned = item(foo)!
    scanned.note = "片头"
    try library.edit(scanned)
    let version = Favorite(title: "Foo", artist: "Iris", recording: URL(string: "https://music.apple.com/us/song/foo/111"))
    let wish = try library.add([version])
    try library.add([Favorite(title: "Foo", artist: "Iris", recording: version.recording)], replacing: scanned.id)
    await library.sync()
    precondition(library.items.count == 1 && library.items[0].id == wish && library.items[0].note == "片头")
    let tombstones = try rows("SELECT * FROM deleted_files"), kept = try assets("foo.mp3")
    precondition(library.audio(library.items[0]) == foo && kept == 1 && tombstones.isEmpty)
    // What was found along with a version is added to what was noted before.
    let cue = Discovery(link: URL(string: "https://www.bilibili.com/video/BV12g4y137UA/"), seconds: 90, caption: "01:30")
    let clue = try library.add([Favorite(title: "Clue", note: "旧备注", sources: [cue])])
    let second = Discovery(link: cue.link, seconds: 200, caption: "03:20")
    try library.add([Favorite(title: "Found", note: "现场版", recording: URL(string: youtube + "FOUND123456"), sources: [second])], replacing: clue)
    let found = library.items.first { $0.id == clue }!
    precondition(found.title == "Found" && found.note == "旧备注\n现场版" && found.sources == [cue, second])
    // A file of two songs stays when one of them goes. The last one takes it along, until it is linked again.
    try library.edit({ var song = found; song.files = [foo]; return song }())
    try library.remove(clue)
    await library.sync()
    let shared = try assets("foo.mp3")
    precondition(library.audio(library.items[0]) == foo && shared == 1)
    try library.remove(wish)
    await library.sync()
    let dropped = try assets("foo.mp3")
    precondition(library.items.isEmpty && dropped == 0)
    let again = try library.add([Favorite(title: "Again")])
    let outside = try write(temp.appendingPathComponent("outside.mp3"), "outside")
    try library.edit({ var song = library.items[0]; song.files = [foo, outside]; return song }())
    await library.sync()
    let linked = try assets("foo.mp3") + assets("outside.mp3")
    precondition(library.items.map(\.id) == [again] && library.local.count == 2 && linked == 2)
    try library.edit({ var song = library.items[0]; song.files = [foo]; return song }())
    await library.sync()
    let unlinked = try assets("outside.mp3")
    precondition(unlinked == 0 && library.local.count == 1, "AfterFrame would list a file that no song uses")
    // Saving a form takes over what was changed in it, not what happened to the song meanwhile.
    let original = library.items[0]
    var draft = original, meanwhile = original
    draft.note = "表单"
    meanwhile.files = [foo, outside]
    meanwhile.album = "Album"
    try library.edit(meanwhile)
    try library.edit(draft, from: original)
    precondition(library.items[0].note == "表单" && library.items[0].album == "Album" && library.items[0].files == [foo, outside])
    print("PASS: merged, shared, relinked and unlinked files, notes and sources survive linking a version")

    // A copy on another disk is on its own, although the first one is still there.
    let gone = try write(folder.appendingPathComponent("gone.mp3"), "gone"), loose = try write(folder.appendingPathComponent("sub/loose.mp3"), "loose")
    await library.sync()
    try library.remove(item(gone)!.id)
    try library.edit({ var song = item(loose)!; song.note = "散装"; return song }())
    let disk = temp.appendingPathComponent("disk")
    try fm.copyItem(at: home, to: disk)
    let copy = TrackCollection(at: disk.appendingPathComponent("songs.tccatalog"), folder: temp)
    await copy.sync()
    precondition(copy.scanProblem == nil && Set(copy.items.map(\.id)) == Set(library.items.map(\.id)), "Removed songs came back or known ones were added twice")
    let there = disk.appendingPathComponent("BGM/sub/loose.mp3").canonical
    precondition(copy.items.first { $0.note == "散装" }?.files == [there] && copy.local[there] != nil && copy.local[loose] == nil)
    precondition(library.audio(item(loose)!) == loose)
    // Files with the same content are told apart by name.
    let twins = try ["a/one.mp3", "a/two.mp3"].map { try write(folder.appendingPathComponent($0), "twin") }
    await library.sync()
    for twin in twins { try library.edit({ var song = item(twin)!; song.note = twin.lastPathComponent; return song }()) }
    let count = library.items.count
    try fm.moveItem(at: folder.appendingPathComponent("a"), to: folder.appendingPathComponent("b"))
    await library.sync()
    precondition(library.items.count == count && ["one.mp3", "two.mp3"].allSatisfy { item(folder.appendingPathComponent("b/" + $0).canonical)?.note == $0 })
    // One unreadable file must not keep the others out.
    let secret = try write(folder.appendingPathComponent("secret.mp3"), "secret"), fine = try write(folder.appendingPathComponent("fine.mp3"), "fine")
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: secret.path)
    await library.sync()
    precondition(library.scanProblem == nil && item(fine) != nil && item(secret) == nil)
    print("PASS: copied folders, identical files and an unreadable one")

    // Reading works where nothing can be written.
    try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: library.file.database.path)
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: place.path)
    let archived = TrackCollection(at: place, folder: folder)
    precondition(archived.problem == nil && archived.items == library.items)
    do { try archived.add([version]); preconditionFailure("A read-only catalog was changed") } catch { precondition(error.localizedDescription.contains("只读"), error.localizedDescription) }
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place.path)
    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: library.file.database.path)
    // A newer catalog keeps every byte, whatever journal it uses.
    let newer = CatalogFile(url: disk.appendingPathComponent("songs.tccatalog"))
    do {
        let db = try Database(newer.database)
        try db.run("UPDATE tc_info SET value='2' WHERE key='format_version'")
        _ = try db.rows("PRAGMA journal_mode=WAL")
    }
    // One of ours that was switched to WAL opens, and the next write switches it back.
    let switched = temp.appendingPathComponent("switched.tccatalog")
    _ = try CatalogFile.create(at: switched, folder: folder)
    do { _ = try Database(CatalogFile(url: switched).database).rows("PRAGMA journal_mode=WAL") }
    let other = TrackCollection(at: switched, folder: folder)
    precondition(other.problem == nil, other.problem ?? "")
    try other.add([version])
    let left = try fm.contentsOfDirectory(atPath: switched.path)
    precondition(left == ["catalog.sqlite3"])

    let bytes = try Data(contentsOf: newer.database)
    do { _ = try newer.read(); preconditionFailure("A newer catalog was read") } catch { precondition(error.localizedDescription.contains("更新")) }
    do { try newer.setFolder(folder); preconditionFailure("A newer catalog was changed") } catch {}
    let untouched = try Data(contentsOf: newer.database)
    precondition(untouched == bytes)
    // A package that is there without its database isn't free to take.
    let pending = temp.appendingPathComponent("pending.tccatalog"), blank = temp.appendingPathComponent("blank.tccatalog")
    _ = try write(pending.appendingPathComponent(".catalog.sqlite3.icloud"), "placeholder")
    do { _ = try CatalogFile.create(at: pending, folder: folder); preconditionFailure("A package was taken over") } catch {}
    let inside = try fm.contentsOfDirectory(atPath: pending.path)
    precondition(inside == [".catalog.sqlite3.icloud"])
    try fm.createDirectory(at: blank, withIntermediateDirectories: true)
    let filled = try CatalogFile.create(at: blank, folder: folder).read()
    let around = try fm.contentsOfDirectory(atPath: temp.path)
    precondition(filled.items.isEmpty && !around.contains { $0.hasPrefix(".") }, "The draft of a new catalog was left behind")
    // The default place may be behind a link, and an earlier build could remember a catalog twice.
    let name = "trackcrate-tests-" + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let link = temp.appendingPathComponent("link")
    try fm.createDirectory(at: temp.appendingPathComponent("real"), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: link, withDestinationURL: temp.appendingPathComponent("real"))
    defaults.set(link.appendingPathComponent("BGM").path, forKey: "archivePath")
    let app = TrackCollection(defaults: defaults)
    app.load()
    try app.add([version])
    let start = app.file
    try app.open(blank)
    try app.open(link.appendingPathComponent(start.url.lastPathComponent))
    precondition(app.file == start && app.catalogs.count == 2)
    defaults.set([start.url.path, link.appendingPathComponent(start.url.lastPathComponent).path, blank.path], forKey: "catalogs")
    let remembered = TrackCollection(defaults: defaults)
    remembered.load()
    precondition(remembered.catalogs.count == 2)
    print("PASS: read-only, newer, unfinished and linked catalogs")
}

/// What a second review and its check turned up: newer catalogs with unfinished writes, protected ones,
/// other music folders, and saving while a scan writes.
@MainActor
func checkCatalogAccess() async throws {
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).canonical
    defer { try? fm.removeItem(at: temp) }
    func write(_ path: String, _ text: String) throws -> URL {
        let file = temp.appendingPathComponent(path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file.canonical
    }
    func library(_ name: String, _ folder: String) -> TrackCollection {
        TrackCollection(at: temp.appendingPathComponent(name + ".tccatalog"), folder: temp.appendingPathComponent(folder, isDirectory: true))
    }
    func note(_ text: String, on file: URL, in library: TrackCollection) throws {
        var song = library.items.first { $0.files?.contains(file) == true }!
        song.note = text
        try library.edit(song)
    }
    func protect(_ catalog: CatalogFile, _ on: Bool) throws {
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: catalog.url.path)
        try fm.setAttributes([.posixPermissions: on ? 0o444 : 0o644], ofItemAtPath: catalog.database.path)
        if on { try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: catalog.url.path) }
    }
    func state(_ catalog: CatalogFile) throws -> [String: Data] {
        var parts = [String: Data]()
        for part in try fm.contentsOfDirectory(atPath: catalog.url.path) { parts[part] = try Data(contentsOf: catalog.url.appendingPathComponent(part)) }
        return parts
    }

    // A newer version was cut off while writing, or left its changes in a WAL. Neither is ours to settle.
    _ = try write("m/a.mp3", "a")
    let made = library("made", "m")
    await made.sync()
    let journal = CatalogFile(url: temp.appendingPathComponent("journal.tccatalog")), wal = CatalogFile(url: temp.appendingPathComponent("wal.tccatalog"))
    let ours = CatalogFile(url: temp.appendingPathComponent("ours.tccatalog"))
    try fm.copyItem(at: made.file.url, to: wal.url)
    do {
        let db = try Database(made.file.database)
        try db.run("CREATE TABLE big (x)")
        try db.transaction { for _ in 0..<500 { try db.run("INSERT INTO big VALUES (?)", [String(repeating: "x", count: 900)]) } }
        func cutOff(_ copy: CatalogFile) throws {
            for limit in ["cache_size", "cache_spill"] { _ = try db.rows("PRAGMA \(limit)=5") }
            try db.run("BEGIN IMMEDIATE")
            try db.run("UPDATE big SET x = x || 'y'")
            try db.run("UPDATE tc_tracks SET note = 'half'")
            try fm.copyItem(at: made.file.url, to: copy.url)
            try db.run("ROLLBACK")
            let head = try Data(contentsOf: URL(fileURLWithPath: copy.database.path + "-journal")).first
            precondition(head != 0, "The journal must be one SQLite would roll back")
        }
        try cutOff(ours)
        try db.run("UPDATE tc_info SET value='2' WHERE key='format_version'")
        try cutOff(journal)
        try db.run("UPDATE tc_info SET value='1' WHERE key='format_version'")
        try db.run("DROP TABLE big")
        let other = try Database(wal.database)
        _ = try other.rows("PRAGMA journal_mode=WAL")
        try other.run("UPDATE tc_info SET value='2' WHERE key='format_version'")
        let live = try state(wal)
        for (part, data) in live where part != "catalog.sqlite3-shm" { try data.write(to: temp.appendingPathComponent(part)) }
        precondition(live["catalog.sqlite3-wal"]?.isEmpty == false)
    }
    // Closing the connection above settled the WAL. Put it back the way it was found.
    for part in ["catalog.sqlite3", "catalog.sqlite3-wal"] {
        try? fm.removeItem(at: wal.url.appendingPathComponent(part))
        try fm.moveItem(at: temp.appendingPathComponent(part), to: wal.url.appendingPathComponent(part))
    }
    for newer in [journal, wal] {
        let before = try state(newer)
        precondition(before.count == 2)
        for attempt in [{ _ = try newer.read() }, { try newer.save(old: [], new: [Favorite(title: "x")]) }, { _ = try newer.sync() }] as [() throws -> Void] {
            do { try attempt(); preconditionFailure("A newer catalog was used") } catch { precondition(error.localizedDescription.contains("更新"), error.localizedDescription) }
        }
        let after = try state(newer)
        precondition(after == before, "\(newer.name) was changed before it was refused")
    }
    // The same for one of ours is finished as usual.
    let recovered = try ours.read(), left = try fm.contentsOfDirectory(atPath: ours.url.path)
    precondition(recovered.items.map(\.note) == [""] && left == ["catalog.sqlite3"])

    // A protected catalog is shown the way its folder is now, also from another place, and says so when something should be saved.
    let first = try write("disk/BGM/one.mp3", "one")
    let shelf = library("disk/shelf", "disk/BGM")
    await shelf.sync()
    try note("片头", on: first, in: shelf)
    let title = shelf.items.map(\.id)
    try fm.moveItem(at: temp.appendingPathComponent("disk"), to: temp.appendingPathComponent("elsewhere"))
    let second = try write("elsewhere/BGM/two.mp3", "two"), there = temp.appendingPathComponent("elsewhere/BGM/one.mp3")
    for journal in ["DELETE", "WAL"] {
        let file = CatalogFile(url: temp.appendingPathComponent("elsewhere/shelf.tccatalog"))
        do { _ = try Database(file.database).rows("PRAGMA journal_mode=\(journal)") }
        try protect(file, true)
        let before = try state(file), closed = TrackCollection(at: file.url, folder: temp)
        precondition(closed.problem == nil && closed.items.map(\.id) == title, closed.problem ?? journal)
        await closed.sync()
        precondition(closed.scanProblem == nil && closed.items.count == 2, closed.scanProblem ?? journal)
        precondition(closed.items.first { $0.note == "片头" }.flatMap(closed.audio) == there && closed.local[second] != nil)
        do { try closed.add([Favorite(title: "x")]); preconditionFailure("A protected catalog was changed") } catch { precondition(error.localizedDescription.contains("只读")) }
        await closed.sync([.init(file: second)])
        precondition(closed.scanProblem?.contains("只读") == true, "A download that can't be noted must not go unnoticed")
        let after = try state(file)
        precondition(after == before)
        try protect(file, false)
    }
    print("PASS: unfinished newer catalogs stay untouched, protected ones show their folder")

    // Another music folder can have another song of the same name. The same file is recognized, whatever its date.
    let intro = try write("A/intro.mp3", "one song"), other = try write("B/intro.mp3", "another one"), alike = try write("B/alike.mp3", "SAME SIZE")
    let same = try write("A/same.mp3", "same"), copy = try write("B/same.mp3", "same"), near = try write("A/alike.mp3", "same size")
    let gone = try write("A/gone.mp3", "gone"), back = try write("B/gone.mp3", "gone")
    try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: copy.path)
    try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: back.path)
    let songs = library("songs", "A")
    await songs.sync()
    for file in [intro, same, near] { try note(file.lastPathComponent, on: file, in: songs) }
    try songs.remove(songs.items.first { $0.files == [gone] }!.id)
    try songs.file.setFolder(temp.appendingPathComponent("B"))
    songs.load()
    await songs.sync()
    func files(_ note: String) -> [URL]? { songs.items.first { $0.note == note }?.files }
    precondition(files("intro.mp3") == [intro] && files("alike.mp3") == [near] && files("same.mp3") == [copy], "A note moved to another song")
    precondition(songs.items.count == 5 && songs.local[other] != nil && songs.local[alike] != nil && songs.local[back] == nil)
    // Going into a subfolder or out of it leaves the files that are still there alone.
    let outer = try write("N/a.mp3", "outer"), inner = try write("N/sub/a.mp3", "inner"), deep = try write("N/sub/sub/a.mp3", "inner")
    let nested = library("nested", "N")
    await nested.sync()
    for (file, text) in [(outer, "outer"), (inner, "inner"), (deep, "deep")] { try note(text, on: file, in: nested) }
    for folder in ["N/sub", "N"] {
        try nested.file.setFolder(temp.appendingPathComponent(folder))
        nested.load()
        await nested.sync()
        precondition(nested.items.count == 3 && nested.items.allSatisfy { $0.files == [["outer": outer, "inner": inner, "deep": deep][$0.note]!] })
    }
    // A song that already had the file at the new place keeps that one only.
    let here = try write("P/x.mp3", "x"), new = try write("Q/x.mp3", "x")
    let both = library("both", "P")
    await both.sync()
    var linked = both.items[0]
    linked.files = [here, new]
    try both.edit(linked)
    await both.sync()
    try fm.removeItem(at: here)
    try both.file.setFolder(temp.appendingPathComponent("Q"))
    both.load()
    await both.sync()
    let rows = try Database(both.file.database).rows("SELECT canonical_path, exists_on_disk FROM assets")
    precondition(both.items.map(\.files) == [[new]] && rows.count == 1 && rows[0]["exists_on_disk"] as? Int == 1)
    // A song removed during its download leaves another one with the same recording alone.
    let link = URL(string: youtube + "ABC12345678"), away = URL(fileURLWithPath: "/Volumes/\(UUID().uuidString)/away.mp3")
    let claims = library("claims", "C")
    try claims.add([Favorite(title: "Away", recording: link, files: [away])])
    let arrived = try write("C/n/n.mp3", "n")
    _ = try write("C/n/track.json", #"{"audio":"n.mp3","title":"n","url":"https://www.youtube.com/watch?v=ABC12345678"}"#)
    await claims.sync([.init(file: arrived, item: UUID())])
    precondition(claims.items.count == 1 && claims.items[0].files == [away, arrived])
    print("PASS: another music folder, nested folders and doubly linked files keep every note with its song")

    let incremental = library("incremental", "incremental-music")
    let one = try write("incremental-music/one.m4a", "one")
    await incremental.sync()
    let otherFile = try write("incremental-music/unrelated.m4a", "unrelated")
    let next = try write("incremental-music/new.m4a", "two")
    await incremental.sync([.init(file: next)])
    precondition(incremental.local[one] != nil && incremental.local[next] != nil && incremental.local[otherFile] == nil)
    await incremental.sync()
    precondition(incremental.local[otherFile] != nil && incremental.items.count == 3)
    print("PASS: a download indexes just its own file, refresh reconciles external changes")

    // Saving while a scan writes. The scan has to be large enough to overlap.
    for index in 0..<700 { _ = try write("big/s\(index)/s\(index).opus", "x\(index)") }
    let big = library("big", "big")
    try big.add([Favorite(title: "first")])
    var done = false, saved = Set<UUID>()
    let scan = Task { await big.sync(); done = true }
    while !done || saved.count < 20 {
        let song = Favorite(title: "Song \(saved.count)")
        try big.add([song])
        saved.insert(song.id)
        try await Task.sleep(for: .milliseconds(saved.count < 200 ? 4 : 50))
    }
    await scan.value
    let reread = try big.file.read()
    precondition(big.scanProblem == nil && big.items.count == 701 + saved.count && reread.items == big.items)
    let sound = try Database(big.file.database).rows("PRAGMA integrity_check")
    precondition(sound.first?["integrity_check"] as? String == "ok" && saved.isSubset(of: big.items.map(\.id)))
    print("PASS: songs saved during a scan")

    try await checkPlaylists()
    try await checkTags()
}

@MainActor
private func checkPlaylists() async throws {
    let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = temp.appendingPathComponent("BGM", isDirectory: true), place = temp.appendingPathComponent("lists.tccatalog")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temp) }
    for name in ["a", "b", "c"] { try Data(name.utf8).write(to: folder.appendingPathComponent(name + ".mp3")) }
    let library = TrackCollection(at: place, folder: folder)
    await library.sync()
    let wish = try library.add([Favorite(title: "wish")])
    func id(_ title: String) -> UUID { library.items.first { $0.title == title }!.id }
    func rows(_ sql: String) throws -> [Object] { try Database(CatalogFile(url: place).database).rows(sql) }
    func reload() -> [Playlist] { TrackCollection(at: place, folder: folder).playlists }
    func mirrored(_ list: UUID) throws -> [String] {
        try rows("SELECT stem FROM collection_items JOIN assets USING (asset_id) WHERE collection_id='\(list.uuidString)' ORDER BY stem").map { $0["stem"] as! String }
    }

    func same(_ found: [String], _ wanted: [String]) { precondition(found == wanted, "\(found)") }

    // Songs are listed once, in the user's order, whether they are downloaded or not.
    let road = try library.makePlaylist("  Road  ", songs: [id("a"), wish])
    try library.put([id("b"), id("a"), id("b")], in: road)
    precondition(library.playlists[0].name == "Road" && library.playlists[0].songs == [id("a"), wish, id("b")] && reload() == library.playlists)
    try same(mirrored(road), ["a", "b"]) // The songs that have a file.
    try library.move([id("b")], before: id("a"), in: road)
    precondition(library.playlists[0].songs == [id("b"), id("a"), wish])
    try library.move([id("b"), id("a")], before: nil, in: road)
    precondition(library.playlists[0].songs == [wish, id("b"), id("a")])
    try library.move([wish, id("b")], before: wish, in: road)
    precondition(library.playlists[0].songs == [wish, id("b"), id("a")] && reload() == library.playlists, "Dropped where they were")

    // The window's lists.
    library.scope = .playlist(road)
    precondition(library.visible.map(\.title) == ["wish", "b", "a"])
    library.filter = "b"
    precondition(library.visible.map(\.title) == ["b"])
    library.filter = ""
    library.scope = .missing
    precondition(library.visible.map(\.title) == ["wish"])

    // Nothing is done to selected songs that the filter hides.
    library.scope = .playlist(road)
    library.selection = [id("a"), id("b"), wish]
    library.filter = "b"
    precondition(library.chosen == [id("b")])
    library.filter = ""
    precondition(library.chosen == [wish, id("b"), id("a")])
    library.selection = []

    // Another copy of the app has the same catalog open. Each one keeps what the other did.
    let peer = TrackCollection(at: place, folder: folder)
    let theirs = try peer.makePlaylist("Theirs"), mine = try library.makePlaylist("Mine")
    precondition(library.playlists.map(\.name) == ["Road", "Theirs", "Mine"] && reload() == library.playlists)
    try peer.put([id("c")], in: road)
    try library.rename(road, to: "Street")
    try library.put([id("a")], in: theirs)
    precondition(library.playlists.map(\.name) == ["Street", "Theirs", "Mine"] && library.playlists[0].songs == [wish, id("b"), id("a"), id("c")])
    try peer.removePlaylist(theirs)
    try library.rename(road, to: "Road")
    precondition(library.playlists.map(\.id) == [road, mine] && reload() == library.playlists)
    try library.take([id("c")], from: road)
    try library.removePlaylist(mine)
    precondition(reload() == library.playlists && library.playlists.map(\.songs) == [[wish, id("b"), id("a")]])

    // A list has each song of the catalog once. One that comes later finds its place.
    let twice = try library.makePlaylist("Twice", songs: [id("a"), UUID(), id("a"), id("c")])
    try library.put([UUID(), id("c")], in: twice)
    precondition(library.playlists.last?.songs == [id("a"), id("c")] && reload() == library.playlists)
    try library.put([id("b")], in: twice, along: [id("a"), id("b"), id("c")])
    try library.put([wish], in: twice, along: [wish, id("a")])
    precondition(library.playlists.last?.songs == [wish, id("a"), id("b"), id("c")] && reload() == library.playlists)
    // Both copies change the same list before either knows of the other's change. Every change counts.
    let ours = [id("a"), id("b"), id("c")]
    try library.move([wish], before: nil, in: twice)
    let away = TrackCollection(at: place, folder: folder)
    try away.take([id("b")], from: twice)
    try library.take([id("c")], from: twice)
    precondition(library.playlists.last?.songs == [id("a"), wish] && reload() == library.playlists)
    try library.put([id("c")], in: twice)
    try away.move([wish], before: id("a"), in: twice)
    precondition(reload().last?.songs == [wish, id("a"), id("c")])
    precondition(Playlist.merge(ours + [wish], [ours[2], ours[0], ours[1]], from: ours) == [ours[2], wish, ours[0], ours[1]], "Their order, our song behind the one it followed")
    precondition(Playlist.merge([ours[2], ours[1], ours[0]], [ours[0], wish, ours[2]], from: ours) == [ours[2], ours[0], wish], "Our order, without what they took out")
    precondition(Playlist.merge([], ours + [wish], from: ours) == [wish] && Playlist.merge([wish], [], from: []) == [wish])
    try library.removePlaylist(twice)

    // A song that only another copy knows isn't counted here before the next scan, and stays in the list.
    try away.open(place)
    let added = try away.add([Favorite(title: "added")])
    try away.put([added], in: road)
    try library.rename(road, to: "Road 1")
    precondition(library.playlists[0].songs == [wish, id("b"), id("a")])
    try library.rename(road, to: "Road")
    precondition(reload()[0].songs == [wish, id("b"), id("a"), added])
    await library.sync()
    precondition(library.playlists[0].songs.last == added)
    try library.remove(added)

    // Collections that AfterFrame made keep their files, and aren't playlists.
    let foreign = [UUID().uuidString.lowercased(), "col_1"], base = Database.self
    for key in foreign {
        try base.init(CatalogFile(url: place).database).run("INSERT INTO collections (collection_id, name, kind) VALUES (?, 'Foreign', 'manual')", [key])
        try base.init(CatalogFile(url: place).database).run("INSERT INTO collection_items (collection_id, asset_id) SELECT ?, asset_id FROM assets", [key])
    }
    let held = try rows("SELECT * FROM collection_items WHERE collection_id IN ('\(foreign[0])', 'col_1')").count
    try library.rename(road, to: "Way")
    try library.rename(road, to: "Road")
    await library.sync()
    let still = try rows("SELECT * FROM collection_items WHERE collection_id IN ('\(foreign[0])', 'col_1')").count
    precondition(held > 0 && still == held && library.playlists.map(\.name) == ["Road"])
    for key in foreign { for table in ["collection_items", "collections"] { try base.init(CatalogFile(url: place).database).run("DELETE FROM \(table) WHERE collection_id=?", [key]) } }
    // An empty playlist stays one, whatever is put in it there.
    let bare = try library.makePlaylist("Bare")
    try base.init(CatalogFile(url: place).database).run("INSERT INTO collection_items (collection_id, asset_id) SELECT ?, asset_id FROM assets", [bare.uuidString])
    precondition(reload().map(\.name) == ["Road", "Bare"])
    try library.removePlaylist(bare)

    // A note is saved after a pause, and before another catalog is opened. A copy of the catalog has the same songs.
    func note(_ title: String, in url: URL? = nil) -> String? { (try? CatalogFile(url: url ?? place).read())?.items.first { $0.title == title }?.note }
    let copy = place.deletingLastPathComponent().appendingPathComponent("notes copy.tccatalog")
    try fm.copyItem(at: place, to: copy)
    library.write("half", for: id("a"))
    library.write("for the end", for: id("a"))
    library.write(name: "Typed", for: road)
    precondition(note("a") == "")
    try library.open(copy)
    precondition(note("a") == "for the end" && note("a", in: copy) == "" && library.items.allSatisfy(\.note.isEmpty))
    precondition(library.playlists.map(\.name) == ["Road"] && reload().map(\.name) == ["Typed"])
    try library.open(place)
    library.write(name: "Road", for: road)
    library.write(name: nil, for: road)
    try library.saveName()
    precondition(reload().map(\.name) == ["Typed"], "Given up")
    library.write(name: "Road", for: road)
    try library.saveDrafts()
    library.write("one", for: id("a"))
    library.write("two", for: id("b"))
    precondition(note("a") == "" || note("a") == "for the end", "Not yet")
    try await Task.sleep(for: .seconds(1))
    precondition(note("a") == "one" && note("b") == "two")
    library.write("typed and taken back", for: id("b"))
    library.write("two", for: id("b"))
    try library.saveNote()
    precondition(note("b") == "two")
    library.write("quit", for: id("b"))
    try library.saveNote()
    precondition(note("b") == "quit")
    // What can't be saved stays for the next try. It is said once before the user leaves without it.
    func protect(_ on: Bool) throws {
        if !on { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place.path) }
        try fm.setAttributes([.posixPermissions: on ? 0o444 : 0o644], ofItemAtPath: CatalogFile(url: place).database.path)
        if on { try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: place.path) }
    }
    func fails(_ body: () throws -> Void) -> Bool { do { try body(); return false } catch { return true } }
    library.write("stays", for: id("a"))
    library.write("too", for: id("b"))
    try protect(true)
    precondition(fails(library.saveNote) && fails(library.saveNote) && library.note(of: library.items.first { $0.title == "a" }!) == "stays")
    let fresh = place.deletingLastPathComponent().appendingPathComponent("not made.tccatalog")
    precondition(fails { try library.create(at: fresh) } && !fm.fileExists(atPath: fresh.path) && library.file.url == place.canonical)
    try protect(false)
    try library.saveNote()
    precondition(note("a") == "stays" && note("b") == "too")
    library.write("given up", for: id("a"))
    try protect(true)
    do { try library.open(copy); preconditionFailure("Left without a word") } catch { precondition(error is TrackCollection.Unsaved, "\(error)") }
    precondition(library.file.url == place.canonical)
    try library.open(copy, dropping: true)
    precondition(library.file.url == copy.canonical && library.items.allSatisfy { library.note(of: $0) == "" })
    try protect(false)
    try library.open(place)
    precondition(note("a") == "stays" && note("a", in: copy) == "")
    for title in ["a", "b"] { library.write("", for: id(title)) }
    try library.saveNote()

    // Names, removal, and what happens to a song's place when it goes.
    let second = try library.makePlaylist(), third = try library.makePlaylist()
    precondition(library.playlists.map(\.name) == ["Road", "新歌单", "新歌单 2"])
    try library.rename(second, to: "  ")
    try library.rename(third, to: "Rain")
    precondition(library.playlists.map(\.name) == ["Road", "新歌单", "Rain"])
    library.scope = .playlist(second)
    try library.removePlaylist(second)
    precondition(library.scope == .all && reload().map(\.name) == ["Road", "Rain"] && library.items.count == 4)
    try library.put([wish, id("c")], in: third)
    library.selection = [id("a"), wish]
    try library.remove([wish])
    precondition(library.playlists.map(\.songs.count) == [2, 1] && reload() == library.playlists && library.selection == [id("a")])
    precondition(!library.playlists.flatMap(\.songs).contains(wish))
    do {
        try library.put([id("a")], in: second)
        preconditionFailure("The playlist is gone")
    } catch { }

    // A scan keeps them. A file that comes later is added for AfterFrame, one that goes is taken out.
    let late = try library.add([Favorite(title: "late")])
    try library.put([late], in: third)
    try same(mirrored(third), ["c"])
    let file = folder.appendingPathComponent("late.mp3")
    try Data("late".utf8).write(to: file)
    await library.sync([.init(file: file.canonical, item: late)])
    precondition(library.scanProblem == nil && library.playlists[1].songs == [id("c"), late])
    try same(mirrored(third), ["c", "late"])
    try fm.removeItem(at: folder.appendingPathComponent("c.mp3"))
    await library.sync()
    precondition(library.scanProblem == nil && library.playlists[1].songs.count == 2 && reload() == library.playlists)
    try same(mirrored(third), ["late"])
    // Another file of the song is there. That is the one it plays.
    let spare = folder.appendingPathComponent("spare.mp3")
    try Data("spare".utf8).write(to: spare)
    await library.sync([.init(file: spare.canonical, item: id("c"))])
    var both = library.items.first { $0.title == "c" }!
    both.files = [folder.appendingPathComponent("c.mp3").canonical, spare.canonical]
    try library.edit(both)
    precondition(library.audio(both) == spare.canonical)
    try same(mirrored(third), ["late", "spare"])
    var other = library.items.first { $0.id == late }!
    other.files = []
    try library.edit(other)
    let left = try mirrored(third)
    precondition(!left.contains("late"))
    let loose = try rows("PRAGMA foreign_key_check")
    precondition(loose.isEmpty)

    // Catalogs from before there were playlists open as they are, and get the table with the first playlist.
    try Database(CatalogFile(url: place).database).run("DROP TABLE tc_playlist_tracks")
    try Database(CatalogFile(url: place).database).run("DELETE FROM collections")
    let old = TrackCollection(at: place, folder: folder)
    precondition(old.problem == nil && old.playlists.isEmpty && old.items.count == library.items.count)
    await old.sync()
    var noted = old.items[0]
    noted.note = "still works"
    try old.edit(noted)
    let tables = try rows("SELECT 1 FROM sqlite_master WHERE name='tc_playlist_tracks'")
    precondition(old.scanProblem == nil && tables.isEmpty)
    try old.makePlaylist("First", songs: [noted.id])
    precondition(reload().map(\.name) == ["First"] && reload()[0].songs == [noted.id])

    // Two scans are under way when another catalog is opened. What goes wrong with them isn't said about that one.
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
    await library.sync()
    precondition(library.scanProblem != nil)
    let next = place.deletingLastPathComponent().appendingPathComponent("next.tccatalog")
    _ = try CatalogFile.create(at: next, folder: place.deletingLastPathComponent().appendingPathComponent("next"))
    let waiting = [[], [CatalogFile.Claim(file: spare.canonical, item: nil)], []].map { claims in Task { await library.sync(claims) } }
    while !library.syncing { await Task.yield() }
    try library.open(next)
    for scan in waiting { await scan.value }
    await library.sync()
    precondition(library.scanProblem == nil && library.file.url.lastPathComponent == "next.tccatalog" && library.items.isEmpty, "\(library.items.map(\.title))")
    // A picture that comes later is shown after the next scan.
    let album = library.folder.appendingPathComponent("album")
    try fm.createDirectory(at: album, withIntermediateDirectories: true)
    try Data("pictured".utf8).write(to: album.appendingPathComponent("pictured.mp3"))
    await library.sync()
    precondition(library.picture(library.items[0]) == nil)
    try Data("picture".utf8).write(to: album.appendingPathComponent(Engine.picture))
    await library.sync()
    precondition(library.picture(library.items[0])?.lastPathComponent == Engine.picture)
    try fm.removeItem(at: album.appendingPathComponent(Engine.picture))
    await library.sync()
    precondition(library.picture(library.items[0]) == nil)
    print("PASS: playlists keep their order, survive scans and removed songs, reach AfterFrame and older catalogs")
}

@MainActor
func checkTags() async throws {
    let temp = fm.temporaryDirectory.appendingPathComponent("trackcrate-tests-" + UUID().uuidString)
    defer { try? fm.removeItem(at: temp) }
    let folder = temp.appendingPathComponent("BGM"), place = temp.appendingPathComponent("tags.tccatalog")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let library = TrackCollection(at: place, folder: folder)
    func rows(_ sql: String) throws -> [Object] { try Database(CatalogFile(url: place).database).rows(sql) }
    func reload() -> [Favorite] { TrackCollection(at: place, folder: folder).items }
    func names(_ item: Favorite?) -> [String] { item?.tags.map(\.name) ?? [] }
    func tag(_ library: TrackCollection, _ found: [UUID: [String]]) throws { try library.describe(found.mapValues { SongFacts(tags: $0) }, anew: Set(found.keys)) }
    func song(_ title: String) -> Favorite { library.items.first { $0.title == title }! }

    // One language is stored, both are found. Spellings are small letters as in AfterFrame.
    precondition(TagWords.clean(" #Jazz ") == "爵士" && TagWords.clean("R&B") == "节奏布鲁斯" && TagWords.clean("City  Pop") == "城市流行" && TagWords.clean("Shoegaze") == "shoegaze")
    precondition([" ", "#", "！", "https://a.example", String(repeating: "长", count: 25)].allSatisfy { TagWords.clean($0) == nil })
    let twice = Dictionary(grouping: TagWords.concepts.flatMap { [$0.name, $0.other] }, by: { $0 }).filter { $0.value.count > 1 }
    precondition(twice.isEmpty && TagWords.concepts.allSatisfy { $0.name == TagWords.key($0.name) && $0.other == TagWords.key($0.other) }, "\(twice.keys)")

    // Songs with and without a file.
    let file = folder.appendingPathComponent("rain.mp3")
    try Data("rain".utf8).write(to: file)
    await library.sync()
    let rain = song("rain").id, wish = try library.add([Favorite(title: "wish", artist: "Iris")])
    try tag(library, [rain: ["Jazz", "爵士", "calm", "rain", "Shoegaze", ""], wish: [], UUID(): ["流行"]])
    precondition(names(song("rain")) == ["爵士", "宁静", "shoegaze"] && song("rain").tagged && song("wish").tagged && names(song("wish")).isEmpty)
    precondition(reload() == library.items)
    for word in ["jazz", "爵士", "JAZZ calm", "shoegaze"] { precondition(library.search(word).map(\.id) == [rain], word) }
    precondition(library.tagsInUse.count == 3 && library.search("流行").isEmpty)

    // The user's own stay when the agent looks again. What it doesn't know leaves the song as it is.
    var edited = song("rain")
    edited.add(tag: "Calm")
    edited.add(tag: "巡演")
    edited.tags.removeAll { $0.name == "shoegaze" }
    try library.edit(edited, from: song("rain"))
    precondition(song("rain").tags == [SongTag(name: "爵士"), SongTag(name: "宁静", source: .user), SongTag(name: "巡演", source: .user)])
    try tag(library, [rain: ["宁静", "钢琴"]])
    precondition(song("rain").tags == [SongTag(name: "宁静", source: .user), SongTag(name: "巡演", source: .user), SongTag(name: "钢琴")])
    try tag(library, [rain: []])
    precondition(names(song("rain")) == ["宁静", "巡演", "钢琴"] && reload() == library.items)

    // Who plays it is filled in where nobody is named. Songs with tags keep them unless they are asked about anew.
    try library.describe([rain: SongFacts(tags: ["摇滚"], artist: " Iris\n &  Leo "), wish: SongFacts(tags: [], artist: "Someone Else")])
    precondition(names(song("rain")) == ["宁静", "巡演", "钢琴"] && song("rain").artist == "Iris & Leo" && song("rain").credited && song("wish").artist == "Iris")
    for name in ["未知", "Unknown Artist", "https://a.example", String(repeating: "x", count: 81)] {
        var nobody = Favorite(title: "x")
        nobody.credit(name)
        precondition(nobody.artist.isEmpty && nobody.credited, name)
    }
    precondition(reload() == library.items && library.search("leo").map(\.id) == [rain] && TagWords.clean("Ballad") == "抒情")

    // What AfterFrame reads: tags of the file, their groups, and the other spelling.
    func mirrored(_ expected: Set<String>, line: UInt = #line) throws {
        let found = Set(
        try rows("SELECT a.tag || ':' || a.source AS t FROM asset_tags a JOIN asset_files f USING (asset_id) ").map { $0["t"] as! String })
        precondition(found == expected, "\(found)", line: line)
    }
    try mirrored(["宁静:user", "巡演:user", "钢琴:ai"])
    let groups = try rows("SELECT g.group_id AS g, t.tag AS t FROM tags t LEFT JOIN tag_groups g USING (group_id)")
    precondition(groups.contains { $0["t"] as? String == "宁静" && $0["g"] as? String == "mood" } && groups.contains { $0["t"] as? String == "巡演" && $0["g"] as? String == nil })
    let alias = try rows("SELECT tag FROM tag_aliases WHERE alias='calm'"), builtin = try rows("SELECT group_id FROM tag_groups WHERE kind='builtin'")
    precondition(alias.first?["tag"] as? String == "宁静" && builtin.count == 13)

    // A song gets its file later, another one goes, and two become one.
    try tag(library, [wish: ["流行", "女声"]])
    let late = folder.appendingPathComponent("late.mp3")
    try Data("late".utf8).write(to: late)
    await library.sync([.init(file: late.canonical, item: wish)])
    precondition(library.scanProblem == nil)
    try mirrored(["宁静:user", "巡演:user", "钢琴:ai", "流行:ai", "女声:ai"])
    let listed = try library.makePlaylist("Rain", songs: [rain, wish])
    try library.remove([rain])
    try mirrored(["流行:ai", "女声:ai"])
    precondition(library.playlists.first { $0.id == listed }?.songs == [wish])
    let kept = try rows("SELECT DISTINCT track_id FROM tc_track_tags"), broken = try rows("PRAGMA foreign_key_check")
    precondition(kept.count == 1 && broken.isEmpty)
    var one = Favorite(title: "one", tags: [SongTag(name: "流行"), SongTag(name: "夜晚", source: .user)])
    one.absorb(song("wish"))
    precondition(names(one) == ["流行", "夜晚", "女声"] && one.tagged)

    // Catalogs from before there were tags open as they are, and get the tables with the first tag.
    let db = CatalogFile(url: place).database
    for table in ["tag_aliases", "tags", "tag_groups", "tag_groups_deleted", "tc_track_tags", "tc_tag_runs"] { try Database(db).run("DROP TABLE \(table)") }
    let old = TrackCollection(at: place, folder: folder)
    precondition(old.problem == nil && old.items.count == 1 && old.items[0].tags.isEmpty && !old.items[0].tagged)
    var noted = old.items[0]
    noted.note = "still works"
    try old.edit(noted)
    await old.sync()
    let before = try rows("SELECT 1 FROM sqlite_master WHERE name='tc_track_tags'")
    precondition(old.scanProblem == nil && before.isEmpty)
    try tag(old, [wish: ["Rock"]])
    precondition(names(reload().first) == ["摇滚"])
    try mirrored(["摇滚:ai"])

    // Tags from before artists were asked for are kept, and the songs count as not asked.
    try Database(db).run("ALTER TABLE tc_tag_runs DROP COLUMN artist")
    let earlier = TrackCollection(at: place, folder: folder)
    precondition(earlier.items[0].tagged && !earlier.items[0].credited && names(earlier.items[0]) == ["摇滚"])
    try earlier.describe([wish: SongFacts(tags: ["爵士"], artist: "Leo")])
    precondition(reload()[0].credited && reload()[0].tagged && names(reload()[0]) == ["摇滚"])
    print("PASS: tags in two languages, the user's own kept, mirrored for AfterFrame, added to older catalogs")
}
