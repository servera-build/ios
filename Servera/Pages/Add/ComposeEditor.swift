import SwiftUI
#if os(macOS)
import AppKit
private typealias NativeColor = NSColor
private typealias NativeFont = NSFont
#else
import UIKit
private typealias NativeColor = UIColor
private typealias NativeFont = UIFont
#endif

/// The Compose file as text, coloured as it is typed: the system's own text view, so undo, the
/// selection and a hardware keyboard work as anywhere. Long lines run on beside a pointer; under a
/// finger they wrap, and hang from where they began.
struct ComposeEditor: View {
    let text: String
    /// The line something is wrong on.
    let problemLine: Int?
    let hand: ComposeEditorHand
    /// `whole` when the text was pasted, not typed.
    let change: (_ text: String, _ whole: Bool) -> Void
    /// Escape: nothing more is typed here.
    let leave: () -> Void

    var body: some View {
        ComposeTextView(text: text, problemLine: problemLine, hand: hand, change: change, leave: leave)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Paste a Compose file, or a link to one").type(.body).foregroundStyle(.fgMuted)
                        .padding(.horizontal, ComposeInk.inset.width).padding(.vertical, ComposeInk.inset.height - 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// Moves the caret from outside: to the line a sentence is about.
@MainActor
final class ComposeEditorHand {
    fileprivate weak var view: ComposeTextField?

    func focus() {
        #if os(macOS)
        view?.window?.makeFirstResponder(view)
        #else
        view?.becomeFirstResponder()
        #endif
    }

    /// Gives the keyboard back to the page.
    func release() {
        #if os(macOS)
        view?.window?.makeFirstResponder(nil)
        #else
        view?.resignFirstResponder()
        #endif
    }

    /// Puts the caret at the start of what a line says, with the line in the middle.
    func show(line: Int) {
        guard let view else { return }
        let whole = view.whole
        var start = 0
        for _ in 1..<max(line, 1) { start = NSMaxRange(whole.paragraphRange(for: NSRange(location: min(start, whole.length), length: 0))) }
        let said = whole.rangeOfCharacter(from: CharacterSet.whitespaces.inverted, range: NSRange(location: min(start, whole.length), length: whole.length - min(start, whole.length)))
        let caret = NSRange(location: said.location == NSNotFound ? min(start, whole.length) : said.location, length: 0)
        focus()
        #if os(macOS)
        view.setSelectedRange(caret)
        #else
        view.selectedRange = caret
        #endif
        view.reveal(line, centred: true)
    }
}

// MARK: - Editing

/// The few keys a file needs (editing.ts): Tab and Shift-Tab move lines, Return keeps the indentation.
private enum ComposeKeys {
    struct Edit { let range: NSRange; let text: String; let selection: NSRange }

    /// What Return writes, when it is more than a new line.
    static func newline(_ text: NSString, at range: NSRange) -> String? {
        let start = text.lineRange(for: NSRange(location: range.location, length: 0)).location
        let before = text.substring(with: NSRange(location: start, length: range.location - start))
        let indent = String(before.prefix { $0 == " " || $0 == "\t" }) + (Pattern.has(#":\s*$"#, before) ? "  " : "")
        return indent.isEmpty ? nil : "\n" + indent
    }

    static func tab(_ text: NSString, at range: NSRange, back: Bool) -> Edit? {
        if range.length == 0, !back { return Edit(range: range, text: "  ", selection: NSRange(location: range.location + 2, length: 0)) }
        let start = text.lineRange(for: NSRange(location: range.location, length: 0)).location
        let picked = NSRange(location: start, length: NSMaxRange(range) - start), old = text.substring(with: picked)
        let moved = old.components(separatedBy: "\n").map { line in
            back ? String(line.dropFirst(min(2, line.prefix { $0 == " " }.count))) : line.isEmpty ? line : "  " + line
        }.joined(separator: "\n")
        guard moved != old else { return nil }
        let new = (moved as NSString).length
        let selection = range.length > 0 ? NSRange(location: start, length: new) : NSRange(location: max(start, range.location + new - picked.length), length: 0)
        return Edit(range: picked, text: moved, selection: selection)
    }
}

// MARK: - Colours

/// How the text looks: keys, strings, numbers, literals, comments, and the ${VARIABLES} the import asks
/// for. It reads YAML closely enough for a Compose file.
private enum ComposeInk {
    static let inset = CGSize(width: 20, height: 16)
    #if os(macOS)
    static var size: CGFloat { TypeStep.caption.points }
    static var line: CGFloat { 20 }
    #else
    static var size: CGFloat { UIFontMetrics(forTextStyle: .footnote).scaledValue(for: 14) }
    static var line: CGFloat { UIFontMetrics(forTextStyle: .footnote).scaledValue(for: 22) }
    #endif

    private static func native(_ ink: Ink) -> NativeColor { NativeColor(ink.color(on: .pane)) }
    static let fg = native(.fg), problem = native(.dangerSoft)
    private static let key = native(.syntaxType), string = native(.syntaxString), number = native(.syntaxNumber), literal = native(.syntaxLiteral),
                       quiet = native(.fgSubtle), variable = native(.warning)

    static func base() -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line
        paragraph.maximumLineHeight = line
        let font = NativeFont.monospacedSystemFont(ofSize: size, weight: .regular)
        #if os(macOS)
        let rise = 1.0
        #else
        // The taller line stands its letters in the middle, as the caret does.
        let rise = (line - font.lineHeight) / 2
        #endif
        return [.font: font, .foregroundColor: fg, .paragraphStyle: paragraph, .baselineOffset: rise]
    }

    private static func italic() -> NativeFont {
        let regular = NativeFont.monospacedSystemFont(ofSize: size, weight: .regular)
        #if os(macOS)
        return NSFontManager.shared.convert(regular, toHaveTrait: .italicFontMask)
        #else
        return regular.fontDescriptor.withSymbolicTraits([.traitItalic, .traitMonoSpace]).map { UIFont(descriptor: $0, size: size) } ?? regular
        #endif
    }

    private static let keyed = #"^((?:"[^"]*"|'[^']*'|[^\s#'"\-\[\]{},][^:#]*?|-(?=\S)[^:#]*?))(\s*)(:)(?=\s|$)"#
    private static let token = #"(\s#.*$)|("(?:[^"\\]|\\.)*"?)|('(?:[^']|'')*'?)|(\$\{[^}]*\}?)|([&*][\w.-]+)|(<<)|(?:^|(?<=[\s,\[{]))(-?\d+(?:\.\d+)?(?=[\s,\]}]|$))|(?:^|(?<=[\s,\[{]))(true|false|null|yes|no|on|off|~)(?=[\s,\]}]|$)|([\[\]{},])"#

    /// Colours the lines a range touches.
    static func paint(_ storage: NSTextStorage, _ range: NSRange) {
        let whole = storage.string as NSString
        let lines = whole.lineRange(for: NSIntersectionRange(range, NSRange(location: 0, length: whole.length)))
        let base = base(), italic = italic()
        storage.beginEditing()
        storage.setAttributes(base, range: lines)
        var at = lines.location
        while at < NSMaxRange(lines) {
            let line = whole.lineRange(for: NSRange(location: at, length: 0))
            paint(storage, whole.substring(with: line).trimmingCharacters(in: .newlines), at: line, base: base, italic: italic)
            at = NSMaxRange(line)
        }
        storage.endEditing()
    }

    private static func paint(_ storage: NSTextStorage, _ line: String, at whole: NSRange, base: [NSAttributedString.Key: Any], italic: NativeFont) {
        let text = line as NSString
        func ink(_ range: NSRange, _ color: NativeColor, _ font: NativeFont? = nil) {
            guard range.location != NSNotFound, range.length > 0 else { return }
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            if let font { attributes[.font] = font }
            storage.addAttributes(attributes, range: NSRange(location: whole.location + range.location, length: range.length))
        }
        var at = 0
        while at < text.length, text.character(at: at) == 32 { at += 1 }
        #if os(iOS)
        if let paragraph = (base[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle, let font = base[.font] as? UIFont {
            paragraph.headIndent = CGFloat(min(at, 12) + 2) * ("0" as NSString).size(withAttributes: [.font: font]).width
            paragraph.lineBreakMode = .byWordWrapping
            storage.addAttribute(.paragraphStyle, value: paragraph, range: whole)
        }
        #endif
        if at < text.length, text.character(at: at) == 35 { return ink(NSRange(location: at, length: text.length - at), quiet, italic) }
        // The dashes of a list, one in another too.
        while at < text.length, text.character(at: at) == 45, at + 1 >= text.length || text.character(at: at + 1) == 32 {
            ink(NSRange(location: at, length: 1), quiet)
            at += 1
            while at < text.length, text.character(at: at) == 32 { at += 1 }
        }
        var rest = NSRange(location: at, length: text.length - at)
        if let m = Pattern.regex(keyed).firstMatch(in: line, range: rest) {
            ink(m.range(at: 1), key)
            ink(m.range(at: 3), quiet)
            rest = NSRange(location: NSMaxRange(m.range), length: text.length - NSMaxRange(m.range))
        }
        let inks: [NativeColor?] = [nil, quiet, string, string, variable, literal, literal, number, literal, quiet]
        for m in Pattern.regex(token, caseless: true).matches(in: line, options: [.withTransparentBounds], range: rest) {
            guard let group = (1..<inks.count).first(where: { m.range(at: $0).location != NSNotFound }), let color = inks[group] else { continue }
            ink(m.range(at: group), color, group == 1 ? italic : nil)
            if group == 2 || group == 3 {
                for v in Pattern.regex(#"\$\{[^}]*\}?"#).matches(in: line, range: m.range(at: group)) { ink(v.range, variable) }
            }
        }
    }
}

// MARK: - The Mac's text view

#if os(macOS)
private struct ComposeTextView: NSViewRepresentable {
    let text: String
    let problemLine: Int?
    let hand: ComposeEditorHand
    let change: (String, Bool) -> Void
    let leave: () -> Void

    func makeCoordinator() -> ComposeTyping { ComposeTyping() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let view = ComposeTextField()
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainerInset = ComposeInk.inset
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.insertionPointColor = ComposeInk.fg
        view.typingAttributes = ComposeInk.base()
        view.setAccessibilityLabel("Compose file")
        view.setAccessibilityIdentifier("compose-file")
        scroll.documentView = view
        hand.view = view
        context.coordinator.take(self)
        view.put(text)
        return scroll
    }

    /// As much as it is given: the text scrolls inside, it never asks the window to grow.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 320, height: proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 240)
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? ComposeTextField else { return }
        context.coordinator.take(self)
        context.coordinator.update(view, text: text, problemLine: problemLine)
    }
}

private final class ComposeTyping: NSObject, NSTextViewDelegate {
    private var change: (String, Bool) -> Void = { _, _ in }
    private var leave: () -> Void = {}
    private var edited: NSRange?
    private var putting = false
    private var typed = false

    @MainActor func take(_ from: ComposeTextView) { change = from.change; leave = from.leave }

    @MainActor func update(_ view: ComposeTextField, text: String, problemLine: Int?) {
        if view.string != text {
            putting = true
            view.put(text)
            putting = false
            typed = false
        }
        guard view.problemLine != problemLine else { return }
        view.problemLine = problemLine
        view.needsDisplay = true
        // Whoever types keeps their place.
        if let problemLine, !typed { view.reveal(problemLine, centred: false) }
    }

    func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        edited = NSRange(location: range.location, length: ((text ?? "") as NSString).length)
        return true
    }

    func textDidChange(_ note: Notification) {
        MainActor.assumeIsolated {
            guard let view = note.object as? ComposeTextField, let storage = view.textStorage else { return }
            let all = NSRange(location: 0, length: storage.length)
            ComposeInk.paint(storage, view.undoManager?.isUndoing == true || view.undoManager?.isRedoing == true ? all : edited ?? all)
            edited = nil
            view.typingAttributes = ComposeInk.base()
            guard !putting else { return }
            typed = !view.pasting
            change(view.string, view.pasting)
        }
    }

    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        let text = view.string as NSString, range = view.selectedRange()
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            guard let line = ComposeKeys.newline(text, at: range) else { return false }
            view.insertText(line, replacementRange: range)
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            guard let edit = ComposeKeys.tab(text, at: range, back: selector == #selector(NSResponder.insertBacktab(_:))) else { return true }
            view.insertText(edit.text, replacementRange: edit.range)
            view.setSelectedRange(edit.selection)
        case #selector(NSResponder.cancelOperation(_:)):
            leave()
        default: return false
        }
        return true
    }
}

private final class ComposeTextField: NSTextView {
    var problemLine: Int?
    private(set) var pasting = false
    var whole: NSString { string as NSString }

    override func paste(_ sender: Any?) {
        pasting = true
        pasteAsPlainText(sender)
        pasting = false
    }

    /// A file is for the page to take; a text view would write down its name.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }

    /// Another text in its place; undo brings the old one back.
    func put(_ text: String) {
        let all = NSRange(location: 0, length: whole.length)
        guard shouldChangeText(in: all, replacementString: text) else { return }
        textStorage?.replaceCharacters(in: all, with: text)
        didChangeText()
        setSelectedRange(NSRange(location: 0, length: 0))
        enclosingScrollView?.contentView.scroll(to: .zero)
    }

    private func band(_ line: Int) -> NSRect {
        NSRect(x: 0, y: textContainerOrigin.y + CGFloat(line - 1) * ComposeInk.line, width: max(bounds.width, enclosingScrollView?.bounds.width ?? 0), height: ComposeInk.line)
    }

    func reveal(_ line: Int, centred: Bool) {
        layoutManager?.ensureLayout(for: textContainer!)
        sizeToFit()
        let room = enclosingScrollView?.bounds.height ?? 0
        scrollToVisible(band(line).insetBy(dx: 0, dy: centred ? min(0, (ComposeInk.line - room) / 2) : -48))
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let problemLine else { return }
        ComposeInk.problem.setFill()
        band(problemLine).fill(using: .sourceOver)
    }
}

// MARK: - The iPhone's text view

#else
private struct ComposeTextView: UIViewRepresentable {
    let text: String
    let problemLine: Int?
    let hand: ComposeEditorHand
    let change: (String, Bool) -> Void
    let leave: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    func makeCoordinator() -> ComposeTyping { ComposeTyping() }

    func makeUIView(context: Context) -> ComposeTextField {
        // The first text system measures its lines when asked, which the mark behind one needs. It is put
        // together by hand: init(usingTextLayoutManager:) leaves the class's own properties empty.
        let storage = NSTextStorage(), manager = NSLayoutManager(), container = NSTextContainer(size: .zero)
        container.widthTracksTextView = true
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        let view = ComposeTextField(frame: .zero, textContainer: container)
        view.backgroundColor = .clear
        view.textContainer.lineFragmentPadding = 0
        view.textContainerInset = UIEdgeInsets(top: ComposeInk.inset.height, left: ComposeInk.inset.width, bottom: ComposeInk.inset.height, right: ComposeInk.inset.width)
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.keyboardType = .asciiCapable
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.tintColor = ComposeInk.fg
        view.typingAttributes = ComposeInk.base()
        view.accessibilityLabel = "Compose file"
        view.accessibilityIdentifier = "compose-file"
        view.delegate = context.coordinator
        view.layoutManager.delegate = context.coordinator
        hand.view = view
        context.coordinator.take(self)
        context.coordinator.textSize = textSize
        view.put(text)
        return view
    }

    func updateUIView(_ view: ComposeTextField, context: Context) {
        context.coordinator.take(self)
        if context.coordinator.textSize != textSize { context.coordinator.textSize = textSize; view.put(view.text) }
        context.coordinator.update(view, text: text, problemLine: problemLine)
    }
}

private final class ComposeTyping: NSObject, UITextViewDelegate, NSLayoutManagerDelegate {
    var textSize: DynamicTypeSize?
    private var change: (String, Bool) -> Void = { _, _ in }
    private var edited: NSRange?
    private var typed = false

    @MainActor func take(_ from: ComposeTextView) { change = from.change }

    @MainActor func update(_ view: ComposeTextField, text: String, problemLine: Int?) {
        if view.text != text { view.put(text); typed = false }
        guard view.problemLine != problemLine else { return }
        view.problemLine = problemLine
        view.setNeedsLayout()
        if let problemLine, !typed { view.reveal(problemLine, centred: false) }
    }

    func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        let more = text == "\n" ? ComposeKeys.newline(view.text as NSString, at: range) : text == "\t" ? "  " : nil
        if let more, let start = view.position(from: view.beginningOfDocument, offset: range.location),
           let end = view.position(from: start, offset: range.length), let place = view.textRange(from: start, to: end) {
            view.replace(place, withText: more)
            return false
        }
        edited = NSRange(location: range.location, length: (text as NSString).length)
        return true
    }

    /// Lines break at spaces only, not inside ${NAME}, and never in what they are moved in by.
    nonisolated func layoutManager(_ manager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt at: Int) -> Bool {
        guard at > 0, let text = manager.textStorage?.string as NSString? else { return true }
        let line = text.lineRange(for: NSRange(location: at, length: 0)).location
        return text.character(at: at - 1) == 32 && (line..<at).contains { text.character(at: $0) != 32 }
    }

    func textViewDidChange(_ view: UITextView) {
        guard let view = view as? ComposeTextField, view.markedTextRange == nil else { return }
        let caret = view.selectedRange
        ComposeInk.paint(view.textStorage, edited ?? NSRange(location: 0, length: view.textStorage.length))
        edited = nil
        view.selectedRange = caret
        view.typingAttributes = ComposeInk.base()
        view.setNeedsLayout()
        typed = !view.pasting
        change(view.text, view.pasting)
    }
}

private final class ComposeTextField: UITextView {
    var problemLine: Int?
    private(set) var pasting = false
    private let mark = UIView()
    var whole: NSString { text as NSString }

    override func paste(_ sender: Any?) {
        guard let text = UIPasteboard.general.string, let place = selectedTextRange else { return }
        pasting = true
        replace(place, withText: text)
        pasting = false
    }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(outdent))]
    }

    @objc private func outdent() {
        guard let edit = ComposeKeys.tab(whole, at: selectedRange, back: true), let start = position(from: beginningOfDocument, offset: edit.range.location),
              let end = position(from: start, offset: edit.range.length), let place = textRange(from: start, to: end) else { return }
        replace(place, withText: edit.text)
        selectedRange = edit.selection
    }

    func put(_ new: String) {
        text = new
        ComposeInk.paint(textStorage, NSRange(location: 0, length: textStorage.length))
        typingAttributes = ComposeInk.base()
        selectedRange = NSRange(location: 0, length: 0)
        setNeedsLayout()
    }

    private func band(_ line: Int) -> CGRect? {
        var start = 0
        for _ in 1..<max(line, 1) { start = NSMaxRange(whole.lineRange(for: NSRange(location: min(start, whole.length), length: 0))) }
        guard start < whole.length else { return nil }
        let glyphs = layoutManager.glyphRange(forCharacterRange: whole.lineRange(for: NSRange(location: start, length: 0)), actualCharacterRange: nil)
        let box = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        return CGRect(x: 0, y: box.minY + textContainerInset.top, width: bounds.width, height: box.height)
    }

    func reveal(_ line: Int, centred: Bool) {
        layoutIfNeeded()
        guard let band = band(line) else { return }
        scrollRectToVisible(band.insetBy(dx: 0, dy: centred ? min(0, (band.height - bounds.height) / 2) : -48), animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        mark.isUserInteractionEnabled = false
        mark.backgroundColor = ComposeInk.problem
        if mark.superview == nil { insertSubview(mark, at: 0) }
        mark.frame = problemLine.flatMap(band) ?? .zero
    }
}
#endif
