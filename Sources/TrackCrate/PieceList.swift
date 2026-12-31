import AVFoundation

/// A sound that is played while it is fetched, a few seconds at a time.
///
/// Given only the address of a file, the system's player asks for all that is left of it at once. Some of Bilibili's servers
/// refuse that, and with the others it looks through a video of two hours for a minute before it starts. These files begin with
/// a table of their pieces. Written as a playlist, it lets the player fetch the one piece it needs, wherever that is.
final class PieceList: NSObject, AVAssetResourceLoaderDelegate {
    /// Enough for the table of a whole day.
    static let head = 256 << 10
    let text: String

    /// `head` is the beginning of the file. nil when there is no table in it.
    init?(_ head: Data, of file: URL) {
        let bytes = [UInt8](head)
        func number(_ place: Int, _ size: Int) -> Int? {
            guard place >= 0, place + size <= bytes.count else { return nil }
            return bytes[place..<place + size].reduce(0) { $0 << 8 | Int($1) }
        }
        var start = 0
        while let size = number(start, 4), size >= 8, bytes[start + 4..<start + 8] != Array("sidx".utf8)[...] { start += size }
        // Large offsets take twice the room. No file here has one that needs the first half of it.
        guard let size = number(start, 4), size >= 8, start > 0, let version = number(start + 8, 1), version < 2 else { return nil }
        let wide = version == 1 ? 8 : 4, table = start + 20 + 2 * wide
        guard let scale = number(start + 16, 4), scale > 0, let offset = number(start + 20 + 2 * wide - 4, 4),
              let count = number(table + 2, 2), count > 0 else { return nil }
        var place = start + size + offset, longest = 1.0, lines = [String]()
        for index in 0..<count {
            // A piece without its sound, or another table instead of a piece.
            guard let length = number(table + 4 + index * 12, 4), length > 0, length < 1 << 31,
                  let ticks = number(table + 8 + index * 12, 4) else { return nil }
            let seconds = Double(ticks) / Double(scale)
            longest = max(longest, seconds)
            lines += ["#EXTINF:\(seconds),", "#EXT-X-BYTERANGE:\(length)@\(place)", file.absoluteString]
            place += length
        }
        text = (["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(Int(longest.rounded(.up)))", "#EXT-X-PLAYLIST-TYPE:VOD",
                 "#EXT-X-MAP:URI=\"\(file.absoluteString)\",BYTERANGE=\"\(start)@0\""] + lines + ["#EXT-X-ENDLIST", ""]).joined(separator: "\n")
    }

    static func read(_ request: URLRequest) async -> PieceList? {
        guard let file = request.url else { return nil }
        var request = request
        request.timeoutInterval = 8
        request.setValue("bytes=0-\(head - 1)", forHTTPHeaderField: "Range")
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request) else { return nil }
        // The whole file isn't what was asked for.
        guard (response as? HTTPURLResponse)?.statusCode == 206 else {
            bytes.task.cancel()
            return nil
        }
        var data = Data()
        data.reserveCapacity(head)
        do { for try await byte in bytes.prefix(head) { data.append(byte) } } catch { return nil }
        return PieceList(data, of: file)
    }

    /// The player asks this for the list. It fetches the pieces by itself, with the same headers. Keep the list while it plays.
    func asset(headers: [String: String]) -> AVURLAsset {
        let asset = AVURLAsset(url: URL(string: "trackcrate-pieces://sound/list.m3u8")!, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        asset.resourceLoader.setDelegate(self, queue: .main)
        return asset
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        let data = Data(text.utf8)
        request.contentInformationRequest?.contentType = "public.m3u-playlist"
        request.contentInformationRequest?.contentLength = Int64(data.count)
        if let part = request.dataRequest {
            let start = min(Int(part.requestedOffset), data.count)
            part.respond(with: data[start..<(part.requestsAllDataToEndOfResource ? data.count : min(data.count, start + part.requestedLength))])
        }
        request.finishLoading()
        return true
    }
}
