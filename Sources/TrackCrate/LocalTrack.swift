import AudioToolbox
import CryptoKit
import Foundation

struct FileStamp: Codable, Equatable, Sendable {
    /// Seconds since 1970.
    let modified: Double
    let size: Int

    static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]

    init?(_ url: URL) {
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: Self.keys),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, let date = values.contentModificationDate else { return nil }
        modified = date.timeIntervalSince1970
        self.size = size
    }

    private static let format: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return format
    }()

    /// 2026-12-24T09:30:00.250000+00:00, or without the fraction on a full second, the way AfterFrame writes a file's time.
    var text: String {
        let total = Int((modified * 1_000_000).rounded(.toNearestOrEven))
        let micros = (total % 1_000_000 + 1_000_000) % 1_000_000, seconds = (total - micros) / 1_000_000
        return Self.format.string(from: Date(timeIntervalSince1970: Double(seconds)))
            + (micros == 0 ? "" : String(format: ".%06ld", micros)) + "+00:00"
    }
}

/// An audio file on this Mac. The file and its `track.json` are authoritative. The catalog keeps
/// what was read from them, so an unchanged file isn't opened again.
struct LocalTrack: Equatable, Sendable {
    let file: URL
    let title: String
    let artist: String?
    let album: String?
    let seconds: Double?
    let genres: [String]
    let link: URL?
    let searchText: String
    let stamp: FileStamp
    fileprivate let manifest: FileStamp?

    var duration: String? { seconds.flatMap(Self.formatDuration) }

    // MARK: Scan

    private static let extensions: Set<String> = [
        "aac", "aif", "aiff", "alac", "caf", "flac", "m4a", "mka", "mp3", "ogg", "opus", "wav"
    ]

    /// Every audio file under `folder`, and those of `also` that lie outside it. A folder that
    /// doesn't exist yet is empty. One that can't be read is an error, not an empty catalog.
    static func scan(_ folder: URL, also: [URL] = [], known: [URL: LocalTrack] = [:]) throws -> [URL: LocalTrack] {
        var readError: Error?
        guard let files = fm.enumerator(
            at: folder, includingPropertiesForKeys: Array(FileStamp.keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { url, error in
                // It may be reported with another spelling, such as /private/tmp for /tmp.
                if url.path == folder.path || url.diskPath == folder.diskPath { readError = error }
                return true
            }
        ) else { throw CocoaError(.fileReadUnknown) }
        var result = [URL: LocalTrack]()
        func take(_ url: URL) throws {
            try Task.checkCancellation()
            if let track = read(url, known: known) { result[track.file] = track }
        }
        while let file = files.nextObject() as? URL { try take(file) }
        if let readError, (readError as? CocoaError)?.code != .fileReadNoSuchFile { throw readError }
        for file in also where result[file] == nil { try take(file) }
        return result
    }

    /// Read one finished download without walking the other folders.
    static func read(_ url: URL, known: [URL: LocalTrack]) -> LocalTrack? {
        guard extensions.contains(url.pathExtension.lowercased()), let stamp = FileStamp(url) else { return nil }
        let file = url.canonical
        let sidecar = file.deletingLastPathComponent().appendingPathComponent("track.json")
        let manifest = FileStamp(sidecar)
        if let old = known[file], old.stamp == stamp, old.manifest == manifest {
            return old
        }
        var metadata = Object()
        if let manifest, manifest.size < 1_048_576, let data = try? Data(contentsOf: sidecar),
           let fields = try? JSONSerialization.jsonObject(with: data) as? Object,
           fields["audio"] as? String == file.lastPathComponent {
            metadata = fields
        }
        if stamp.size > 0 {
            metadata.merge(embeddedTags(file)) { current, _ in current }
        }
        return LocalTrack(file: file, stamp: stamp, manifest: manifest, metadata: metadata)
    }

    private init(file: URL, stamp: FileStamp, manifest: FileStamp?, metadata: Object) {
        func field(_ key: String) -> String? {
            guard let value = (metadata[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return value
        }
        self.file = file
        self.stamp = stamp
        self.manifest = manifest
        title = field("track") ?? field("title") ?? file.deletingPathExtension().lastPathComponent
        artist = field("artist") ?? (metadata["artists"] as? [String])?.joined(separator: ", ")
        album = field("album")
        seconds = (metadata["duration"] as? NSNumber)?.doubleValue ?? field("duration").flatMap(Double.init)
        genres = (metadata["genres"] as? [String] ?? []) + (field("genre").map { [$0] } ?? [])
        link = field("url").flatMap { Discovery.from($0)?.destination }
        var terms = [file.lastPathComponent, title, artist ?? ""]
        for key in TrackMetadata.fields + ["id", "url", "platform", "query", "codec", "archived_at"] {
            if let text = field(key) { terms.append(text) }
            if let list = metadata[key] as? [String] { terms += list }
            if let number = metadata[key] as? NSNumber { terms.append(number.stringValue) }
        }
        for origin in metadata["discoveries"] as? [Object] ?? [] {
            for key in ["source", "video_id", "video_title", "query"] {
                if let term = origin[key] as? String { terms.append(term) }
            }
            terms += origin["timestamps"] as? [String] ?? []
        }
        searchText = Self.normalize(terms.joined(separator: " "))
    }

    /// Who posted the video a download came from. Only asked for songs nobody is named for.
    static func channel(of file: URL) -> String? {
        let sidecar = file.deletingLastPathComponent().appendingPathComponent("track.json")
        guard let stamp = FileStamp(sidecar), stamp.size < 1_048_576, let data = try? Data(contentsOf: sidecar),
              let fields = try? JSONSerialization.jsonObject(with: data) as? Object, fields["audio"] as? String == file.lastPathComponent else { return nil }
        return [fields["channel"], fields["uploader"]].lazy.compactMap { $0 as? String }.first { !$0.isEmpty }
    }

    // MARK: Catalog row

    /// `assets.metadata_json`. The outer keys are AfterFrame's, `trackcrate` is ours.
    private struct Row: Codable {
        struct Index: Codable {
            let stamp: FileStamp
            let manifest: FileStamp?
            let genres: [String]
            let link: URL?
            let search: String
        }
        let title: String
        let artist: String?
        let album: String?
        let duration: Double?
        let has_audio: Bool
        let file_size: Int
        let modified_time: String
        let trackcrate: Index
    }

    init?(path: String, metadata: String) {
        guard let row = try? JSONDecoder().decode(Row.self, from: Data(metadata.utf8)) else { return nil }
        file = URL(fileURLWithPath: path).canonical
        title = row.title
        artist = row.artist
        album = row.album
        seconds = row.duration
        genres = row.trackcrate.genres
        link = row.trackcrate.link
        searchText = row.trackcrate.search
        stamp = row.trackcrate.stamp
        manifest = row.trackcrate.manifest
    }

    func metadata() throws -> String {
        let index = Row.Index(stamp: stamp, manifest: manifest, genres: genres, link: link, search: searchText)
        let row = Row(title: title, artist: artist, album: album, duration: seconds, has_audio: true,
                      file_size: stamp.size, modified_time: stamp.text, trackcrate: index)
        return String(decoding: try JSONEncoder().encode(row), as: UTF8.self)
    }

    static func sha1(_ text: String) -> String { hex(Insecure.SHA1.hash(data: Data(text.utf8))) }
    private static func hex(_ digest: Insecure.SHA1Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    /// AfterFrame's "head-tail" fingerprint: the first and last 64 KB, the mode and the size.
    static func fingerprint(_ file: URL) throws -> String {
        let chunk = 65_536
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = Int(try handle.seekToEnd())
        try handle.seek(toOffset: 0)
        var hash = Insecure.SHA1()
        hash.update(data: try handle.read(upToCount: chunk) ?? Data())
        if size > chunk {
            try handle.seek(toOffset: UInt64(size - chunk))
            hash.update(data: try handle.read(upToCount: chunk) ?? Data())
        }
        hash.update(data: Data("head-tail\(size)".utf8))
        return hex(hash.finalize())
    }

    // MARK: Text

    static func normalize(_ value: String) -> String {
        let folded = value.folding(options: [.widthInsensitive, .caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return folded.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? folded
    }

    // Read the local tag dictionary without decoding or playing the audio.
    private static func embeddedTags(_ file: URL) -> Object {
        var audio: AudioFileID?
        guard AudioFileOpenURL(file as CFURL, .readPermission, 0, &audio) == noErr, let audio else { return [:] }
        defer { AudioFileClose(audio) }
        var result = Object()
        var seconds: Double = 0
        var size = UInt32(MemoryLayout<Double>.size)
        if AudioFileGetProperty(audio, kAudioFilePropertyEstimatedDuration, &size, &seconds) == noErr {
            result["duration"] = seconds
        }
        var dict: Unmanaged<CFDictionary>?
        size = UInt32(MemoryLayout.size(ofValue: dict))
        if AudioFileGetProperty(audio, kAudioFilePropertyInfoDictionary, &size, &dict) == noErr,
           let tags = dict?.takeRetainedValue() as? Object {
            for key in ["title", "artist", "album", "genre", "composer", "year", "tempo", "track number"] {
                if let value = tags[key] { result[key] = value }
            }
        }
        return result
    }

    static func formatDuration(_ seconds: Double) -> String? {
        guard seconds > 0, let total = Int(exactly: seconds.rounded()) else { return nil }
        if total >= 3600 { return String(format: "%ld:%02ld:%02ld", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%ld:%02ld", total / 60, total % 60)
    }
}
