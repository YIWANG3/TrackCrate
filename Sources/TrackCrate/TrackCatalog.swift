import Foundation
import AudioToolbox

struct LocalTrack: Identifiable, Codable, Sendable {
    let file: URL
    let title: String
    let artist: String?
    let album: String?
    let duration: String?
    fileprivate let searchText: String
    fileprivate let audio: FileStamp
    fileprivate let manifest: FileStamp?
    var id: URL { file }
}

fileprivate struct FileStamp: Codable, Equatable {
    let modified: Date
    let size: Int

    static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]

    init?(_ url: URL) {
        guard let values = try? url.resourceValues(forKeys: Self.keys),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, let date = values.contentModificationDate else { return nil }
        modified = date
        self.size = size
    }
}

/// The folder and its track.json files are authoritative. This single-folder
/// snapshot is disposable and never adds an index to the user's music folder.
struct TrackCatalog: Sendable {
    let tracks: [LocalTrack]
    init(tracks: [LocalTrack] = []) { self.tracks = tracks }

    private struct Snapshot: Codable {
        let folder: URL
        let tracks: [LocalTrack]
    }

    static var indexURL: URL {
        URL.cachesDirectory.appending(path: Bundle.main.bundleIdentifier ?? "TrackCrate")
            .appending(path: "catalog-v1.json")
    }

    private static let extensions: Set<String> = [
        "aac", "aif", "aiff", "alac", "caf", "flac", "m4a", "mka", "mp3", "ogg", "opus", "wav"
    ]

    @concurrent static func load(from folder: URL, index: URL? = indexURL) async throws -> TrackCatalog {
        var previous = [URL: LocalTrack]()
        if let index, let data = try? Data(contentsOf: index),
           let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data), snapshot.folder == folder {
            for track in snapshot.tracks { previous[track.file] = track }
        }
        var readError: Error?
        guard let files = fm.enumerator(
            at: folder, includingPropertiesForKeys: Array(FileStamp.keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { url, error in
                if url.path == folder.path { readError = error }
                return true
            }
        ) else { throw CocoaError(.fileReadUnknown) }

        var tracks: [LocalTrack] = []
        var changed = false
        while let file = files.nextObject() as? URL {
            try Task.checkCancellation()
            guard extensions.contains(file.pathExtension.lowercased()), let audio = FileStamp(file) else { continue }
            let sidecar = file.deletingLastPathComponent().appendingPathComponent("track.json")
            let manifest = FileStamp(sidecar)
            if let old = previous.removeValue(forKey: file), old.audio == audio, old.manifest == manifest {
                tracks.append(old)
                continue
            }
            changed = true
            var metadata = Object()
            if let manifest, manifest.size < 1_048_576, let data = try? Data(contentsOf: sidecar),
               let fields = try? JSONSerialization.jsonObject(with: data) as? Object,
               fields["audio"] as? String == file.lastPathComponent {
                metadata = fields
            }
            if audio.size > 0 {
                metadata.merge(embeddedTags(file)) { current, _ in current }
            }
            tracks.append(record(file: file, audio: audio, manifest: manifest, metadata: metadata))
        }
        if let readError, (readError as? CocoaError)?.code != .fileReadNoSuchFile { throw readError }
        tracks.sort {
            if $0.audio.modified != $1.audio.modified { return $0.audio.modified > $1.audio.modified }
            return $0.file.path.localizedStandardCompare($1.file.path) == .orderedAscending
        }
        try Task.checkCancellation()
        if let index, changed || !previous.isEmpty,
           let data = try? JSONEncoder().encode(Snapshot(folder: folder, tracks: tracks)) {
            try? fm.createDirectory(at: index.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: index, options: .atomic)
        }
        return TrackCatalog(tracks: tracks)
    }

    private static func record(file: URL, audio: FileStamp, manifest: FileStamp?, metadata: Object) -> LocalTrack {
        func field(_ key: String) -> String? {
            guard let value = (metadata[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return value
        }
        let title = field("track") ?? field("title") ?? file.deletingPathExtension().lastPathComponent
        let artist = field("artist") ?? (metadata["artists"] as? [String])?.joined(separator: ", ")
        let seconds = (metadata["duration"] as? NSNumber)?.doubleValue ?? field("duration").flatMap(Double.init)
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
        return LocalTrack(file: file, title: title, artist: artist, album: field("album"),
                          duration: seconds.flatMap(formatDuration),
                          searchText: normalize(terms.joined(separator: " ")), audio: audio, manifest: manifest)
    }

    func search(_ input: String) -> [LocalTrack] {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return tracks }
        let id = Bili.id(query) ?? URL(string: query).flatMap(Engine.videoID)
        let terms = Self.normalize(id ?? query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return tracks.filter { track in terms.allSatisfy { track.searchText.contains($0) } }
    }

    private static func normalize(_ value: String) -> String {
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

    private static func formatDuration(_ seconds: Double) -> String? {
        guard seconds > 0, let total = Int(exactly: seconds.rounded()) else { return nil }
        if total >= 3600 { return String(format: "%ld:%02ld:%02ld", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%ld:%02ld", total / 60, total % 60)
    }
}
