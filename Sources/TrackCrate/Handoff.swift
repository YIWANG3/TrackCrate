import AppKit

/// For agents that can't be called from here: the user carries the question over and brings the answer back.
enum Handoff {
    static func ask(provider: String, prompt: String, picture: Data?) -> String? {
        guard !Thread.isMainThread else { return nil }
        return DispatchQueue.main.sync { HandoffDialog(picture).present(provider, prompt) }
    }
}

/// The clipboard changes only in response to the copy button. The answer stays
/// editable when it is incomplete so that a long batch needn't be copied again.
@MainActor private final class HandoffDialog: NSObject {
    private let question = NSTextView(), answer = NSTextView()
    private let picture: Data?

    init(_ picture: Data?) { self.picture = picture }

    @objc private func copyPicture(_ sender: NSButton) {
        guard let picture, let image = NSImage(data: picture) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        sender.title = L("已复制")
    }

    @objc private func copyPrompt(_ sender: NSButton) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(question.string, forType: .string)
        sender.title = L("已复制")
    }

    @objc private func pasteReply() {
        answer.selectAll(nil)
        answer.pasteAsPlainText(nil)
    }

    func present(_ provider: String, _ prompt: String) -> String? {
        let alert = NSAlert()
        alert.messageText = provider
        alert.informativeText = L("复制提问到你选择的客户端，确认计费方式后自行发送。将完整 JSON 回复粘贴到下方。")
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: picture == nil ? 286 : 322))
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
        let copy = NSButton(title: L("复制提问"), target: self, action: #selector(copyPrompt))
        copy.frame = NSRect(x: 332, y: 127, width: 108, height: 30)
        content.addSubview(copy)
        if picture != nil {
            let label = NSTextField(labelWithString: L("这次的提问带一张图片，请一起贴过去"))
            label.frame = NSRect(x: 0, y: 296, width: 320, height: 20)
            content.addSubview(label)
            let send = NSButton(title: L("复制图片"), target: self, action: #selector(copyPicture))
            send.frame = NSRect(x: 332, y: 290, width: 108, height: 30)
            content.addSubview(send)
        }
        let paste = NSButton(title: L("粘贴回复"), target: self, action: #selector(pasteReply))
        paste.frame = NSRect(x: 0, y: 127, width: 102, height: 30)
        content.addSubview(paste)
        let caption = NSTextField(labelWithString: "")
        caption.frame = NSRect(x: 105, y: 129, width: 222, height: 23)
        content.addSubview(caption)
        alert.accessoryView = content
        alert.addButton(withTitle: L("使用回复"))
        alert.addButton(withTitle: L("取消"))
        alert.layout()
        alert.window.initialFirstResponder = answer
        while inFront(alert.runModal) == .alertFirstButtonReturn {
            let text = answer.string
            if let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first < last,
               (try? JSONSerialization.jsonObject(with: Data(text[first...last].utf8))) is Object {
                return text
            }
            caption.stringValue = L("请粘贴完整的 JSON 对象")
            caption.textColor = .systemOrange
        }
        return nil
    }
}
