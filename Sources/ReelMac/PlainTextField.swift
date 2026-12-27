import AppKit
import SwiftUI

/// 无边框 AppKit 文本框：可靠拦截回车提交（target/action + delegate 双保险），并避免 SwiftUI TextField 在外部状态发布时丢失焦点。
struct RMPlainTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = 12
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
        if tf.stringValue != text {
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
        private var lastSubmitAt: TimeInterval = 0

        init(_ parent: RMPlainTextField) {
            self.parent = parent
            self.latestText = parent.text
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            latestText = tf.stringValue
            if parent.text != tf.stringValue {
                parent.text = tf.stringValue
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
            let raw = (sender as? NSTextField)?.stringValue ?? latestText
            submit(raw.isEmpty ? latestText : raw)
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
