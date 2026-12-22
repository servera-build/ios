#if os(macOS)
import AppKit
import SwiftUI

/// What the page has of its editor: the variable names to offer after process.env. and its kin and where
/// the caret is, a way to put text there, the search, and the way to a line.
@MainActor @Observable
final class FnEditorBridge {
    var suggestions: [String] = [] { didSet { chosen = 0 } }
    /// The one Return or Tab takes.
    var chosen = 0
    /// Under the caret, from the editor's top left.
    var caret = CGPoint.zero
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

    func endEditing() { textView?.window?.makeFirstResponder(nil) }

    // MARK: The search in this file

    private(set) var finding = false
    var word = "" { didSet { if word != oldValue { look(from: textView?.selectedRange().location ?? 0) } } }
    private(set) var found: [NSRange] = []
    private(set) var current = 0

    /// Opens the search, for the selected word when there is one.
    func find() {
        guard let textView else { return }
        let picked = textView.selectedRange()
        let text = (textView.string as NSString).substring(with: picked)
        finding = true
        if picked.length > 0, !text.contains("\n") { word = text }
        look(from: picked.location)
    }

    func stopFinding() {
        guard finding else { return }
        finding = false
        found = []
        paint()
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    func next(_ by: Int) {
        guard !found.isEmpty else { return }
        current = (current + by + found.count) % found.count
        paint()
        textView?.setSelectedRange(found[current])
        textView?.scrollRangeToVisible(found[current])
    }

    /// Looks for the word again: it, or the text, is another.
    func look(from place: Int? = nil) {
        guard finding, let textView else { return }
        let source = textView.string as NSString, from = place ?? (found.indices.contains(current) ? found[current].location : 0)
        var hits: [NSRange] = [], at = 0
        while !word.isEmpty, at < source.length, hits.count < 5000 {
            let hit = source.range(of: word, options: .caseInsensitive, range: NSRange(location: at, length: source.length - at))
            guard hit.location != NSNotFound else { break }
            hits.append(hit)
            at = NSMaxRange(hit)
        }
        found = hits
        current = hits.firstIndex { $0.location >= from } ?? 0
        paint()
        if place != nil, let hit = hits.isEmpty ? nil : hits[current] { textView.scrollRangeToVisible(hit) }
    }

    private func paint() {
        guard let textView, let layout = textView.layoutManager else { return }
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: (textView.string as NSString).length))
        for (i, hit) in found.enumerated() {
            layout.addTemporaryAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(i == current ? 0.55 : 0.2), forCharacterRange: hit)
        }
    }

    /// Shows a line, the caret at its column, both from 1.
    func go(line: Int, column: Int) {
        guard let textView else { return }
        let range = textView.string.lineRange(line, column)
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        textView.showFindIndicator(for: (textView.string as NSString).lineRange(for: range))
    }

    private func replace(_ range: NSRange, with text: String, in textView: NSTextView) {
        guard textView.shouldChangeText(in: range, replacementString: text) else { return }
        textView.textStorage?.replaceCharacters(in: range, with: text)
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location + (text as NSString).length, length: 0))
    }
}

/// A function file's editor, as the iPhone's: monospaced, line numbers in a gutter, the dashboard's
/// syntax colours, no substitutions, a new line keeps the indent of the one before.
struct FnEditor: NSViewRepresentable {
    let path: String
    @Binding var text: String
    let readOnly: Bool
    let variables: [String]
    let indent: String
    let bridge: FnEditorBridge

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = FnMacTextView.make()
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        // The last line can stand clear of what floats at the foot.
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 80, right: 0)
        view.autoresizingMask = [.width]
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
        view.insertionPointColor = FnSyntax.text
        view.textContainerInset = NSSize(width: 0, height: 8)
        view.setAccessibilityIdentifier("code-editor")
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

        init(_ parent: FnEditor) { self.parent = parent }

        func show(path: String, text: String, in view: NSTextView) {
            let fileChanged = self.path != path
            self.path = path
            let selection = view.selectedRange()
            view.string = text
            if let storage = view.textStorage { FnSyntax.highlight(storage, path: path) }
            view.typingAttributes = FnSyntax.base
            view.needsDisplay = true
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
            // While a view is updated, what others read of the bridge must stay as it is.
            if parent.bridge.finding { Task { parent.bridge.look() } }
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            let selection = view.selectedRange()
            if let storage = view.textStorage { FnSyntax.highlight(storage, path: path) }
            view.setSelectedRange(selection)
            view.typingAttributes = FnSyntax.base
            view.needsDisplay = true
            parent.text = view.string
            parent.bridge.look()
            complete(view)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            view.needsDisplay = true
            complete(view)
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.bridge.suggestions = []
        }

        private static let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "`": "`"]
        private static let closers: Set<String> = [")", "]", "}", "\"", "'", "`"]

        /// Brackets and quotes close themselves, and typing the closer that is already next steps
        /// over it.
        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
            guard let text, (text as NSString).length == 1, !parent.readOnly,
                  textView.window?.firstResponder === textView else { return true }
            let source = textView.string as NSString
            let next = range.location + range.length < source.length
                ? source.substring(with: NSRange(location: range.location + range.length, length: 1)) : ""
            let previous = range.location > 0 ? source.substring(with: NSRange(location: range.location - 1, length: 1)) : ""
            if range.length == 0, Self.closers.contains(text), next == text {
                textView.setSelectedRange(NSRange(location: range.location + 1, length: 0))
                return false
            }
            guard let close = Self.pairs[text] else { return true }
            let isQuote = close == text
            let word = CharacterSet.alphanumerics
            // A quote inside a word is an apostrophe; nothing pairs before a word character.
            if let scalar = next.unicodeScalars.first, word.contains(scalar) { return true }
            if isQuote, let scalar = previous.unicodeScalars.first, word.contains(scalar) { return true }
            let selected = source.substring(with: range)
            let replacement = text + selected + close
            guard textView.shouldChangeText(in: range, replacementString: replacement) else { return false }
            textView.textStorage?.replaceCharacters(in: range, with: replacement)
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: range.location + 1, length: (selected as NSString).length))
            return false
        }

        /// A new line keeps the indent of the one it breaks; tab types the file's indent.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertTab(_:)) {
                if !accept() {
                    parent.bridge.insert(parent.indent)
                }
                return true
            }
            let bridge = parent.bridge
            if bridge.finding, bridge.suggestions.isEmpty, selector == #selector(NSResponder.cancelOperation(_:)) {
                bridge.stopFinding()
                return true
            }
            if !bridge.suggestions.isEmpty {
                switch selector {
                case #selector(NSResponder.moveDown(_:)): bridge.chosen = min(bridge.chosen + 1, bridge.suggestions.count - 1); return true
                case #selector(NSResponder.moveUp(_:)): bridge.chosen = max(bridge.chosen - 1, 0); return true
                case #selector(NSResponder.cancelOperation(_:)): bridge.suggestions = []; return true
                case #selector(NSResponder.insertNewline(_:)): return accept()
                default: break
                }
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

        private func accept() -> Bool {
            let bridge = parent.bridge
            guard bridge.completing != nil, bridge.suggestions.indices.contains(bridge.chosen) else { return false }
            bridge.accept(bridge.suggestions[bridge.chosen])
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
            if !matches.isEmpty, let window = textView.window, let scroll = textView.enclosingScrollView {
                let screen = textView.firstRect(forCharacterRange: NSRange(location: bridge.completing?.location ?? caret.location, length: 0), actualRange: nil)
                let point = scroll.convert(window.convertPoint(fromScreen: screen.origin), from: nil)
                bridge.caret = CGPoint(x: point.x, y: scroll.isFlipped ? point.y : scroll.bounds.height - point.y)
            }
        }

        private static let trigger = try! NSRegularExpression(
            pattern: #"(?:process\.env\.|Bun\.env\.|Deno\.env\.get\(["']|os\.environ\[["']|os\.environ\.get\(["']|os\.getenv\(["']|os\.Getenv\("|getenv\(["']|\$_ENV\[["'])(\w*)$"#)
    }
}

/// The editor's text view: TextKit 1, the text moved right of a gutter where each line's number
/// is drawn beside its first row, the caret's line brighter, so the numbers scroll with the text.
final class FnMacTextView: NSTextView {
    private var gutter: CGFloat = 40

    static func make() -> FnMacTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let view = FnMacTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400), textContainer: container)
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        return view
    }

    override var textContainerOrigin: NSPoint {
        let origin = super.textContainerOrigin
        return NSPoint(x: origin.x + gutter, y: origin.y)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitContainer()
    }

    private func fitContainer() {
        let width = max(80, frame.width - gutter - 14)
        if let container = textContainer, abs(container.size.width - width) > 0.5 {
            container.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        }
    }

    /// The bracket just before or at the caret, and the one that matches it, counting nesting.
    static func matchingBrackets(in source: NSString, at caret: Int) -> (Int, Int)? {
        let open: [unichar: unichar] = [40: 41, 91: 93, 123: 125]
        let close: [unichar: unichar] = [41: 40, 93: 91, 125: 123]
        for index in [caret - 1, caret] where index >= 0 && index < source.length {
            let c = source.character(at: index)
            if let partner = open[c] {
                var depth = 0
                var i = index + 1
                while i < source.length, i < index + 20_000 {
                    let d = source.character(at: i)
                    if d == c { depth += 1 } else if d == partner { if depth == 0 { return (index, i) }; depth -= 1 }
                    i += 1
                }
            } else if let partner = close[c] {
                var depth = 0
                var i = index - 1
                while i >= 0, i > index - 20_000 {
                    let d = source.character(at: i)
                    if d == c { depth += 1 } else if d == partner { if depth == 0 { return (i, index) }; depth -= 1 }
                    i -= 1
                }
            }
        }
        return nil
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layout = layoutManager, let container = textContainer else { return }
        let source = string as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let lines = source.length == 0 ? 1 : source.components(separatedBy: "\n").count
        let wanted = CGFloat(max(2, String(lines).count)) * 8 + 22
        if abs(wanted - gutter) > 0.5 {
            gutter = wanted
            fitContainer()
        }
        let caret = min(selectedRange().location, source.length)
        let caretLine = source.substring(to: caret).reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
        let origin = textContainerOrigin
        // The caret's line, faintly lit while typing.
        if window?.firstResponder === self, selectedRange().length == 0 {
            var band: NSRect?
            if caret == source.length, source.length == 0 || source.character(at: source.length - 1) == 10 {
                let extra = layout.extraLineFragmentRect
                if extra.height > 0 { band = extra }
            } else {
                let line = source.lineRange(for: NSRange(location: caret, length: 0))
                let glyphRange = layout.glyphRange(forCharacterRange: line, actualCharacterRange: nil)
                band = layout.boundingRect(forGlyphRange: glyphRange, in: container)
            }
            if let band {
                FnSyntax.text.withAlphaComponent(0.06).setFill()
                NSRect(x: gutter - 4, y: origin.y + band.minY, width: bounds.width - gutter + 4, height: band.height).fill()
            }
            // The bracket at the caret and its partner.
            if let pair = Self.matchingBrackets(in: source, at: caret) {
                FnSyntax.text.withAlphaComponent(0.16).setFill()
                for index in [pair.0, pair.1] {
                    let glyph = layout.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
                    let box = layout.boundingRect(forGlyphRange: glyph, in: container)
                    NSBezierPath(roundedRect: box.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1, dy: 0), xRadius: 2, yRadius: 2).fill()
                }
            }
        }
        let visible = NSRect(x: 0, y: rect.minY - origin.y, width: container.size.width, height: rect.height)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        // The other places a selected word appears.
        let picked = selectedRange()
        if picked.length > 0, picked.length <= 60 {
            let word = source.substring(with: picked)
            if word.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "$" }) {
                let shown = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                FnSyntax.text.withAlphaComponent(0.12).setFill()
                var from = shown.location
                while from < NSMaxRange(shown) {
                    let hit = source.range(of: word, options: .literal, range: NSRange(location: from, length: NSMaxRange(shown) - from))
                    guard hit.location != NSNotFound else { break }
                    if hit.location != picked.location {
                        let glyph = layout.glyphRange(forCharacterRange: hit, actualCharacterRange: nil)
                        let box = layout.boundingRect(forGlyphRange: glyph, in: container)
                        NSBezierPath(roundedRect: box.offsetBy(dx: origin.x, dy: origin.y), xRadius: 2, yRadius: 2).fill()
                    }
                    from = NSMaxRange(hit)
                }
            }
        }
        let firstChar = glyphs.length > 0 ? layout.characterIndexForGlyph(at: glyphs.location) : source.length
        var number = source.substring(to: min(firstChar, source.length)).reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
        func draw(_ n: Int, _ fragment: NSRect) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: n == caretLine ? FnSyntax.text : FnSyntax.subtle,
            ]
            let label = "\(n)" as NSString
            let size = label.size(withAttributes: attributes)
            let lineHeight = min(fragment.height, FnSyntax.font.ascender - FnSyntax.font.descender + FnSyntax.font.leading)
            label.draw(at: NSPoint(x: gutter - 10 - size.width, y: origin.y + fragment.minY + (lineHeight - size.height) / 2 + 1),
                       withAttributes: attributes)
        }
        var index = glyphs.location
        while index < NSMaxRange(glyphs) {
            var lineRange = NSRange()
            let fragment = layout.lineFragmentRect(forGlyphAt: index, effectiveRange: &lineRange)
            let start = layout.characterIndexForGlyph(at: lineRange.location)
            if start == 0 || source.character(at: start - 1) == 10 {
                draw(number, fragment)
                number += 1
            }
            index = NSMaxRange(lineRange)
        }
        let extra = layout.extraLineFragmentRect
        if extra.height > 0, extra.maxY >= visible.minY, extra.minY <= visible.maxY { draw(number, extra) }
    }
}
#endif
