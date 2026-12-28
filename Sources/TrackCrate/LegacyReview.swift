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
extension LegacyReview {
    static func handoff(provider: String, prompt: String) -> String? {
        guard !Thread.isMainThread else { return nil }
        return DispatchQueue.main.sync { HandoffDialog().present(provider, prompt) }
    }
}

/// The clipboard changes only in response to the copy button. The answer stays
/// editable when it is incomplete so that a long batch needn't be copied again.
@MainActor private final class HandoffDialog: NSObject {
    private let question = NSTextView(), answer = NSTextView()

    @objc private func copyPrompt(_ sender: NSButton) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(question.string, forType: .string)
        sender.title = "已复制"
    }

    @objc private func pasteReply() {
        answer.selectAll(nil)
        answer.pasteAsPlainText(nil)
    }

    func present(_ provider: String, _ prompt: String) -> String? {
        let alert = NSAlert()
        alert.messageText = provider
        alert.informativeText = "复制提问到你选择的客户端，确认计费方式后自行发送。将完整 JSON 回复粘贴到下方。"
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 286))
        func add(_ text: NSTextView, y: CGFloat) {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: y, width: 440, height: 116))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            text.frame = scroll.contentView.bounds
            text.isRichText = false
            text.isAutomaticQuoteSubstitutionEnabled = false
            text.isAutomaticDashSubstitutionEnabled = false
            text.isVerticallyResizable = true
            text.autoresizingMask = [.width]
            text.textContainer?.widthTracksTextView = true
            text.font = .systemFont(ofSize: 12)
            scroll.documentView = text
            content.addSubview(scroll)
        }
        add(question, y: 170)
        question.isEditable = false
        question.string = prompt
        add(answer, y: 0)
        let copy = NSButton(title: "复制提问", target: self, action: #selector(copyPrompt))
        copy.frame = NSRect(x: 332, y: 127, width: 108, height: 30)
        content.addSubview(copy)
        let paste = NSButton(title: "粘贴回复", target: self, action: #selector(pasteReply))
        paste.frame = NSRect(x: 0, y: 127, width: 102, height: 30)
        content.addSubview(paste)
        let caption = NSTextField(labelWithString: "")
        caption.frame = NSRect(x: 105, y: 129, width: 222, height: 23)
        content.addSubview(caption)
        alert.accessoryView = content
        alert.addButton(withTitle: "使用回复")
        alert.addButton(withTitle: "取消")
        alert.layout()
        alert.window.initialFirstResponder = answer
        while inFront(alert.runModal) == .alertFirstButtonReturn {
            let text = answer.string
            if let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first < last,
               (try? JSONSerialization.jsonObject(with: Data(text[first...last].utf8))) is Object {
                return text
            }
            caption.stringValue = "请粘贴完整的 JSON 对象"
            caption.textColor = .systemOrange
        }
        return nil
    }
}
