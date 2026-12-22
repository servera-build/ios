import SwiftUI
#if os(macOS)
import AppKit
typealias CodeFont = NSFont
#else
import UIKit
typealias CodeFont = UIFont
#endif

/// What is written, for its colours and for what can be completed.
enum CodeKind: Equatable, Sendable {
    case plain, sql, redis, shell

    /// A comment, a string, a number, a word that is a value, a word of the language.
    private var pattern: String? {
        let string = #""(?:[^"\\\n]|\\.)*"?|'(?:[^'\\\n]|\\.)*'?"#, number = #"(?<![\w$.])-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#
        return switch self {
        case .plain: nil
        case .sql: #"(--[^\n]*|/\*[\s\S]*?(?:\*/|$))|('(?:[^']|'')*'?)|"# + "(\(number))" + #"|\b(true|false|null)\b|(?<![\w."])\b(\#(Self.sqlWords.joined(separator: "|")))\b"#
        case .redis: "(^#[^\\n]*)|(\(string))|(\(number))|(?!)(x)|(^\\s*[A-Za-z]+(?:\\.[A-Za-z]+)?)"
        case .shell: #"(//[^\n]*|/\*[\s\S]*?(?:\*/|$))|"# + "(\(string))|(\(number))" + #"|\b(true|false|null|undefined)\b|\b(\#(Self.shellWords.joined(separator: "|")))\b"#
        }
    }

    static let sqlWords = """
        select from where and or not in is as on join left right inner outer full cross lateral group by order having limit offset distinct all union intersect except with recursive \
        insert into values update set delete returning create alter drop table view index unique primary key foreign references constraint default check generated always identity if exists \
        case when then else end between like ilike similar asc desc nulls first last using explain analyze vacuum truncate begin commit rollback grant revoke cascade interval cast over \
        partition window filter for materialized concurrently show describe use database schema column add rename to replace temporary trigger function procedure language returns
        """.split(separator: " ").map(String.init)
    static let shellWords = ["db", "ObjectId", "ISODate", "NumberLong", "NumberInt", "NumberDecimal", "UUID", "Timestamp", "BinData", "MinKey", "MaxKey", "new", "const", "let", "function", "return"]

    private static let ready: [String: NSRegularExpression] = {
        var all: [String: NSRegularExpression] = [:]
        for kind in [CodeKind.sql, .redis, .shell] {
            all["\(kind)"] = try! NSRegularExpression(pattern: kind.pattern!, options: kind == .sql ? .caseInsensitive : kind == .redis ? .anchorsMatchLines : [])
        }
        return all
    }()

    @MainActor
    func paint(_ storage: NSTextStorage, font: CodeFont, mistake: NSRange?) {
        let all = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.setAttributes([.font: font, .foregroundColor: GridInk.fg, .paragraphStyle: Self.lines(font)], range: all)
        // Colours of a very long text would slow the typing.
        if storage.length < 60_000, let expression = Self.ready["\(self)"] {
            let inks = [GridInk.faint, CodeInk.string, CodeInk.number, CodeInk.literal, CodeInk.word]
            for match in expression.matches(in: storage.string, range: all) {
                for i in 1..<min(match.numberOfRanges, 6) where match.range(at: i).location != NSNotFound {
                    storage.addAttribute(.foregroundColor, value: inks[i - 1], range: match.range(at: i))
                }
            }
        }
        if let mistake, NSMaxRange(mistake) <= storage.length {
            storage.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue, .underlineColor: CodeInk.danger], range: mistake)
        }
        storage.endEditing()
    }

    @MainActor
    static func lines(_ font: CodeFont) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        return style
    }
}

@MainActor
enum CodeInk {
    static let string = GridColor(Ink.syntaxString.color()), number = GridColor(Ink.syntaxNumber.color())
    static let literal = GridColor(Ink.syntaxLiteral.color()), word = GridColor(Ink.syntaxType.color())
    static let danger = GridColor(Ink.danger.color())

    static func font(_ small: Bool) -> CodeFont {
        #if os(macOS)
        .monospacedSystemFont(ofSize: small ? 13 : 14, weight: .regular)
        #else
        .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: small ? .footnote : .subheadline).pointSize, weight: .regular)
        #endif
    }
}

/// The way from a page to its editor.
@MainActor
final class CodeHandle {
    fileprivate weak var view: CodeView?
    /// What is selected now, or nothing.
    var selection: String? {
        guard let view else { return nil }
        #if os(macOS)
        let range = view.selectedRange()
        #else
        let range = view.selectedRange
        #endif
        return range.length > 0 ? (view.words as NSString).substring(with: range) : nil
    }

    func focus() {
        #if os(macOS)
        view?.window?.makeFirstResponder(view)
        #else
        view?.becomeFirstResponder()
        #endif
    }

    func blur() {
        #if os(macOS)
        view?.window?.makeFirstResponder(nil)
        #else
        view?.resignFirstResponder()
        #endif
    }
}

/// Text in the letters of a machine, coloured as it is typed and as tall as it is long, up to a
/// limit where it scrolls. Nothing is corrected, and a new line keeps the indent of the one before.
struct CodeField: View {
    enum Key { case run, leave, enter }

    @Binding var text: String
    var kind = CodeKind.plain
    let label: String
    var prompt = ""
    var handle = CodeHandle()
    /// What is wrong with it; where its place is known, that is underlined and the words stand under its line.
    var refusal: Refusal?
    /// A value beside others has their size; an editor by itself is a step larger.
    var small = false
    var heights: ClosedRange<CGFloat> = 20...400
    /// It takes all the room it is given, and scrolls in it.
    var fills = false
    /// It takes the keyboard when it appears, the caret at its end; in a text to read first, at the start of that.
    var focusesFirst = false
    var completions: ((String, String) -> [String])?
    var onSelect: (Bool) -> Void = { _ in }
    var onLeave: () -> Void = {}
    /// Answers whether a key was meant for the page: ⌘↩, Esc, ↩.
    var onKey: (Key) -> Bool = { _ in false }

    fileprivate var font: CodeFont { CodeInk.font(small) }
    fileprivate var mistake: NSRange? { refusal?.at }
    fileprivate var start: Int { !fills || !text.contains("\n") ? (text as NSString).length : text.hasPrefix("{\n  ") ? 4 : 0 }

    var body: some View {
        CodeHost(field: self)
            .overlay(alignment: .topLeading) {
                if text.isEmpty { Text(prompt).font(Font(font as CTFont)).foregroundStyle(.fgSubtle).allowsHitTesting(false).accessibilityHidden(true) }
            }
    }
}

#if os(macOS)
final class CodeView: NSTextView {
    var onKey: (CodeField.Key) -> Bool = { _ in false }
    var words: String { string }
    var code: (storage: NSTextStorage, layout: NSLayoutManager)? { textStorage.flatMap { s in layoutManager.map { (s, $0) } } }
    let note = CodeNote()
    /// It takes the keyboard once it stands in a window, after whatever had it has let go.
    var wantsKeyboard = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard wantsKeyboard, window != nil else { return }
        wantsKeyboard = false
        Task { @MainActor in window?.makeFirstResponder(self) }
    }

    override func keyDown(with event: NSEvent) {
        if event.specialKey == .carriageReturn || event.specialKey == .enter, event.modifierFlags.contains(.command), onKey(.run) { return }
        // ⌃Space offers what could stand here, as editors do.
        if event.keyCode == 49, event.modifierFlags.contains(.control) { return complete(nil) }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, event.specialKey == .carriageReturn, event.modifierFlags.contains(.command), onKey(.run) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func layout() {
        super.layout()
        note.settle(in: self)
    }

    /// Room under the last line, which has no space after it.
    func leave(under height: CGFloat) {
        guard let scroll = enclosingScrollView, scroll.contentInsets.bottom != height else { return }
        scroll.contentInsets.bottom = height
    }

    override func cancelOperation(_ sender: Any?) { if !onKey(.leave) { super.cancelOperation(sender) } }
}

/// What is written takes all the room there is, so that a click below the last line writes too.
private final class CodeScroll: NSScrollView {
    override func tile() {
        super.tile()
        guard let view = documentView as? NSTextView else { return }
        view.minSize = NSSize(width: 0, height: contentSize.height)
        if view.frame.height < contentSize.height { view.setFrameSize(NSSize(width: contentSize.width, height: contentSize.height)) }
    }
}

private struct CodeHost: NSViewRepresentable {
    let field: CodeField

    func makeCoordinator() -> Coordinator { Coordinator(field) }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let view = CodeView(frame: CGRect(x: 0, y: 0, width: 100, height: 20), textContainer: container)
        view.isVerticallyResizable = true
        view.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.textContainerInset = .zero
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.smartInsertDeleteEnabled = false
        view.insertionPointColor = GridInk.fg
        view.setAccessibilityLabel(field.label)
        view.delegate = context.coordinator
        view.string = field.text
        let scroll = CodeScroll()
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        context.coordinator.view = view
        context.coordinator.paint()
        if field.focusesFirst {
            view.setSelectedRange(NSRange(location: field.start, length: 0))
            view.wantsKeyboard = true
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.update(field) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let view = nsView.documentView as? CodeView, let width = proposal.width, width > 0, width < 10_000 else { return nil }
        if field.fills { return CGSize(width: width, height: proposal.height ?? field.heights.upperBound) }
        return CGSize(width: width, height: min(field.heights.upperBound, max(field.heights.lowerBound, context.coordinator.height(view, width))))
    }
}
#else
final class CodeView: UITextView {
    var onKey: (CodeField.Key) -> Bool = { _ in false }
    var words: String { text }
    var code: (storage: NSTextStorage, layout: NSLayoutManager)? { (textStorage, layoutManager) }
    /// Made when it is asked for: `init(usingTextLayoutManager:)` never runs what properties start with.
    private(set) lazy var note = CodeNote()

    override func layoutSubviews() {
        super.layoutSubviews()
        note.settle(in: self)
    }

    /// Room under the last line, which has no space after it.
    func leave(under height: CGFloat) { if textContainerInset.bottom != height { textContainerInset.bottom = height } }

    override var keyCommands: [UIKeyCommand]? {
        let run = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(runKey)), leave = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(leaveKey))
        run.wantsPriorityOverSystemBehavior = true
        leave.wantsPriorityOverSystemBehavior = true
        return [run, leave]
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardDidShowNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
            if window != nil { NotificationCenter.default.addObserver(self, selector: #selector(keyboardCame), name: name, object: nil) }
        }
    }

    @objc private func keyboardCame() { DispatchQueue.main.async { self.showCaret() } }

    /// SwiftUI keeps only fields of its own clear of the keyboard, and of what floats over it.
    func showCaret() {
        guard isFirstResponder, !isScrollEnabled || contentSize.height <= bounds.height + 1, let at = selectedTextRange?.end else { return }
        var page = superview
        while page != nil, !(page is UIScrollView) { page = page?.superview }
        guard let page = page as? UIScrollView else { return }
        var rect = convert(caretRect(for: at), to: page).insetBy(dx: 0, dy: -20)
        rect.size.height += 64
        page.scrollRectToVisible(rect, animated: true)
    }

    @objc private func runKey() { _ = onKey(.run) }
    @objc private func leaveKey() { _ = onKey(.leave) }
}

private struct CodeHost: UIViewRepresentable {
    let field: CodeField

    func makeCoordinator() -> Coordinator { Coordinator(field) }

    func makeUIView(context: Context) -> CodeView {
        let view = CodeView(usingTextLayoutManager: false)
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.spellCheckingType = .no
        view.inlinePredictionType = .no
        view.keyboardType = field.kind == .plain ? .default : .asciiCapable
        view.accessibilityLabel = field.label
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        view.text = field.text
        context.coordinator.view = view
        context.coordinator.paint()
        if field.focusesFirst { DispatchQueue.main.async { view.becomeFirstResponder(); view.selectedRange = NSRange(location: field.start, length: 0) } }
        return view
    }

    func updateUIView(_ view: CodeView, context: Context) { context.coordinator.update(field) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CodeView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width < 10_000 else { return nil }
        if field.fills { return CGSize(width: width, height: proposal.height ?? field.heights.upperBound) }
        return CGSize(width: width, height: min(field.heights.upperBound, max(field.heights.lowerBound, context.coordinator.height(uiView, width))))
    }
}
#endif

extension CodeHost {
    @MainActor
    final class Coordinator: NSObject {
        var field: CodeField
        weak var view: CodeView?
        private var painted: (kind: CodeKind, refusal: Refusal?, size: CGFloat)?
        private var wasSelecting = false

        init(_ field: CodeField) { self.field = field }

        func update(_ next: CodeField) {
            field = next
            guard let view else { return }
            next.handle.view = view
            view.onKey = next.onKey
            if view.words != next.text {
                #if os(macOS)
                view.string = next.text
                #else
                view.text = next.text
                #endif
                paint()
            } else if painted?.kind != next.kind || painted?.refusal != next.refusal || painted?.size != next.font.pointSize {
                paint()
            }
        }

        func paint() {
            guard let view else { return }
            field.handle.view = view
            painted = (field.kind, field.refusal, field.font.pointSize)
            #if os(macOS)
            guard let storage = view.textStorage else { return }
            #else
            let storage = view.textStorage
            // The letters an input method is still making are its own.
            guard view.markedTextRange == nil else { return }
            #endif
            field.kind.paint(storage, font: field.font, mistake: field.mistake)
            view.typingAttributes = [.font: field.font, .foregroundColor: GridInk.fg, .paragraphStyle: CodeKind.lines(field.font)]
            view.note.say(field.refusal, line: field.font.lineHeightOfCode, in: view)
        }

        func height(_ view: CodeView, _ width: CGFloat) -> CGFloat {
            let line = ceil(field.font.lineHeightOfCode) + 4
            let shown = view.words.isEmpty ? " " : view.words
            let text = NSAttributedString(string: shown.hasSuffix("\n") ? shown + " " : shown, attributes: [.font: field.font, .paragraphStyle: CodeKind.lines(field.font)])
            return max(line, ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height) + 4) + view.note.height(width)
        }

        fileprivate func typed() {
            guard let view else { return }
            paint()
            field.text = view.words
        }

        fileprivate func selected(_ range: NSRange) {
            guard (range.length > 0) != wasSelecting else { return }
            wasSelecting = range.length > 0
            let now = wasSelecting
            DispatchQueue.main.async { self.field.onSelect(now) }
        }

        /// The indent of the line the caret is in.
        fileprivate func indent(_ text: String, _ at: Int) -> String {
            let source = text as NSString, line = source.lineRange(for: NSRange(location: min(at, source.length), length: 0))
            return String(source.substring(with: NSRange(location: line.location, length: at - line.location)).prefix { $0 == " " || $0 == "\t" })
        }
    }
}

/// What is wrong, under the line it is about: the lines below make room for it.
@MainActor
final class CodeNote {
    #if os(macOS)
    private let words = NSTextField(labelWithString: "")
    #else
    private let words = UITextView(usingTextLayoutManager: false)
    #endif
    private var said: NSAttributedString?
    /// The line, and how tall it is.
    private var line = NSRange(), tall: CGFloat = 0
    private var room: CGFloat = 0
    /// It has not been in view yet.
    private var comes = false

    init() {
        words.isSelectable = true
        #if os(macOS)
        words.lineBreakMode = .byWordWrapping
        words.cell?.wraps = true
        words.maximumNumberOfLines = 0
        #else
        words.isEditable = false
        words.isScrollEnabled = false
        words.backgroundColor = .clear
        words.textContainerInset = .zero
        words.textContainer.lineFragmentPadding = 0
        #endif
    }

    fileprivate func say(_ refusal: Refusal?, line: CGFloat, in view: CodeView) {
        room = 0
        guard let refusal, let at = refusal.at, NSMaxRange(at) <= (view.words as NSString).length else {
            guard said != nil else { return }
            said = nil
            words.removeFromSuperview()
            return view.leave(under: 0)
        }
        let style = NSMutableParagraphStyle(), text = NSMutableAttributedString()
        style.lineSpacing = 2
        #if os(macOS)
        let font = NSFont.systemFont(ofSize: 13)
        #else
        let font = UIFont.preferredFont(forTextStyle: .footnote)
        #endif
        text.append(NSAttributedString(string: refusal.text, attributes: [.font: font, .foregroundColor: CodeInk.danger, .paragraphStyle: style]))
        if let more = refusal.more { text.append(NSAttributedString(string: "\n" + more, attributes: [.font: font, .foregroundColor: GridInk.muted, .paragraphStyle: style])) }
        if text != said { comes = true }
        said = text
        tall = ceil(line)
        self.line = (view.words as NSString).lineRange(for: NSRange(location: NSMaxRange(at), length: 0))
        #if os(macOS)
        words.attributedStringValue = text
        view.needsLayout = true
        #else
        words.attributedText = text
        view.setNeedsLayout()
        #endif
        if words.superview == nil { view.addSubview(words) }
    }

    func height(_ width: CGFloat) -> CGFloat {
        guard said != nil else { return 0 }
        #if os(macOS)
        let height = words.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: width + 4, height: .greatestFiniteMagnitude)).height ?? 0
        #else
        let height = words.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        #endif
        return ceil(height) + 8
    }

    func settle(in view: CodeView) {
        guard said != nil, let (storage, layout) = view.code, NSMaxRange(line) <= storage.length, line.length > 0, view.bounds.width > 0 else { return }
        let need = height(view.bounds.width), last = NSMaxRange(line) == storage.length && !view.words.hasSuffix("\n")
        if need != room {
            room = need
            let style = CodeKind.lines(view.font!).mutableCopy() as! NSMutableParagraphStyle
            style.paragraphSpacing = need
            storage.addAttribute(.paragraphStyle, value: style, range: line)
            view.leave(under: last ? need : 0)
            #if os(macOS)
            // The lines below moved in the middle of a layout: where they stand now was not asked to be drawn.
            view.needsDisplay = true
            #endif
        }
        layout.ensureLayout(forCharacterRange: line)
        let end = layout.glyphIndexForCharacter(at: NSMaxRange(line) - 1), top = layout.lineFragmentRect(forGlyphAt: end, effectiveRange: nil).minY
        var frame = CGRect(x: 0, y: top + tall + 4, width: view.bounds.width, height: need - 8)
        #if os(macOS)
        // A label keeps two points to itself on each side.
        frame = frame.insetBy(dx: -2, dy: 0)
        #endif
        if words.frame != frame { words.frame = frame }
        guard comes else { return }
        comes = false
        // Told once: in a long text its line may be out of view.
        let place = CGRect(x: 0, y: top, width: 1, height: tall + need)
        #if os(macOS)
        view.scrollToVisible(place)
        #else
        view.scrollRectToVisible(place, animated: false)
        #endif
    }
}

private extension CodeFont {
    var lineHeightOfCode: CGFloat {
        #if os(macOS)
        ascender - descender + leading
        #else
        lineHeight
        #endif
    }
}

#if os(macOS)
extension CodeHost.Coordinator: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) { typed() }
    func textViewDidChangeSelection(_ notification: Notification) { if let view { selected(view.selectedRange()) } }
    func textDidEndEditing(_ notification: Notification) { field.onLeave() }

    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) != true, field.onKey(.enter) { return true }
            let indent = indent(view.string, view.selectedRange().location)
            guard !indent.isEmpty else { return false }
            view.insertText("\n" + indent, replacementRange: view.selectedRange())
            return true
        }
        if selector == #selector(NSResponder.insertTab(_:)), field.kind != .plain {
            view.insertText("  ", replacementRange: view.selectedRange())
            return true
        }
        return false
    }

    func textView(_ view: NSTextView, completions words: [String], forPartialWordRange range: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>?) -> [String] {
        let text = view.string as NSString
        return field.completions?(text.substring(to: range.location), text.substring(with: range)) ?? []
    }
}
#else
extension CodeHost.Coordinator: UITextViewDelegate {
    func textViewDidChange(_ view: UITextView) {
        typed()
        // Once the page has made room for a line that was added.
        DispatchQueue.main.async { self.view?.showCaret() }
    }
    func textViewDidChangeSelection(_ view: UITextView) { selected(view.selectedRange) }
    func textViewDidEndEditing(_ view: UITextView) { field.onLeave() }

    func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard text == "\n" else { return true }
        if field.onKey(.enter) { return false }
        let indent = indent(view.text, range.location)
        guard !indent.isEmpty, let start = view.position(from: view.beginningOfDocument, offset: range.location),
              let end = view.position(from: start, offset: range.length), let at = view.textRange(from: start, to: end) else { return true }
        view.replace(at, withText: "\n" + indent)
        return false
    }
}
#endif
