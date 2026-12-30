import Foundation
import SQLite3

/// The few SQLite calls the catalog needs. A connection lives for one read or one write, so
/// the package on disk is complete between them and another app can copy it at any time.
final class Database {
    private var handle: OpaquePointer?
    private var statements = [String: OpaquePointer]()

    /// Not SQLITE_OPEN_READONLY for reading: next to such a connection, a write elsewhere in the app fails.
    init(_ file: URL, create: Bool = false) throws {
        let flags = SQLITE_OPEN_READWRITE | (create ? SQLITE_OPEN_CREATE : 0)
        guard sqlite3_open_v2(file.path, &handle, flags, nil) == SQLITE_OK else {
            let failure = problem
            sqlite3_close(handle)
            handle = nil
            throw failure
        }
        sqlite3_busy_timeout(handle, 3000)
        // The SQLite of macOS would leave its WAL files behind.
        var keep: Int32 = 0
        sqlite3_file_control(handle, "main", SQLITE_FCNTL_PERSIST_WAL, &keep)
    }

    deinit {
        statements.values.forEach { sqlite3_finalize($0) }
        sqlite3_close(handle)
    }

    func prepareToWrite() throws {
        // A rollback journal, never WAL: readers treat a leftover -wal file as a busy catalog.
        _ = try rows("PRAGMA journal_mode=DELETE")
        try run("PRAGMA foreign_keys=ON")
    }

    static let readOnly = Failure(L("这个曲库是只读的，改动没有保存"))

    private var problem: Failure {
        if sqlite3_errcode(handle) == SQLITE_READONLY { return Self.readOnly }
        return Failure(L("曲库 · ") + (handle.map { String(cString: sqlite3_errmsg($0)) } ?? L("无法打开")))
    }

    func run(_ sql: String, _ values: [Any?] = []) throws { _ = try rows(sql, values) }

    func rows(_ sql: String, _ values: [Any?] = []) throws -> [Object] {
        // A scan runs the same few statements for every file.
        var statement = statements[sql]
        if statement == nil {
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw problem }
            statements[sql] = statement
        }
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let slot = Int32(index + 1)
            switch value {
            case nil: sqlite3_bind_null(statement, slot)
            case let number as Int: sqlite3_bind_int64(statement, slot, Int64(number))
            case let number as Double: sqlite3_bind_double(statement, slot, number)
            case let text as String: sqlite3_bind_text(statement, slot, text, -1, copy)
            default: throw Failure(L("曲库不支持这种数据"))
            }
        }
        var result = [Object]()
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return result }
            guard step == SQLITE_ROW else { throw problem }
            var row = Object()
            for column in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, column))
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: row[name] = Int(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT: row[name] = sqlite3_column_double(statement, column)
                case SQLITE_TEXT: row[name] = sqlite3_column_text(statement, column).map { String(cString: $0) }
                default: break
                }
            }
            result.append(row)
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try run("COMMIT")
            return result
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }
}

/// A `.tccatalog` package: `catalog.sqlite3` indexes the songs, the audio stays in its own folder.
///
/// Files are described in the tables AfterFrame's `.afcatalog` uses, with the same names, columns,
/// asset IDs and fingerprints (its schema v17), so AfterFrame can read a catalog without
/// conversion. What only TrackCrate knows is in `tc_` tables. See docs/tccatalog-format.zh-CN.md.
struct CatalogFile: Equatable, Sendable {
    static let pathExtension = "tccatalog"
    private static let formatVersion = 1
    let url: URL
    /// The folder of a throwaway copy of the database, see `onCopy`.
    private var copy: URL?

    /// A URL made from a path looks different before and after its folder exists. This one stays the same.
    init(url: URL) { self.url = URL(fileURLWithPath: url.path, isDirectory: true) }

    var name: String { url.deletingPathExtension().lastPathComponent }
    var database: URL { (copy ?? url).appendingPathComponent("catalog.sqlite3") }
    var exists: Bool { fm.fileExists(atPath: database.path) }
    var isWritable: Bool { fm.isWritableFile(atPath: database.path) && fm.isWritableFile(atPath: (copy ?? url).path) }

    struct Contents: Sendable {
        var folder: URL
        var items: [Favorite] = []
        var local: [URL: LocalTrack] = [:]
        var playlists: [Playlist] = []
    }

    /// Something the user did to a file, which a scan of the folder can't know.
    struct Claim: Sendable {
        let file: URL
        var item: UUID?
        var origin: Discovery?
    }

    // MARK: Create and open

    static func create(at url: URL, folder: URL) throws -> CatalogFile {
        let file = CatalogFile(url: url), place = file.url.deletingLastPathComponent()
        // Filled out of sight and moved into place, so there is never half a catalog.
        let draft = CatalogFile(url: place.appendingPathComponent("." + UUID().uuidString))
        try fm.createDirectory(at: draft.url, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: draft.url) }
        do {
            let db = try Database(draft.database, create: true)
            try db.transaction {
                for statement in schema { try db.run(statement) }
                try prepareTags(db)
                try db.run("INSERT INTO catalog_info (catalog_id, catalog_path, schema_version) VALUES (1, '', 17)")
                try file.set("format_version", String(formatVersion), db)
                try file.set("catalog_uuid", UUID().uuidString.lowercased(), db)
                try file.set("music_folder", file.stored(folder), db)
            }
        }
        // Only an empty folder gives way. A package without a database may still be on its way from iCloud.
        rmdir(file.url.path)
        guard !fm.fileExists(atPath: file.url.path) else { throw Failure(L("这里已有同名曲库，请换个名称或直接打开它")) }
        try fm.moveItem(at: draft.url, to: file.url)
        return file
    }

    /// One connection at a time within the app. Copying the files closes them, and with that this
    /// process would lose the locks another connection holds.
    private static let turn = NSRecursiveLock()

    /// The version is checked before anything could change, so a newer catalog stays as it is.
    private func use<T>(writing: Bool = false, _ body: (Database) throws -> T) throws -> T {
        try Self.turn.withLock {
            guard exists else { throw Failure(L("找不到曲库「\(name)」，它可能在未连接的磁盘上，或已被移动")) }
            if copy == nil {
                guard isWritable else {
                    if writing { throw Database.readOnly }
                    return try onCopy { try $0.use(body) }
                }
                // Opening it would finish a write that was cut off, or one another program left in its WAL.
                if ["-journal", "-wal"].contains(where: { fm.fileExists(atPath: database.path + $0) }) {
                    try onCopy { try $0.use { _ in } }
                }
            }
            let db = try Database(database)
            guard let number = try info("format_version", db).flatMap(Int.init), number > 0 else { throw Failure(L("这不是 TrackCrate 曲库")) }
            guard number <= Self.formatVersion else { throw Failure(L("这个曲库由更新版本的 TrackCrate 创建，请先更新应用")) }
            if writing { try db.prepareToWrite() }
            return try body(db)
        }
    }

    /// Work on a copy of the database, for a catalog that can't be written or mustn't be touched yet.
    private func onCopy<T>(_ body: (CatalogFile) throws -> T) throws -> T {
        var other = self
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        other.copy = folder
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        try Self.turn.withLock {
            // Written anew instead of copied, so the copy isn't protected as well.
            for part in ["", "-journal", "-wal"] where part.isEmpty || fm.fileExists(atPath: database.path + part) {
                try Data(contentsOf: URL(fileURLWithPath: database.path + part))
                    .write(to: URL(fileURLWithPath: other.database.path + part))
            }
        }
        return try body(other)
    }

    private func info(_ key: String, _ db: Database) throws -> String? {
        try db.rows("SELECT value FROM tc_info WHERE key=?", [key]).first?["value"] as? String
    }

    private func set(_ key: String, _ value: String, _ db: Database) throws {
        try db.run("INSERT INTO tc_info (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [key, value])
    }

    /// A folder beside the package is stored relative to it, so both can move to another disk together.
    private func stored(_ folder: URL) -> String {
        let parent = url.deletingLastPathComponent().diskPath + "/", path = folder.diskPath
        return path.hasPrefix(parent) ? String(path.dropFirst(parent.count)) : path
    }

    private func folder(_ db: Database) throws -> URL {
        guard let path = try info("music_folder", db), !path.isEmpty else { throw Failure(L("曲库没有记录音乐文件夹")) }
        let folder = path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true)
            : url.deletingLastPathComponent().appendingPathComponent(path, isDirectory: true)
        return folder.canonical
    }

    func setFolder(_ folder: URL) throws {
        try use(writing: true) { try set("music_folder", stored(folder), $0) }
    }

    /// Songs are listed by absolute path. When the music folder is somewhere else than last time, moved or
    /// copied together with the package, everything known about a file goes with it.
    private func relocate() throws {
        try use(writing: true) { db in
            let root = try folder(db).diskPath, last = try info("music_root", db)
            guard last != root, fm.fileExists(atPath: root) else { return }
            try db.transaction {
                if let last { try carry(from: last, to: root, db) }
                try set("music_root", root, db)
            }
        }
    }

    private func carry(from last: String, to root: String, _ db: Database) throws {
        /// Where a file would be now, nil for one that is still in its place.
        func moved(_ path: String?) -> (from: String, to: URL, stamp: FileStamp)? {
            guard let path, path.hasPrefix(last + "/"), !path.hasPrefix(root + "/") || !fm.fileExists(atPath: path) else { return nil }
            let file = URL(fileURLWithPath: root + path.dropFirst(last.count))
            return FileStamp(file).map { (path, file, $0) }
        }
        for row in try db.rows("SELECT canonical_path, fingerprint, file_size, modified_time FROM assets WHERE asset_type='audio'") {
            // Another folder can have another song of the same name.
            guard let (path, file, stamp) = moved(row["canonical_path"] as? String), stamp.size == row["file_size"] as? Int,
                  stamp.text == row["modified_time"] as? String
                    || (try? LocalTrack.fingerprint(file)) == row["fingerprint"] as? String else { continue }
            let known = !(try db.rows("SELECT 1 FROM asset_files WHERE path=?", [file.path]).isEmpty)
            // The catalog has both files, and both are there.
            if known && fm.fileExists(atPath: path) { continue }
            try db.run("UPDATE OR IGNORE tc_track_files SET path=? WHERE path=?", [file.path, path])
            try db.run("DELETE FROM tc_track_files WHERE path=?", [path])
            if known { try drop(path, db) } else { try rename(path, to: file.path, db) }
        }
        for row in try db.rows("SELECT path, file_size FROM deleted_files") {
            guard let (path, file, stamp) = moved(row["path"] as? String), stamp.size == row["file_size"] as? Int,
                  try db.rows("SELECT 1 FROM tc_track_files WHERE path=?", [file.path]).isEmpty else { continue }
            // Some disks keep a rounded time.
            try db.run("UPDATE OR REPLACE deleted_files SET path=?, mtime=? WHERE path=?", [file.path, stamp.modified, path])
        }
    }

    private func rename(_ path: String, to other: String, _ db: Database) throws {
        for (table, column) in [("assets", "canonical_path"), ("asset_files", "path"), ("image_lookup_registry", "image_path")] {
            try db.run("UPDATE \(table) SET \(column)=? WHERE \(column)=?", [other, path])
        }
    }

    // MARK: Songs

    func read() throws -> Contents {
        // Understanding the rows takes longer than getting them, and a save would wait for it.
        let (folder, songs, assets, playlists) = try use { db in
            (try self.folder(db), try self.songs(db),
             try db.rows("SELECT canonical_path, metadata_json FROM assets WHERE asset_type='audio' AND exists_on_disk=1"),
             try self.playlists(db))
        }
        let tracks = assets.compactMap { row in
            (row["canonical_path"] as? String).flatMap { LocalTrack(path: $0, metadata: row["metadata_json"] as? String ?? "") }
        }
        return Contents(folder: folder, items: items(songs), local: Dictionary(tracks.map { ($0.file, $0) }, uniquingKeysWith: { $1 }),
                        playlists: playlists)
    }

    private typealias Songs = (rows: [Object], files: [Object], tags: [Object], tagged: [Object])

    private func songs(_ db: Database) throws -> Songs {
        let hasTags = try Self.hasTags(db)
        return (try db.rows("SELECT * FROM tc_tracks ORDER BY sort_order DESC"),
                try db.rows("SELECT track_id, path FROM tc_track_files ORDER BY rowid"),
                hasTags ? try db.rows("SELECT track_id, tag, source FROM tc_track_tags ORDER BY rowid") : [],
                hasTags ? try db.rows("SELECT * FROM tc_tag_runs") : [])
    }

    private func items(_ songs: Songs, knownPaths: [String: URL] = [:]) -> [Favorite] {
        var files = [String: [URL]](), tags = [String: [SongTag]]()
        for row in songs.tags {
            guard let id = row["track_id"] as? String, let tag = row["tag"] as? String else { continue }
            tags[id, default: []].append(SongTag(name: tag, source: row["source"] as? String == "user" ? .user : .ai))
        }
        let runs = Dictionary(songs.tagged.compactMap { row in (row["track_id"] as? String).map { ($0, row["artist"] as? Int == 1) } }, uniquingKeysWith: { first, _ in first })
        for row in songs.files {
            guard let id = row["track_id"] as? String, let path = row["path"] as? String else { continue }
            files[id, default: []].append(knownPaths[path] ?? URL(fileURLWithPath: path).canonical)
        }
        return songs.rows.compactMap { row in
            guard let key = row["track_id"] as? String, let id = UUID(uuidString: key) else { return nil }
            func text(_ name: String) -> String { row[name] as? String ?? "" }
            // Links end up in the browser, so a catalog from elsewhere can't bring in other schemes.
            let sources = (try? JSONDecoder().decode([Discovery].self, from: Data(text("sources_json").utf8))) ?? []
            return Favorite(id: id, title: text("title"), artist: text("artist"), album: text("album"), note: text("note"),
                            recording: URL(string: text("recording_url")).flatMap { Discovery.webURL($0) ? $0 : nil },
                            sources: sources.filter { $0.link.map(Discovery.webURL) ?? true }, files: files[key],
                            tags: tags[key] ?? [], tagged: runs[key] != nil, credited: runs[key] == true, created: Date(timeIntervalSince1970: row["created"] as? Double ?? 0))
        }
    }

    // MARK: Playlists

    /// Catalogs from before there were playlists don't have this table. It is added with the first one.
    private static let playlistTable = """
        CREATE TABLE IF NOT EXISTS tc_playlist_tracks (
            collection_id TEXT NOT NULL REFERENCES collections(collection_id) ON DELETE CASCADE,
            track_id TEXT NOT NULL REFERENCES tc_tracks(track_id) ON DELETE CASCADE,
            position INTEGER NOT NULL,
            PRIMARY KEY (collection_id, track_id)
        )
        """

    private func hasPlaylists(_ db: Database) throws -> Bool {
        try !db.rows("SELECT 1 FROM sqlite_master WHERE type='table' AND name='tc_playlist_tracks'").isEmpty
    }

    private func playlists(_ db: Database) throws -> [Playlist] {
        guard try hasPlaylists(db) else { return [] }
        let songs = Dictionary(grouping: try db.rows("SELECT collection_id, track_id FROM tc_playlist_tracks ORDER BY position, rowid")) {
            $0["collection_id"] as? String ?? ""
        }
        return try db.rows("SELECT collection_id, name FROM collections WHERE kind='manual' ORDER BY sort_order, rowid").compactMap { row in
            // Only ours are named like this. AfterFrame's stay as they are.
            guard let key = row["collection_id"] as? String, let id = UUID(uuidString: key), id.uuidString == key else { return nil }
            return Playlist(id: id, name: row["name"] as? String ?? "",
                            songs: (songs[key] ?? []).compactMap { ($0["track_id"] as? String).flatMap(UUID.init) })
        }
    }

    /// Write what changed between two versions of the playlists. Another copy of the app may have changed others,
    /// so what the catalog holds afterwards is returned.
    func save(old: [Playlist], new: [Playlist]) throws -> [Playlist] {
        try use(writing: true) { db in try db.transaction {
            try db.run(Self.playlistTable)
            let before = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) }), kept = Set(new.map(\.id))
            let saved = Dictionary(uniqueKeysWithValues: try playlists(db).map { ($0.id, $0) })
            for list in old where !kept.contains(list.id) {
                try db.run("DELETE FROM collections WHERE collection_id=?", [list.id.uuidString])
            }
            for list in new where before[list.id] != list {
                let key = list.id.uuidString
                try db.run("""
                    INSERT INTO collections (collection_id, name, kind, sort_order)
                    VALUES (?, ?, 'manual', (SELECT COALESCE(MAX(sort_order), -1) + 1 FROM collections))
                    ON CONFLICT(collection_id) DO NOTHING
                    """, [key, list.name])
                if before[list.id]?.name != list.name {
                    try db.run("UPDATE collections SET name=?, updated_at=CURRENT_TIMESTAMP WHERE collection_id=? AND name<>?", [list.name, key, list.name])
                }
                let theirs = saved[list.id]?.songs
                let songs = theirs.map { Playlist.merge(list.songs, $0, from: before[list.id]?.songs ?? []) } ?? list.songs
                guard theirs != songs else { continue }
                try db.run("DELETE FROM tc_playlist_tracks WHERE collection_id=?", [key])
                try db.run("DELETE FROM collection_items WHERE collection_id=?", [key])
                for (position, song) in songs.enumerated() {
                    // A song may have been removed by another copy of the app.
                    try db.run("""
                        INSERT OR IGNORE INTO tc_playlist_tracks (collection_id, track_id, position)
                        SELECT ?, track_id, ? FROM tc_tracks WHERE track_id=?
                        """, [key, position, song.uuidString])
                }
            }
            try fillCollections(db)
            return try playlists(db)
        } }
    }

    /// AfterFrame's collections hold files. They get the file each song of a playlist plays: its first one that is there.
    private func fillCollections(_ db: Database) throws {
        guard try hasPlaylists(db) else { return }
        let wanted = """
            SELECT p.collection_id, f.asset_id FROM tc_playlist_tracks p
            JOIN tc_track_files t ON t.rowid = (
                SELECT MIN(own.rowid) FROM tc_track_files own JOIN asset_files USING (path) JOIN assets USING (asset_id)
                WHERE own.track_id=p.track_id AND exists_on_disk=1)
            JOIN asset_files f ON f.path=t.path
            """
        try db.run("""
            DELETE FROM collection_items WHERE collection_id IN (SELECT collection_id FROM tc_playlist_tracks)
                AND (collection_id, asset_id) NOT IN (\(wanted))
            """)
        try db.run("INSERT OR IGNORE INTO collection_items (collection_id, asset_id) \(wanted)")
    }

    /// Write what changed between two versions of the list and leave every other row alone.
    func save(old: [Favorite], new: [Favorite]) throws {
        try use(writing: true) { db in
            try db.transaction { if try write(old: old, new: new, db) { try fill(db) } }
        }
    }

    // MARK: Tags

    private static func hasTags(_ db: Database) throws -> Bool {
        try !db.rows("SELECT 1 FROM sqlite_master WHERE type='table' AND name='tc_track_tags'").isEmpty
    }

    /// Catalogs from before there were tags get the tables with the first ones.
    private static func prepareTags(_ db: Database) throws {
        for statement in tagTables { try db.run(statement) }
        if try !db.rows("PRAGMA table_info(tc_tag_runs)").contains(where: { $0["name"] as? String == "artist" }) {
            try db.run("ALTER TABLE tc_tag_runs ADD COLUMN artist INTEGER NOT NULL DEFAULT 0")
        }
        for (order, group) in tagGroups.enumerated() {
            try db.run("""
                INSERT OR IGNORE INTO tag_groups (group_id, name, kind, sort_order, ai_fill)
                SELECT ?, ?, 'builtin', ?, ? WHERE ? NOT IN (SELECT group_id FROM tag_groups_deleted)
                """, [group.id, group.name, order, group.id == "workflow" ? 0 : 1, group.id])
        }
    }

    private func writeTags(of item: Favorite, _ db: Database) throws {
        let key = item.id.uuidString
        let since = Dictionary(try db.rows("SELECT tag, created_at FROM tc_track_tags WHERE track_id=?", [key]).compactMap { row in
            (row["tag"] as? String).flatMap { tag in (row["created_at"] as? String).map { (tag, $0) } }
        }, uniquingKeysWith: { first, _ in first })
        try db.run("DELETE FROM tc_track_tags WHERE track_id=?", [key])
        for tag in item.tags {
            try db.run("""
                INSERT OR IGNORE INTO tc_track_tags (track_id, tag, source, created_at) VALUES (?, ?, ?, COALESCE(?, CURRENT_TIMESTAMP))
                """, [key, tag.name, tag.source.rawValue, since[tag.name]])
            let concept = TagWords.concept(tag.name)
            try db.run("INSERT OR IGNORE INTO tags (tag, group_id) VALUES (?, (SELECT group_id FROM tag_groups WHERE group_id=?))", [tag.name, concept?.group])
            if let other = concept?.other { try db.run("INSERT OR IGNORE INTO tag_aliases (alias, tag) VALUES (?, ?)", [TagWords.key(other), tag.name]) }
        }
        guard item.tagged else { return try db.run("DELETE FROM tc_tag_runs WHERE track_id=?", [key]) }
        try db.run("INSERT INTO tc_tag_runs (track_id, artist) VALUES (?, ?) ON CONFLICT(track_id) DO UPDATE SET artist=excluded.artist", [key, item.credited ? 1 : 0])
    }

    /// AfterFrame's tags belong to files. Each file of a song gets the song's, beside those that are written in the file.
    private func fillTags(_ db: Database) throws {
        guard try Self.hasTags(db) else { return }
        let from = "FROM tc_track_tags t JOIN tc_track_files own ON own.track_id=t.track_id JOIN asset_files f ON f.path=own.path"
        try db.run("DELETE FROM asset_tags WHERE source<>'file' AND (asset_id, tag) NOT IN (SELECT f.asset_id, t.tag \(from))")
        // Two songs may share a file. MAX prefers "user" to "ai".
        try db.run("""
            INSERT INTO asset_tags (asset_id, tag, source, created_at)
            SELECT f.asset_id, t.tag, MAX(t.source), MIN(t.created_at) \(from) WHERE true GROUP BY f.asset_id, t.tag
            ON CONFLICT(asset_id, tag) DO UPDATE SET source=excluded.source WHERE source<>'file' AND source<>excluded.source
            """)
        try db.run("INSERT OR IGNORE INTO tags (tag) SELECT DISTINCT LOWER(tag) FROM asset_tags WHERE LOWER(tag) NOT IN (SELECT alias FROM tag_aliases)")
    }

    /// What AfterFrame reads follows from our own tables.
    private func fill(_ db: Database) throws {
        try fillCollections(db)
        try fillTags(db)
    }

    /// Whether songs, their files or tags changed, not only what else is written about them.
    @discardableResult
    private func write(old: [Favorite], new: [Favorite], _ db: Database) throws -> Bool {
        let before = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let kept = Set(new.map(\.id))
        var removed = [String](), unlinked = [String](), moved = old.contains { !kept.contains($0.id) }
        func paths(_ key: String) throws -> [String] {
            try db.rows("SELECT path FROM tc_track_files WHERE track_id=?", [key]).compactMap { $0["path"] as? String }
        }
        for item in old where !kept.contains(item.id) {
            removed += try paths(item.id.uuidString)
            if try hasPlaylists(db) {
                // What is left in them is filled in again below.
                try db.run("DELETE FROM collection_items WHERE collection_id IN (SELECT collection_id FROM tc_playlist_tracks WHERE track_id=?)", [item.id.uuidString])
            }
            try db.run("DELETE FROM tc_tracks WHERE track_id=?", [item.id.uuidString])
        }
        func retagged(_ item: Favorite) -> Bool {
            guard let old = before[item.id] else { return !item.tags.isEmpty || item.tagged }
            return old.tags != item.tags || old.tagged != item.tagged || old.credited != item.credited
        }
        if new.contains(where: retagged) { try Self.prepareTags(db) }
        var order = try db.rows("SELECT MAX(sort_order) AS top FROM tc_tracks").first?["top"] as? Int ?? 0
        for item in new.reversed() where before[item.id] != item {
            let key = item.id.uuidString
            order += 1
            let sources = String(decoding: try JSONEncoder().encode(item.sources), as: UTF8.self)
            try db.run("""
                INSERT INTO tc_tracks (track_id, title, artist, album, note, recording_url, sources_json, sort_order, created)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(track_id) DO UPDATE SET title=excluded.title, artist=excluded.artist, album=excluded.album,
                    note=excluded.note, recording_url=excluded.recording_url, sources_json=excluded.sources_json
                """, [key, item.title, item.artist, item.album, item.note, item.recording?.absoluteString, sources, order,
                      item.created.timeIntervalSince1970])
            if retagged(item) {
                try writeTags(of: item, db)
                moved = true
            }
            guard before[item.id]?.files != item.files else { continue }
            moved = true
            unlinked += try paths(key)
            try db.run("DELETE FROM tc_track_files WHERE track_id=?", [key])
            for path in (item.files ?? []).map(\.diskPath) {
                try db.run("INSERT OR IGNORE INTO tc_track_files (track_id, path) VALUES (?, ?)", [key, path])
                try db.run("DELETE FROM deleted_files WHERE path=?", [path])
            }
        }
        // A file may belong to another song too, or have moved to the one this was merged into.
        for path in Set(removed + unlinked) where try db.rows("SELECT 1 FROM tc_track_files WHERE path=?", [path]).isEmpty {
            // A removed song stays removed: its file is still in the folder the next scan reads.
            if removed.contains(path), let stamp = FileStamp(URL(fileURLWithPath: path)) {
                try db.run("INSERT OR REPLACE INTO deleted_files (path, file_size, mtime) VALUES (?, ?, ?)",
                           [path, stamp.size, stamp.modified])
            }
            try drop(path, db)
        }
        return moved
    }

    private func drop(_ path: String, _ db: Database) throws {
        for row in try db.rows("SELECT asset_id FROM asset_files WHERE path=?", [path]) {
            let id = row["asset_id"] as? String
            try db.run("DELETE FROM image_lookup_registry WHERE image_asset_id=?", [id])
            try db.run("DELETE FROM collection_items WHERE asset_id=?", [id])
            try db.run("DELETE FROM asset_files WHERE asset_id=?", [id])
            try db.run("DELETE FROM assets WHERE asset_id=?", [id])
        }
    }

    // MARK: Folder

    /// The downloader already knows the exact files that changed. Keep the
    /// current snapshot of everything else until the next full reconciliation.
    /// Read the current song rows inside the write transaction so edits win.
    func indexDownloads(_ claims: [Claim], known: [URL: LocalTrack]) throws -> Contents {
        let assets = try claims.map { claim in
            guard let track = LocalTrack.read(claim.file, known: known) else { throw CocoaError(.fileReadNoSuchFile) }
            return try Asset(track)
        }
        let paths = Dictionary(known.keys.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        return try use(writing: true) { db in try db.transaction {
            let old = items(try songs(db), knownPaths: paths)
            var updated = old, local = known
            for (asset, claim) in zip(assets, claims) {
                try db.run("DELETE FROM deleted_files WHERE path=?", [asset.path])
                try index(asset, db)
                let track = asset.track
                local[track.file] = track
                Self.adopt([track], [track.file: claim], present: local, into: &updated)
            }
            try write(old: old, new: updated, db)
            try fill(db)
            return Contents(folder: try folder(db), items: updated, local: local, playlists: try playlists(db))
        } }
    }

    /// Bring the catalog up to date with its music folder. Reading tags takes a while and happens
    /// before the write lock, so saving a song meanwhile doesn't wait for it.
    func sync(claims: [Claim] = []) throws -> Contents {
        // Nothing can be saved there, but the songs are shown the way the folder is now.
        if !claims.isEmpty { return try indexDownloads(claims, known: read().local) }
        if copy == nil, exists, !isWritable { return try onCopy { try $0.sync() } }
        try relocate()
        let start = try read()
        let linked = start.items.flatMap { $0.files ?? [] }
        var found = try LocalTrack.scan(start.folder, also: linked, known: start.local)
        var fresh = [Asset]()
        for track in found.values.filter({ start.local[$0.file] != $0 }).sorted(by: { $0.stamp.modified < $1.stamp.modified }) {
            // One file that can't be read doesn't keep the others out.
            if let asset = try? Asset(track) { fresh.append(asset) } else { found[track.file] = nil }
        }
        return try use(writing: true) { db in try db.transaction {
            let old = items(try songs(db))
            var items = old
            var local = found
            for row in try db.rows("SELECT * FROM deleted_files") {
                guard let path = row["path"] as? String else { continue }
                let file = URL(fileURLWithPath: path).canonical
                // The same bytes at the same path. A replaced file is a new song.
                if let stamp = local[file]?.stamp, stamp.size == row["file_size"] as? Int, stamp.modified == row["mtime"] as? Double {
                    local[file] = nil
                }
            }
            var gone = [String: [String]]()
            for row in try db.rows("SELECT asset_id, canonical_path, fingerprint, exists_on_disk FROM assets WHERE asset_type='audio'") {
                guard let id = row["asset_id"] as? String, let path = row["canonical_path"] as? String,
                      local[URL(fileURLWithPath: path).canonical] == nil else { continue }
                if let print = row["fingerprint"] as? String { gone[print, default: []].append(path) }
                if row["exists_on_disk"] as? Int != 0 { try db.run("UPDATE assets SET exists_on_disk=0 WHERE asset_id=?", [id]) }
            }
            for asset in fresh where local[asset.track.file] != nil {
                let track = asset.track, print = asset.fingerprint
                if let paths = gone[print] {
                    // Of several files with the same content, the one that kept its name.
                    let path = paths.first { ($0 as NSString).lastPathComponent == track.file.lastPathComponent } ?? paths[0]
                    gone[print] = paths.count > 1 ? paths.filter { $0 != path } : nil
                    try move(from: path, to: track.file, in: &items, db)
                }
                try index(asset, db)
            }
            // Files whose song is unknown, oldest first, so the newest ends up on top.
            let owned = Set(items.flatMap { $0.files ?? [] })
            let unknown = local.values.filter { !owned.contains($0.file) }
                .sorted { $0.stamp.modified < $1.stamp.modified }
            Self.adopt(unknown, [:], present: local, into: &items)
            try write(old: old, new: items, db)
            try fill(db)
            return Contents(folder: start.folder, items: items, local: local, playlists: try playlists(db))
        } }
    }

    /// Give each file to the song it belongs to: the one it was downloaded for, one already saved
    /// with the same recording or source, or a new one.
    private static func adopt(_ tracks: [LocalTrack], _ claims: [URL: Claim], present: [URL: LocalTrack], into items: inout [Favorite]) {
        let known = items.count
        var places = [UUID: Int](), files = [URL: Int](), links = [String: Int]()
        func note(_ index: Int) {
            let item = items[index]
            places[item.id] = index
            for file in item.files ?? [] { files[file] = index }
            let source = item.sources.first
            if let link = item.recording ?? (source?.seconds == nil ? source?.link : nil) {
                links[Discovery.recordingKey(link)] = index
            }
        }
        items.indices.reversed().forEach(note)
        for track in tracks {
            let claim = claims[track.file]
            let saved = claim?.origin.flatMap { origin in
                items.firstIndex { $0.recording == nil && $0.includes(Favorite(title: "", sources: [origin])) }
            }
            let place = claim?.item.flatMap { places[$0] } ?? files[track.file]
                ?? track.link.flatMap { links[Discovery.recordingKey($0)] } ?? saved
            if let place {
                // Downloaded again because its file was gone.
                if claim?.item == items[place].id { items[place].files?.removeAll { present[$0] == nil } }
                items[place].receive(track, from: claim?.origin)
                note(place)
            } else {
                var item = Favorite(title: track.title, created: Date(timeIntervalSince1970: track.stamp.modified))
                item.receive(track, from: claim?.origin)
                items.append(item)
                note(items.count - 1)
            }
        }
        items = items[known...].reversed() + items[..<known]
    }

    private func move(from path: String, to file: URL, in items: inout [Favorite], _ db: Database) throws {
        // A file that took over another song's path is that song's file now.
        guard try db.rows("SELECT 1 FROM asset_files WHERE path=?", [file.diskPath]).isEmpty else { return }
        let previous = URL(fileURLWithPath: path).canonical
        for index in items.indices {
            guard let at = items[index].files?.firstIndex(of: previous) else { continue }
            items[index].files?[at] = file
        }
        try rename(path, to: file.diskPath, db)
    }

    /// What is written about a file, worked out before the write starts.
    private struct Asset {
        let track: LocalTrack, fingerprint: String, path: String, time: String, metadata: String

        init(_ track: LocalTrack) throws {
            self.track = track
            fingerprint = try LocalTrack.fingerprint(track.file)
            path = track.file.diskPath
            time = track.stamp.text
            metadata = try track.metadata()
        }
    }

    private func index(_ asset: Asset, _ db: Database) throws {
        let track = asset.track, path = asset.path, fingerprint = asset.fingerprint
        let known = try db.rows("SELECT asset_id FROM asset_files WHERE path=?", [path]).first?["asset_id"] as? String
        let id = known ?? "audio_" + String(LocalTrack.sha1("\(fingerprint):\(path)").prefix(24))
        let stem = track.file.deletingPathExtension().lastPathComponent
        let plain = stem.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: #"[\s._-]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        try db.run("""
            INSERT INTO assets (asset_id, asset_type, canonical_path, stem, normalized_stem, stem_key, extension,
                fingerprint, file_size, modified_time, metadata_json)
            VALUES (?, 'audio', ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(asset_id) DO UPDATE SET canonical_path=excluded.canonical_path, stem=excluded.stem,
                normalized_stem=excluded.normalized_stem, stem_key=excluded.stem_key, extension=excluded.extension,
                fingerprint=excluded.fingerprint, file_size=excluded.file_size, modified_time=excluded.modified_time,
                metadata_json=excluded.metadata_json, exists_on_disk=1, updated_at=CURRENT_TIMESTAMP
            """, [id, path, stem, plain, plain, "." + track.file.pathExtension.lowercased(), fingerprint,
                  track.stamp.size, asset.time, asset.metadata])
        try db.run("INSERT OR IGNORE INTO asset_files (file_id, asset_id, path, role) VALUES (?, ?, ?, 'primary')",
                   ["file_" + String(LocalTrack.sha1("\(id):\(path)").prefix(24)), id, path])
        // AfterFrame lists assets through this table. Audio is never matched to a RAW file.
        try db.run("""
            INSERT OR IGNORE INTO image_lookup_registry (image_path, image_asset_id, match_status, resolver_version)
            VALUES (?, ?, 'unmatched', 'trackcrate')
            """, [path, id])
        try db.run("DELETE FROM asset_tags WHERE asset_id=? AND source='file'", [id])
        for genre in track.genres {
            try db.run("INSERT OR IGNORE INTO asset_tags (asset_id, tag, source) VALUES (?, ?, 'file')", [id, genre])
        }
    }

    /// AfterFrame's built-in groups of tags, in its order.
    private static let tagGroups: [(id: String, name: String)] = [
        ("weather", "Weather"), ("season", "Season"), ("time", "Time of day"), ("light", "Light"), ("subject", "Subject"), ("place", "Place type"),
        ("event", "Occasion"), ("gear", "Gear"), ("technique", "Technique"), ("style", "Style"), ("color", "Color"), ("mood", "Mood"), ("workflow", "Workflow"),
    ]

    // Like `asset_tags`, all but the last two are AfterFrame's own definitions. Change them only with AfterFrame's.
    private static let tagTables = [
        """
        CREATE TABLE IF NOT EXISTS tag_groups (
            group_id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('builtin', 'custom')),
            sort_order INTEGER NOT NULL DEFAULT 0,
            ai_fill INTEGER NOT NULL DEFAULT 1,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        )
        """,
        "CREATE TABLE IF NOT EXISTS tag_groups_deleted (group_id TEXT PRIMARY KEY)",
        """
        CREATE TABLE IF NOT EXISTS tags (
            tag TEXT PRIMARY KEY,
            group_id TEXT REFERENCES tag_groups(group_id) ON DELETE SET NULL,
            pinned INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_tags_group ON tags(group_id)",
        """
        CREATE TABLE IF NOT EXISTS tag_aliases (
            alias TEXT PRIMARY KEY,
            tag TEXT NOT NULL REFERENCES tags(tag) ON UPDATE CASCADE ON DELETE CASCADE
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_tag_aliases_tag ON tag_aliases(tag)",
        // Songs without a file have tags too.
        """
        CREATE TABLE IF NOT EXISTS tc_track_tags (
            track_id TEXT NOT NULL REFERENCES tc_tracks(track_id) ON DELETE CASCADE,
            tag TEXT NOT NULL,
            source TEXT NOT NULL DEFAULT 'ai',
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (track_id, tag)
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS tc_tag_runs (
            track_id TEXT PRIMARY KEY REFERENCES tc_tracks(track_id) ON DELETE CASCADE,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            artist INTEGER NOT NULL DEFAULT 0
        )
        """,
    ]

    // The first eight tables are AfterFrame's own definitions. Change them only with AfterFrame's.
    private static let schema = [
        """
        CREATE TABLE catalog_info (
            catalog_id INTEGER PRIMARY KEY CHECK (catalog_id = 1),
            catalog_path TEXT NOT NULL,
            schema_version INTEGER NOT NULL,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        )
        """,
        """
        CREATE TABLE assets (
            asset_id TEXT PRIMARY KEY,
            asset_type TEXT NOT NULL,
            canonical_path TEXT NOT NULL,
            stem TEXT NOT NULL,
            normalized_stem TEXT NOT NULL,
            stem_key TEXT NOT NULL,
            extension TEXT NOT NULL,
            fingerprint TEXT NOT NULL,
            file_size INTEGER NOT NULL,
            modified_time TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'active',
            exists_on_disk INTEGER NOT NULL DEFAULT 1,
            metadata_json TEXT NOT NULL DEFAULT '{}',
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        )
        """,
        """
        CREATE TABLE asset_files (
            file_id TEXT PRIMARY KEY,
            asset_id TEXT NOT NULL,
            path TEXT NOT NULL UNIQUE,
            role TEXT NOT NULL,
            discovered_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            FOREIGN KEY(asset_id) REFERENCES assets(asset_id)
        )
        """,
        """
        CREATE TABLE image_lookup_registry (
            image_path TEXT PRIMARY KEY,
            image_asset_id TEXT NOT NULL,
            raw_asset_id TEXT,
            match_status TEXT NOT NULL,
            score REAL NOT NULL DEFAULT 0,
            resolver_version TEXT NOT NULL,
            feature_vector_json TEXT NOT NULL DEFAULT '{}',
            candidate_json TEXT NOT NULL DEFAULT '[]',
            confirmed_at TEXT,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            FOREIGN KEY(image_asset_id) REFERENCES assets(asset_id),
            FOREIGN KEY(raw_asset_id) REFERENCES assets(asset_id)
        )
        """,
        """
        CREATE TABLE collections (
            collection_id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('manual', 'smart')),
            parent_collection_id TEXT,
            rules_json TEXT NOT NULL DEFAULT '[]',
            sort_order INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            FOREIGN KEY(parent_collection_id) REFERENCES collections(collection_id) ON DELETE SET NULL
        )
        """,
        """
        CREATE TABLE collection_items (
            collection_id TEXT NOT NULL,
            asset_id TEXT NOT NULL,
            added_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (collection_id, asset_id),
            FOREIGN KEY(collection_id) REFERENCES collections(collection_id) ON DELETE CASCADE,
            FOREIGN KEY(asset_id) REFERENCES assets(asset_id)
        )
        """,
        """
        CREATE TABLE asset_tags (
            asset_id TEXT NOT NULL,
            tag TEXT NOT NULL,
            source TEXT NOT NULL DEFAULT 'ai',
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (asset_id, tag),
            FOREIGN KEY(asset_id) REFERENCES assets(asset_id) ON DELETE CASCADE
        )
        """,
        """
        CREATE TABLE deleted_files (
            path TEXT PRIMARY KEY,
            file_size INTEGER NOT NULL,
            mtime REAL NOT NULL,
            deleted_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        )
        """,
        "CREATE TABLE tc_info (key TEXT PRIMARY KEY, value TEXT NOT NULL)",
        """
        CREATE TABLE tc_tracks (
            track_id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            artist TEXT NOT NULL DEFAULT '',
            album TEXT NOT NULL DEFAULT '',
            note TEXT NOT NULL DEFAULT '',
            recording_url TEXT,
            sources_json TEXT NOT NULL DEFAULT '[]',
            sort_order INTEGER NOT NULL,
            created REAL NOT NULL
        )
        """,
        """
        CREATE TABLE tc_track_files (
            track_id TEXT NOT NULL REFERENCES tc_tracks(track_id) ON DELETE CASCADE,
            path TEXT NOT NULL,
            PRIMARY KEY (track_id, path)
        )
        """,
        playlistTable
    ]
}

extension URL {
    /// One spelling per file, so URLs from a panel, a scan and the catalog compare equal. It is the
    /// same before and after the file is there, for which links in the folders above count too.
    var canonical: URL {
        guard path != "/", !fm.fileExists(atPath: path) else { return URL(fileURLWithPath: resolvingSymlinksInPath().path) }
        return URL(fileURLWithPath: (deletingLastPathComponent().canonical.path as NSString).appendingPathComponent(lastPathComponent))
    }

    /// The path to show to the user, with ~ for the home folder.
    var tildePath: String { (path as NSString).abbreviatingWithTildeInPath }

    /// The path as the file system resolves it, which is how AfterFrame stores one.
    var diskPath: String {
        guard let resolved = realpath(path, nil) else {
            // Not there (yet). Resolve the folders that are.
            return path == "/" ? path : (deletingLastPathComponent().diskPath as NSString).appendingPathComponent(lastPathComponent)
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
