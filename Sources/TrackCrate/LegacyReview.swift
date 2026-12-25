import AppKit

/// The older import workflow asks from a detached task. Keep it to one
/// explicitly approved model call for the whole job. Engine.match puts every
/// song of a playlist into that call.
final class LegacyReview {
    private var offered = false
    /// Set for searches on the web, which can be allowed for good: they only send the name of a song.
    private let always: (() -> Void)?

    init(always: (() -> Void)? = nil) { self.always = always }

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
            alert.messageText = always == nil ? "交给 \(provider) 处理？" : "请 \(provider) 上网找？"
            alert.informativeText = always == nil ? "下列资料会发送给所选订阅服务。本次任务最多调用一次。"
                : "这些平台不让外人直接搜，要由 \(provider) 用网页搜索来找，会用到你的订阅额度。下列资料会发送给它。"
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
            if always != nil { alert.addButton(withTitle: "以后都允许") }
            let answer = inFront(alert.runModal)
            if answer == .alertThirdButtonReturn { always?() }
            return answer != .alertSecondButtonReturn && answer != .abort && answer != .stop && answer != .cancel
        }
    }
}
