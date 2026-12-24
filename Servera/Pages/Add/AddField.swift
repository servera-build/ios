import SwiftUI

/// The one field: the system's own line of text without its box, with every key told apart. A paste of
/// several lines is handed over whole, since a line cannot hold it.
struct AddField {
    let label: String
    let text: String
    let secret: Bool
    /// It takes the keyboard whenever this changes, and when it appears unless fingers are used.
    let focuses: Int
    let write: (String) -> Void
    let paste: (_ text: String, _ before: String, _ after: String) -> Void
    /// Whether the key had something to do.
    let key: (Key) -> Bool

    enum Key { case move(AddModel.Move), enter, escape, eraseNothing }
}

#if os(macOS)
import AppKit

extension AddField: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field: NSTextField = secret ? SecretLine() : Line()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: TypeStep.title.points)
        field.textColor = NSColor(Ink.fg.color())
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.isAutomaticTextCompletionEnabled = false
        field.setAccessibilityIdentifier("add-field")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.of = self
        if context.coordinator.echo.isNews(text, to: field.stringValue) {
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
        field.setAccessibilityLabel(label)
        guard context.coordinator.focused != focuses else { return }
        context.coordinator.focused = focuses
        DispatchQueue.main.async {
            guard let window = field.window, field.currentEditor() == nil else { return }
            window.makeFirstResponder(field)
            field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var of: AddField
        var echo = Echo()
        var focused: Int?

        init(_ of: AddField) { self.of = of }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            echo.say(field.stringValue)
            of.write(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): of.key(.move(.up))
            case #selector(NSResponder.moveDown(_:)): of.key(.move(.down))
            case #selector(NSResponder.moveToBeginningOfDocument(_:)): of.key(.move(.first))
            case #selector(NSResponder.moveToEndOfDocument(_:)): of.key(.move(.last))
            case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)): of.key(.move(.pageUp))
            case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)): of.key(.move(.pageDown))
            case #selector(NSResponder.insertNewline(_:)): of.key(.enter)
            case #selector(NSResponder.cancelOperation(_:)): of.key(.escape)
            case #selector(NSResponder.deleteBackward(_:)): textView.string.isEmpty && NSApp.currentEvent?.isARepeat != true && of.key(.eraseNothing)
            default: false
            }
        }
    }

    @MainActor private static func takes(_ text: String?, in editor: NSTextView, _ range: NSRange, _ field: NSTextField) -> Bool {
        guard let text, text.contains(where: \.isNewline), let of = (field.delegate as? Coordinator)?.of else { return true }
        let whole = editor.string as NSString
        of.paste(text, whole.substring(to: range.location), whole.substring(from: range.upperBound))
        return false
    }

    /// The caret in the text's colour, as the rest of the design is.
    private static func tint(_ field: NSTextField) { (field.currentEditor() as? NSTextView)?.insertionPointColor = NSColor(Ink.fg.color()) }

    /// The field's editor asks it before anything changes, a paste with its lines still in it. By the
    /// name AppKit calls: the one Swift would give it is never asked.
    private final class Line: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in if let self, let window { window.makeFirstResponder(self) } }
        }
        override func becomeFirstResponder() -> Bool {
            defer { AddField.tint(self) }
            return super.becomeFirstResponder()
        }
        @objc(textView:shouldChangeTextInRange:replacementString:) func textView(_ editor: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool { AddField.takes(text, in: editor, range, self) }
    }

    private final class SecretLine: NSSecureTextField {
        override func becomeFirstResponder() -> Bool {
            defer { AddField.tint(self) }
            return super.becomeFirstResponder()
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in if let self, let window { window.makeFirstResponder(self) } }
        }
    }
}
#else
import UIKit

extension AddField: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Line {
        let field = Line()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.font = UIFont.preferredFont(forTextStyle: .title3)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = UIColor(Ink.fg.color())
        field.tintColor = UIColor(Ink.fg.color())
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        field.returnKeyType = .go
        field.textContentType = .none
        field.accessibilityIdentifier = "add-field"
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.asked = focuses
        return field
    }

    func updateUIView(_ field: Line, context: Context) {
        context.coordinator.of = self
        field.of = self
        if context.coordinator.echo.isNews(text, to: field.text ?? "") { field.text = text }
        if field.isSecureTextEntry != secret { field.isSecureTextEntry = secret }
        field.accessibilityLabel = label
        guard field.asked != focuses else { return }
        field.asked = focuses
        DispatchQueue.main.async { field.becomeFirstResponder() }
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var of: AddField
        var echo = Echo()
        init(_ of: AddField) { self.of = of }

        @objc func changed(_ field: UITextField) {
            echo.say(field.text ?? "")
            of.write(field.text ?? "")
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            _ = of.key(.enter)
            return false
        }
    }

    final class Line: UITextField {
        var of: AddField?
        var asked = 0

        override func paste(_ sender: Any?) {
            guard let text = UIPasteboard.general.string, text.trimmed.contains(where: \.isNewline), let of else { return super.paste(sender) }
            let whole = self.text ?? ""
            let from = selectedTextRange.map { offset(from: beginningOfDocument, to: $0.start) } ?? whole.count
            let to = selectedTextRange.map { offset(from: beginningOfDocument, to: $0.end) } ?? whole.count
            of.paste(text, (whole as NSString).substring(to: from), (whole as NSString).substring(from: to))
        }

        override func deleteBackward() {
            if (text ?? "").isEmpty, of?.key(.eraseNothing) == true { return }
            super.deleteBackward()
        }

        /// A keyboard on an iPad has the Mac's keys.
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard let key = presses.first?.key, let of else { return super.pressesBegan(presses, with: event) }
            let ends = key.modifierFlags.contains(.command)
            let done = switch key.keyCode {
            case .keyboardUpArrow: of.key(.move(ends ? .first : .up))
            case .keyboardDownArrow: of.key(.move(ends ? .last : .down))
            case .keyboardPageUp: of.key(.move(.pageUp))
            case .keyboardPageDown: of.key(.move(.pageDown))
            case .keyboardEscape: of.key(.escape)
            default: false
            }
            if !done { super.pressesBegan(presses, with: event) }
        }
    }
}
#endif
