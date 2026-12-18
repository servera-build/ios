#if os(macOS)
import AppKit
import SwiftUI

/// What the editor shares with the bar under it: the variable names to offer after process.env.
/// and its kin, and a way to put text where the caret is.
@MainActor @Observable
final class FnEditorBridge {
    var suggestions: [String] = []
    @ObservationIgnored weak var textView: NSTextView?
    @ObservationIgnored var completing: NSRange?
    /// A file just added: the caret goes into it as it shows.
    @ObservationIgnored var focusWhenShown = false

    func accept(_ name: String) {
        guard let textView, let range = completing else { return }
        replace(range, with: name, in: textView)
    }

    func insert(_ text: String) {
        guard let textView else { return }
        replace(textView.selectedRange(), with: text, in: textView)
    }

    func endEditing() {
        textView?.window?.makeFirstResponder(nil)
    }

    private func replace(_ range: NSRange, with text: String, in textView: NSTextView) {
        guard textView.shouldChangeText(in: range, replacementString: text) else { return }
        textView.textStorage?.replaceCharacters(in: range, with: text)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location + (text as NSString).length, length: 0))
    }
}

/// A function file's editor (CodeEditor.tsx), as the iPhone's: monospaced, line numbers in a
/// gutter, the dashboard's syntax colours, no substitutions, a new line keeps the indent of the
/// one before. On the Mac it is an NSTextView with a ruler for the numbers.
struct FnEditor: NSViewRepresentable {
    let path: String
    @Binding var text: String
    let readOnly: Bool
    let variables: [String]
    let indent: String
    let bridge: FnEditorBridge

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let view = scroll.documentView as! NSTextView
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.font = FnSyntax.font
        view.typingAttributes = FnSyntax.base
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.smartInsertDeleteEnabled = false
        view.isRichText = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.textContainerInset = NSSize(width: 6, height: 12)
        view.setAccessibilityIdentifier("code-editor")
        let ruler = FnRuler(textView: view)
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        context.coordinator.ruler = ruler
        bridge.textView = view
        context.coordinator.show(path: path, text: text, in: view)
        view.isEditable = !readOnly
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        view.isEditable = !readOnly
        if coordinator.path != path || view.string != text {
            coordinator.show(path: path, text: text, in: view)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: FnEditor
        var path = ""
        weak var ruler: FnRuler?

        init(_ parent: FnEditor) { self.parent = parent }

        func show(path: String, text: String, in view: NSTextView) {
            let fileChanged = self.path != path
            self.path = path
            let selection = view.selectedRange()
            view.string = text
            if let storage = view.textStorage { FnSyntax.highlight(storage, path: path) }
            view.typingAttributes = FnSyntax.base
            ruler?.needsDisplay = true
            if fileChanged {
                view.undoManager?.removeAllActions()
                view.scrollToBeginningOfDocument(nil)
                view.setSelectedRange(NSRange(location: 0, length: 0))
                if parent.bridge.focusWhenShown, !parent.readOnly {
                    parent.bridge.focusWhenShown = false
                    DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
                }
            } else if selection.location + selection.length <= (view.string as NSString).length {
                view.setSelectedRange(selection)
            }
            complete(view)
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            let selection = view.selectedRange()
            if let storage = view.textStorage { FnSyntax.highlight(storage, path: path) }
            view.setSelectedRange(selection)
            view.typingAttributes = FnSyntax.base
            ruler?.needsDisplay = true
            parent.text = view.string
            complete(view)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            ruler?.needsDisplay = true
            complete(view)
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.bridge.suggestions = []
        }

        /// A new line keeps the indent of the one it breaks; tab types the file's indent.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertTab(_:)) {
                if parent.bridge.completing != nil, let first = parent.bridge.suggestions.first {
                    parent.bridge.accept(first)
                } else {
                    parent.bridge.insert(parent.indent)
                }
                return true
            }
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let source = textView.string as NSString
            let caret = textView.selectedRange()
            let line = source.lineRange(for: NSRange(location: caret.location, length: 0))
            let before = source.substring(with: NSRange(location: line.location, length: caret.location - line.location))
            let indent = String(before.prefix { $0 == " " || $0 == "\t" })
            guard !indent.isEmpty else { return false }
            parent.bridge.insert("\n" + indent)
            return true
        }

        private func complete(_ textView: NSTextView) {
            let bridge = parent.bridge
            let caret = textView.selectedRange()
            guard textView.window?.firstResponder === textView, caret.length == 0, !parent.variables.isEmpty else {
                bridge.completing = nil
                if !bridge.suggestions.isEmpty { bridge.suggestions = [] }
                return
            }
            let source = textView.string as NSString
            let start = max(0, caret.location - 80)
            let before = source.substring(with: NSRange(location: start, length: caret.location - start))
            guard let match = Self.trigger.firstMatch(in: before, range: NSRange(location: 0, length: (before as NSString).length)) else {
                bridge.completing = nil
                if !bridge.suggestions.isEmpty { bridge.suggestions = [] }
                return
            }
            let typed = (before as NSString).substring(with: match.range(at: 1))
            bridge.completing = NSRange(location: caret.location - (typed as NSString).length, length: (typed as NSString).length)
            let matches = parent.variables.filter { typed.isEmpty || ($0.lowercased().hasPrefix(typed.lowercased()) && $0 != typed) }
            if bridge.suggestions != matches { bridge.suggestions = matches }
        }

        private static let trigger = try! NSRegularExpression(
            pattern: #"(?:process\.env\.|Bun\.env\.|Deno\.env\.get\(["']|os\.environ\[["']|os\.environ\.get\(["']|os\.getenv\(["']|os\.Getenv\("|getenv\(["']|\$_ENV\[["'])(\w*)$"#)
    }
}

/// The editor's gutter: each line's number beside its first row, the caret's line brighter.
final class FnRuler: NSRulerView {
    private weak var textView: NSTextView?

    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 40
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView, let layout = textView.layoutManager, let container = textView.textContainer else { return }
        let source = textView.string as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let caret = textView.selectedRange().location
        let visible = textView.visibleRect
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let firstChar = layout.characterIndexForGlyph(at: glyphs.location)
        // The number of the first visible line: the new lines before it, plus one.
        var number = 1
        source.enumerateSubstrings(in: NSRange(location: 0, length: firstChar), options: [.byLines, .substringNotRequired]) { _, _, _, _ in number += 1 }
        if firstChar == 0 { number = 1 }
        let caretLine = source.substring(to: min(caret, source.length)).reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
        let digits = max(2, String(source.components(separatedBy: "\n").count).count)
        let width = CGFloat(digits) * 8 + 18
        if abs(ruleThickness - width) > 0.5 { ruleThickness = width }
        let inset = textView.textContainerInset.height
        func draw(_ n: Int, y: CGFloat, height: CGFloat) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: n == caretLine ? FnSyntax.text : FnSyntax.subtle,
            ]
            let label = "\(n)" as NSString
            let size = label.size(withAttributes: attributes)
            let point = convert(NSPoint(x: 0, y: y + inset), from: textView)
            label.draw(at: NSPoint(x: ruleThickness - 8 - size.width, y: point.y + (height - size.height) / 2), withAttributes: attributes)
        }
        var index = glyphs.location
        while index < NSMaxRange(glyphs) {
            var lineRange = NSRange()
            let fragment = layout.lineFragmentRect(forGlyphAt: index, effectiveRange: &lineRange)
            let charStart = layout.characterIndexForGlyph(at: lineRange.location)
            if charStart == 0 || source.character(at: charStart - 1) == 10 {
                draw(number, y: fragment.minY, height: fragment.height)
                number += 1
            }
            index = NSMaxRange(lineRange)
        }
        let extra = layout.extraLineFragmentRect
        if extra.height > 0 { draw(number, y: extra.minY, height: extra.height) }
    }
}
#endif
