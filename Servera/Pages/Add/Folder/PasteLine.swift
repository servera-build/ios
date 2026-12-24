import SwiftUI

/// A line to type a value in that hands over a paste of several lines whole, which a line cannot hold,
/// and hears Return itself. Shown as it is, or as dots.
struct PasteLine {
    let label: String
    @Binding var text: String
    var prompt = ""
    var secure = false
    /// It takes the keyboard whenever this changes, but for none.
    var asked = 0
    let focus: (Bool) -> Void
    let paste: (String) -> Void
    let enter: () -> Void

    fileprivate func holds(_ text: String?) -> Bool { text?.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline) == true }
}

#if os(macOS)
import AppKit

extension PasteLine: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field: NSTextField = secure ? Dots() : Line()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .monospacedSystemFont(ofSize: TypeStep.body.points, weight: .regular)
        field.textColor = NSColor(Ink.fg.color())
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.isAutomaticTextCompletionEnabled = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let one = context.coordinator
        one.of = self
        if field.stringValue != text { field.stringValue = text }
        field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.font: NSFont.monospacedSystemFont(ofSize: TypeStep.body.points, weight: .regular), .foregroundColor: NSColor(Ink.fgSubtle.color())])
        field.setAccessibilityLabel(label)
        guard one.asked != asked else { return }
        one.asked = asked
        guard asked > 0 else { return } // another field is asked now
        // A dialog that opens has no window yet.
        Task { @MainActor in
            for _ in 0..<20 where field.window == nil { try? await Task.sleep(for: .milliseconds(30)) }
            if field.currentEditor() == nil { field.window?.makeFirstResponder(field) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var of: PasteLine
        var asked = 0

        init(_ of: PasteLine) { self.of = of }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            // The editor of a secret does not ask first: what came in is what differs.
            let start = field.stringValue.commonPrefix(with: of.text), rest = field.stringValue.dropFirst(start.count)
            let end = String(rest.reversed()).commonPrefix(with: String(of.text.dropFirst(start.count).reversed()))
            guard takes(String(rest.dropLast(end.count))) else { return }
            // The end of its line, copied with it, is no part of a value.
            if field.stringValue.contains(where: \.isNewline) { field.stringValue.removeAll(where: \.isNewline) }
            of.text = field.stringValue
        }

        func controlTextDidEndEditing(_ note: Notification) { of.focus(false) }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            of.enter()
            return true
        }

        func takes(_ text: String?) -> Bool {
            guard let text, of.holds(text) else { return true }
            of.paste(text)
            return false
        }
    }

    private static func began(_ field: NSTextField) {
        (field.currentEditor() as? NSTextView)?.insertionPointColor = NSColor(Ink.fg.color())
        // Not while the view is being drawn.
        DispatchQueue.main.async { [weak field] in
            guard let field else { return }
            (field.delegate as? Coordinator)?.of.focus(true)
            // With its name over it and what the folder says under it.
            NSAnimationContext.runAnimationGroup { $0.allowsImplicitAnimation = true; field.scrollToVisible(field.bounds.insetBy(dx: 0, dy: -56)) }
        }
    }

    /// The field's editor asks it before anything changes, a paste with its lines still in it. By the
    /// name AppKit calls: the one Swift would give it is never asked.
    private final class Line: NSTextField {
        override func becomeFirstResponder() -> Bool {
            defer { PasteLine.began(self) }
            return super.becomeFirstResponder()
        }
        @objc(textView:shouldChangeTextInRange:replacementString:) func textView(_ editor: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool { (delegate as? Coordinator)?.takes(text) ?? true }
    }

    private final class Dots: NSSecureTextField {
        override func becomeFirstResponder() -> Bool {
            defer { PasteLine.began(self) }
            return super.becomeFirstResponder()
        }
        @objc(textView:shouldChangeTextInRange:replacementString:) func textView(_ editor: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool { (delegate as? Coordinator)?.takes(text) ?? true }
    }
}
#else
import UIKit

extension PasteLine: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Line {
        let field = Line()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.textColor = UIColor(Ink.fg.color())
        field.tintColor = UIColor(Ink.fg.color())
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        field.returnKeyType = .next
        field.adjustsFontForContentSizeCategory = true
        field.font = UIFontMetrics(forTextStyle: .callout).scaledFont(for: .monospacedSystemFont(ofSize: 16, weight: .regular))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: Line, context: Context) {
        let one = context.coordinator
        one.of = self
        field.of = self
        if field.text != text { field.text = text }
        if field.isSecureTextEntry != secure { field.isSecureTextEntry = secure }
        field.attributedPlaceholder = NSAttributedString(string: prompt, attributes: [.foregroundColor: UIColor(Ink.fgSubtle.color())])
        field.accessibilityLabel = label
        guard one.asked != asked else { return }
        one.asked = asked
        guard asked > 0 else { return } // another field is asked now
        DispatchQueue.main.async { field.becomeFirstResponder() }
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var of: PasteLine
        var asked = 0

        init(_ of: PasteLine) { self.of = of }

        @objc func changed(_ field: UITextField) { of.text = field.text ?? "" }
        func textFieldDidBeginEditing(_ field: UITextField) { of.focus(true) }
        func textFieldDidEndEditing(_ field: UITextField) { of.focus(false) }
        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            of.enter()
            return false
        }
    }

    final class Line: UITextField {
        var of: PasteLine?

        override func paste(_ sender: Any?) {
            guard let text = UIPasteboard.general.string, let of, of.holds(text) else { return super.paste(sender) }
            of.paste(text)
        }
    }
}
#endif
