import AppKit

/// The older import workflow asks from a detached task. Keep it to one
/// explicitly approved model call for the whole job. Engine.match puts every
/// song of a playlist into that call.
final class LegacyReview {
    private var offered = false

    /// Same data as the request, one field per line so a long batch can be read.
    private static func readable(_ payload: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return payload }
        return String(decoding: data, as: UTF8.self)
    }

    func confirm(provider: String, payload: String) -> Bool {
        guard !Thread.isMainThread else { return false }
        return DispatchQueue.main.sync {
            guard !offered else { return false }
            offered = true
            let alert = NSAlert()
            alert.messageText = "交给 \(provider) 处理？"
            alert.informativeText = "下列资料会发送给所选订阅服务。本次任务最多调用一次。"
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: 165))
            let text = NSTextView(frame: scroll.bounds)
            text.string = Self.readable(payload)
            text.isEditable = false
            text.isVerticallyResizable = true
            text.autoresizingMask = [.width]
            scroll.documentView = text
            scroll.hasVerticalScroller = true
            alert.accessoryView = scroll
            alert.addButton(withTitle: "本次允许")
            alert.addButton(withTitle: "不发送")
            return inFront(alert.runModal) == .alertFirstButtonReturn
        }
    }
}
