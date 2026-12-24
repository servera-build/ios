#if os(iOS)
import SwiftUI
import UIKit

/// What the editor shares with the key bar above the keyboard: the variable names to offer after
/// process.env. and its kin, and a way to put text where the caret is.
@MainActor @Observable
final class FnEditorBridge {
    /// Names that complete what is being typed, in the order given (the function's own first).
    var suggestions: [String] = []
    @ObservationIgnored weak var textView: UITextView?
    @ObservationIgnored var completing: NSRange?
    /// A file just added: the caret goes into it as it shows.
    @ObservationIgnored var focusWhenShown = false

    /// Replaces the part of a name typed so far with the whole name.
    func accept(_ name: String) {
        guard let textView, let range = completing else { return }
        replace(range, with: name, in: textView)
    }

    /// Types text at the caret, as the keyboard would.
    func insert(_ text: String) {
        guard let textView else { return }
        replace(textView.selectedRange, with: text, in: textView)
    }

    func endEditing() {
        textView?.resignFirstResponder()
    }

    /// Opens the search in this file.
    func find() { textView?.findInteraction?.presentFindNavigator(showingReplace: false) }

    /// Shows a line, the caret at its column, both from 1.
    func go(line: Int, column: Int) {
        guard let textView else { return }
        let range = textView.text.lineRange(line, column)
        textView.becomeFirstResponder()
        textView.selectedRange = range
        textView.scrollRangeToVisible(NSRange(location: max(0, range.location - 200), length: min(range.location, 200) + 1))
        textView.scrollRangeToVisible(range)
    }

    private func replace(_ range: NSRange, with text: String, in textView: UITextView) {
        guard let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
              let end = textView.position(from: start, offset: range.length),
              let textRange = textView.textRange(from: start, to: end) else { return }
        textView.replace(textRange, withText: text)
    }
}

/// A function file's editor: monospaced, line numbers in a gutter, the dashboard's syntax colours, no
/// autocorrection or smart punctuation, a new line keeps the indent of the one before. Long lines wrap.
struct FnEditor: UIViewRepresentable {
    let path: String
    @Binding var text: String
    let readOnly: Bool
    let variables: [String]
    /// What the key bar's tab key types: the open file's indent.
    let indent: String
    let bridge: FnEditorBridge

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> FnCodeTextView {
        let view = FnCodeTextView.make()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.font = FnSyntax.font
        view.typingAttributes = FnSyntax.base
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.keyboardType = .asciiCapable
        view.inlinePredictionType = .no
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.isFindInteractionEnabled = true
        view.accessibilityIdentifier = "code-editor"
        view.inputAssistantItem.leadingBarButtonGroups = []
        view.inputAssistantItem.trailingBarButtonGroups = []
        bridge.textView = view
        context.coordinator.attachKeyBar(to: view)
        context.coordinator.show(path: path, text: text, in: view)
        view.isEditable = !readOnly
        return view
    }

    func updateUIView(_ view: FnCodeTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.isEditable = !readOnly
        coordinator.keyBar?.rootView = FnKeyBar(bridge: bridge, indent: indent)
        // Another file, or this one changed from outside (saved, then shown again): show it.
        if coordinator.path != path || coordinator.echo.isNews(text, to: view.text) {
            coordinator.show(path: path, text: text, in: view)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: FnEditor
        var echo = Echo()
        var path = ""
        var keyBar: UIHostingController<FnKeyBar>?

        init(_ parent: FnEditor) { self.parent = parent }

        /// The key bar rides on the keyboard, as the system's own bars do.
        func attachKeyBar(to view: UITextView) {
            let host = UIHostingController(rootView: FnKeyBar(bridge: parent.bridge, indent: parent.indent))
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = false
            host.safeAreaRegions = []
            let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 0, height: 52), inputViewStyle: .default)
            bar.allowsSelfSizing = false
            bar.addSubview(host.view)
            NSLayoutConstraint.activate([
                host.view.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
                host.view.topAnchor.constraint(equalTo: bar.topAnchor),
                host.view.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            ])
            view.inputAccessoryView = bar
            keyBar = host
        }

        func show(path: String, text: String, in view: FnCodeTextView) {
            let fileChanged = self.path != path
            self.path = path
            let selection = view.selectedRange
            view.text = text
            FnSyntax.highlight(view.textStorage, path: path)
            view.typingAttributes = FnSyntax.base
            view.linesChanged()
            if fileChanged {
                view.undoManager?.removeAllActions()
                view.setContentOffset(CGPoint(x: 0, y: -view.adjustedContentInset.top), animated: false)
                view.selectedRange = NSRange(location: 0, length: 0)
                if parent.bridge.focusWhenShown, !parent.readOnly {
                    parent.bridge.focusWhenShown = false
                    DispatchQueue.main.async { view.becomeFirstResponder() }
                }
            } else if selection.location + selection.length <= view.textStorage.length {
                view.selectedRange = selection
            }
            complete(view)
        }

        func textViewDidChange(_ textView: UITextView) {
            guard let view = textView as? FnCodeTextView else { return }
            // The colours again, keeping the caret where it is.
            let selection = view.selectedRange
            FnSyntax.highlight(view.textStorage, path: path)
            view.selectedRange = selection
            view.typingAttributes = FnSyntax.base
            view.linesChanged()
            echo.say(view.text)
            parent.text = view.text
            complete(view)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            (textView as? FnCodeTextView)?.caretMoved()
            complete(textView)
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            complete(textView)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.bridge.suggestions = []
        }

        /// A new line keeps the indent of the one it breaks.
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text == "\n" else { return true }
            let source = textView.text as NSString
            let line = source.lineRange(for: NSRange(location: range.location, length: 0))
            let before = source.substring(with: NSRange(location: line.location, length: range.location - line.location))
            let indent = String(before.prefix { $0 == " " || $0 == "\t" })
            guard !indent.isEmpty else { return true }
            parent.bridge.insert("\n" + indent)
            return false
        }

        /// Variable names after process.env., Bun.env., Deno.env.get(", os.environ[" and the like.
        private func complete(_ textView: UITextView) {
            let bridge = parent.bridge
            let caret = textView.selectedRange
            guard textView.isFirstResponder, caret.length == 0, !parent.variables.isEmpty else {
                bridge.completing = nil
                if !bridge.suggestions.isEmpty { bridge.suggestions = [] }
                return
            }
            let source = textView.text as NSString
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

/// The editor's text view: TextKit 1 with a layout manager that writes the line numbers in the
/// left inset, beside the lines they count, so they scroll with the text.
final class FnCodeTextView: UITextView {
    private var numbers: FnLineNumbers { layoutManager as! FnLineNumbers }
    /// The text view does not keep its storage when given its own container: this does.
    private var storage: NSTextStorage?

    static func make() -> FnCodeTextView {
        let storage = NSTextStorage()
        let layout = FnLineNumbers()
        layout.current = FnSyntax.text
        layout.others = FnSyntax.subtle
        layout.lineHeight = FnSyntax.font.lineHeight
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let view = FnCodeTextView(frame: .zero, textContainer: container)
        view.storage = storage
        // The page does not make room for the keyboard: the text does.
        NotificationCenter.default.addObserver(view, selector: #selector(keyboardMoves(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        view.textContainerInset = UIEdgeInsets(top: 8, left: 38, bottom: 88, right: 14)
        return view
    }

    @objc private func keyboardMoves(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, let window else { return }
        let top = convert(window.convert(end, from: window.screen.coordinateSpace), from: window).minY - contentOffset.y
        let covered = end.minY < window.screen.bounds.height ? max(0, bounds.height - top) : 0
        contentInset.bottom = covered
        verticalScrollIndicatorInsets.bottom = covered
    }

    /// The text changed: recount the lines and widen the inset if a digit was added.
    func linesChanged() {
        let source = text as NSString
        var starts = [0]
        var index = 0
        while index < source.length {
            let found = source.range(of: "\n", range: NSRange(location: index, length: source.length - index))
            guard found.location != NSNotFound else { break }
            starts.append(found.location + 1)
            index = found.location + 1
        }
        numbers.lineStarts = starts
        let digits = max(2, String(starts.count).count)
        let width = CGFloat(digits) * 8 + 22
        if textContainerInset.left != width { textContainerInset.left = width }
        caretMoved()
    }

    /// The caret's line number is drawn brighter.
    func caretMoved() {
        let line = numbers.line(at: selectedRange.location)
        guard line != numbers.caretLine else { return }
        numbers.caretLine = line
        numbers.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: textStorage.length))
        setNeedsDisplay()
    }
}

/// Draws each line's number at its first row, right-aligned in the inset left of the text.
final class FnLineNumbers: NSLayoutManager {
    var lineStarts: [Int] = [0]
    var caretLine = 0
    /// The editor's colours and line height, kept here: the layout manager draws outside the main
    /// actor's checks.
    var current: UIColor = .label
    var others: UIColor = .secondaryLabel
    var lineHeight: CGFloat = 16

    func line(at location: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= location { low = mid } else { high = mid - 1 }
        }
        return low + 1
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage else { return }
        let source = storage.string as NSString
        let font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        func draw(_ number: Int, top: CGFloat) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: number == caretLine ? current : others,
            ]
            let label = "\(number)" as NSString
            let size = label.size(withAttributes: attributes)
            let shift = (lineHeight - size.height) / 2
            label.draw(at: CGPoint(x: origin.x - 10 - size.width, y: origin.y + top + shift), withAttributes: attributes)
        }
        enumerateLineFragments(forGlyphRange: glyphsToShow) { fragment, _, _, glyphRange, _ in
            let start = self.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil).location
            guard start == 0 || source.character(at: start - 1) == 10 else { return }
            draw(self.line(at: start), top: fragment.minY)
        }
        // The empty last line after a final new line, or an empty file's only line.
        let extra = extraLineFragmentRect
        if extra.height > 0 { draw(lineStarts.count, top: extra.minY) }
    }
}

/// Above the keyboard while a file is edited: the variable names that complete what is typed, or else
/// the keys code needs that a phone's keyboard hides.
struct FnKeyBar: View {
    let bridge: FnEditorBridge
    let indent: String

    var body: some View {
        KeyRow {
            if bridge.suggestions.isEmpty {
                key("Tab") { bridge.insert(indent) }
                ForEach(["{", "}", "(", ")", "[", "]", "=", ";", ":", "\"", "'", "`", "/", "<", ">", "$"], id: \.self) { k in key(k) { bridge.insert(k) } }
            } else {
                ForEach(bridge.suggestions, id: \.self) { name in
                    Button { bridge.accept(name) } label: { Text(name).type(.caption, mono: true) }.buttonStyle(KeyCap()).accessibilityIdentifier("suggestion-\(name)")
                }
            }
        } hide: {
            bridge.endEditing()
        }
    }

    private func key(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(KeyCap())
    }
}
#endif
