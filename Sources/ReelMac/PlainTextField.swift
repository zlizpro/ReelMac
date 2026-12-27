import AppKit
import SwiftUI

extension Notification.Name {
    static let guoduoFocusSearch = Notification.Name("guoduoFocusSearch")
}

/// 无边框 AppKit 文本框：可靠拦截回车提交（target/action + delegate 双保险），并避免 SwiftUI TextField 在外部状态发布时丢失焦点。
struct RMPlainTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = 12
    var focusRequest: Int = 0
    let onSubmit: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let tf = NSTextField()
        tf.isBezeled = false
        tf.isBordered = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.lineBreakMode = .byTruncatingTail
        tf.isEditable = true
        tf.isSelectable = true
        (tf.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        tf.delegate = context.coordinator
        tf.target = context.coordinator
        tf.action = #selector(Coordinator.handleSubmit(_:))
        tf.font = .systemFont(ofSize: fontSize)
        tf.textColor = NSColor(Color.rmText)
        tf.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor(Color.rmMuted),
                .font: NSFont.systemFont(ofSize: fontSize)
            ]
        )
        tf.stringValue = text
        tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return tf
    }

    func updateNSView(_ tf: NSTextField, context: Context) {
        context.coordinator.parent = self
        if focusRequest != context.coordinator.lastFocusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            if focusRequest > 0 {
                let target = tf
                DispatchQueue.main.async {
                    if let window = target.window {
                        window.makeFirstResponder(target)
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            target.window?.makeFirstResponder(target)
                        }
                    }
                }
            }
        }
        // 焦点在输入框里时绝不回写 stringValue：否则快速输入/中文输入法组字时，
        // SwiftUI 重绘触发的 updateNSView 会重置 field editor，导致丢字或候选中断。
        let editing = context.coordinator.isEditing || tf.currentEditor() != nil
        if !editing && tf.stringValue != text {
            tf.stringValue = text
            context.coordinator.latestText = text
        }
        if tf.font?.pointSize != fontSize {
            tf.font = .systemFont(ofSize: fontSize)
            tf.placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: [
                    .foregroundColor: NSColor(Color.rmMuted),
                    .font: NSFont.systemFont(ofSize: fontSize)
                ]
            )
        }
        tf.textColor = NSColor(Color.rmText)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: RMPlainTextField
        var latestText: String
        var isEditing = false
        var lastFocusRequest = 0
        private var lastSubmitAt: TimeInterval = 0

        init(_ parent: RMPlainTextField) {
            self.parent = parent
            self.latestText = parent.text
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            isEditing = true
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            isEditing = false
            guard let tf = obj.object as? NSTextField else { return }
            let value = tf.stringValue
            latestText = value
            if parent.text != value {
                parent.text = value
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            let current = tf.currentEditor()?.string ?? tf.stringValue
            latestText = current
            if parent.text != current {
                parent.text = current
            }
        }

        private func submit(_ raw: String) {
            let now = Date().timeIntervalSince1970
            if now - lastSubmitAt < 0.2 { return }
            lastSubmitAt = now
            latestText = raw
            if parent.text != raw { parent.text = raw }
            parent.onSubmit(raw)
        }

        // Enter 键在 NSTextField 上可能走 action 或 field editor 的 doCommandBy，两者都接住并去重。
        @objc func handleSubmit(_ sender: Any?) {
            let tf = sender as? NSTextField
            let raw = tf?.currentEditor()?.string ?? (tf?.stringValue ?? latestText)
            submit(raw)
        }

        func control(_ control: NSControl, textView: NSTextView,
                     doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:))
                || commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                submit(textView.string)
                return true
            }
            return false
        }
    }
}
