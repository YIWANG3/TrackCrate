import Foundation

/// Read only small sidecars in the selected folder. Never open media or mutate
/// an existing archive. Broken references remain visible for manual repair.
struct ArchiveIndex {
    var rows: [Favorite] = []
    var invalid = 0

    static func scan(_ root: URL) throws -> ArchiveIndex {
        let dirs = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                              options: [.skipsHiddenFiles])
        var result = ArchiveIndex()
        for dir in dirs {
            try Task.checkCancellation()
            guard let attrs = try? dir.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  attrs.isDirectory == true, attrs.isSymbolicLink != true else { continue }
            let sidecar = dir.appendingPathComponent("track.json")
            guard fm.fileExists(atPath: sidecar.path) else { continue }
            guard let info = try? sidecar.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? Int.max) < 1024 * 1024,
                  let bytes = try? Data(contentsOf: sidecar),
                  let row = try? JSONSerialization.jsonObject(with: bytes) as? Object,
                  let filename = row["audio"] as? String, !filename.isEmpty, filename == (filename as NSString).lastPathComponent,
                  !filename.hasPrefix("."), !filename.contains("/"), !filename.contains("\0") else {
                result.invalid += 1; continue
            }
            let path = dir.appendingPathComponent(filename)
            guard path.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path == dir.resolvingSymlinksInPath().standardizedFileURL.path else {
                result.invalid += 1; continue
            }
            let link = (row["url"] as? String).flatMap { Discovery.from($0)?.destination }
            let title = [row["track"] as? String, row["title"] as? String, row["query"] as? String]
                .compactMap { $0 }.first { !$0.isEmpty } ?? path.deletingPathExtension().lastPathComponent
            result.rows.append(Favorite(title: title, artist: (row["artist"] ?? row["channel"]) as? String ?? "",
                                        recording: link, files: [path]))
        }
        result.rows.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return result
    }
}
