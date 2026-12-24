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
    /// A value or a setting: read as the dashboard reads it outside of its query editor.
    case code(Syntax.Lang)

    /// A comment, a string, a number, a word that is a value, a word of the language.
    private var pattern: String? {
        let string = #""(?:[^"\\\n]|\\.)*"?|'(?:[^'\\\n]|\\.)*'?"#, number = #"(?<![\w$.])-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#
        return switch self {
        case .plain, .code: nil
        case .sql: #"(--[^\n]*|/\*[\s\S]*?(?:\*/|$))|('(?:[^']|'')*'?)|"# + "(\(number))" + #"|\b(true|false|null)\b|(?<![\w."])\b(\#(Self.sqlWords.joined(separator: "|")))\b"#
        case .redis: "(^#[^\\n]*)|(\(string))|(\(number))|(?!)(x)|(^\\s*[A-Za-z]+(?:\\.[A-Za-z]+)?)"
        case .shell: #"(//[^\n]*|/\*[\s\S]*?(?:\*/|$))|"# + "(\(string))|(\(number))" + #"|\b(true|false|null|undefined)\b|\b(\#(Self.shellWords.joined(separator: "|")))\b"#
        }
    }

    /// Whether Tab moves a line in, or is a Tab: in plain text it means something.
    func indents(_ text: String) -> Bool {
        switch self {
        case .plain, .code(.text): false
        case .code(.value): Syntax.looksJSON(text)
        default: true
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
    func paint(_ storage: NSTextStorage, font: CodeFont, mistake: NSRange?, ground: Ground, afresh: Bool) {
        if case .code(let lang) = self {
            CodePaint(base: Self.base(font), ground: ground).paint(storage, Syntax.looks(storage.string, lang), afresh: afresh || mistake != nil)
            return underline(storage, mistake)
        }
        let all = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.setAttributes(Self.base(font), range: all)
        // Colours of a very long text would slow the typing.
        if storage.length < 60_000, let expression = Self.ready["\(self)"] {
            let inks = [GridInk.faint, CodeInk.string, CodeInk.number, CodeInk.literal, CodeInk.word]
            for match in expression.matches(in: storage.string, range: all) {
                for i in 1..<min(match.numberOfRanges, 6) where match.range(at: i).location != NSNotFound {
                    storage.addAttribute(.foregroundColor, value: inks[i - 1], range: match.range(at: i))
                }
            }
        }
        underline(storage, mistake)
        storage.endEditing()
    }

    @MainActor
    private func underline(_ storage: NSTextStorage, _ mistake: NSRange?) {
        guard let mistake, NSMaxRange(mistake) <= storage.length else { return }
        storage.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue, .underlineColor: CodeInk.danger], range: mistake)
    }

    @MainActor
    static func base(_ font: CodeFont) -> [NSAttributedString.Key: Any] { [.font: font, .foregroundColor: GridInk.fg, .paragraphStyle: lines(font)] }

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

    /// The letters of a field in a form: a step of the type scale.
    static func font(_ step: TypeStep, _ size: DynamicTypeSize? = nil) -> CodeFont {
        #if os(macOS)
        .monospacedSystemFont(ofSize: step.points, weight: .regular)
        #else
        .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: step == .caption ? .footnote : .callout, compatibleWith: size.map { UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory($0)) }).pointSize, weight: .regular)
        #endif
    }

    /// How high so many lines are in one.
    static func height(of lines: Int, _ step: TypeStep, _ size: DynamicTypeSize? = nil) -> CGFloat { ceil(font(step, size).lineHeightOfCode) * CGFloat(lines) + 4 * CGFloat(lines - 1) }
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

    func focus(atEnd: Bool = false) {
        #if os(macOS)
        // A dialog that opens has no window yet.
        if let view, view.window == nil { view.wantsKeyboard = true; return }
        view?.window?.makeFirstResponder(view)
        if atEnd, let view { view.setSelectedRange(NSRange(location: (view.words as NSString).length, length: 0)) }
        #else
        view?.becomeFirstResponder()
        if atEnd, let view { view.selectedRange = NSRange(location: (view.words as NSString).length, length: 0) }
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
    enum Key { case run, leave, enter, tab }
    /// What stays of the line breaks that come with a paste or a drop: all, those between its lines, or none.
    enum Breaks { case all, within, none }

    @Binding var text: String
    var kind = CodeKind.plain
    let label: String
    var prompt = ""
    var handle = CodeHandle()
    /// What is wrong with it; where its place is known, that is underlined and the words stand under its line.
    var refusal: Refusal?
    /// A value beside others has their size; an editor by itself is a step larger.
    var small = false
    /// As a field of a form, in this step of the type scale: Tab goes on to the next one (`CodeInput`).
    var step: TypeStep?
    /// How large the reader wants it, where the place it stands in sets a limit.
    var size: DynamicTypeSize?
    /// One line, that moves sideways.
    var line = false
    var heights: ClosedRange<CGFloat> = 20...400
    /// It takes all the room it is given, and scrolls in it.
    var fills = false
    /// It takes the keyboard when it appears, the caret at its end; in a text to read first, at the start of that.
    var focusesFirst = false
    /// In a form, whether Return begins a line, and whether Esc is the field's and not the dialog's.
    var breaks = true
    var escapes = true
    var keeps = Breaks.all
    /// An address has a value's colours, and a command's letters.
    var ascii = false
    /// In a form, whether ⌘ or Control with Return is the field's.
    var runs = false
    var onFocus: (Bool) -> Void = { _ in }
    /// What was pasted; true: it was taken as something else than text.
    var onPaste: ((String) -> Bool)?
    var completions: ((String, String) -> [String])?
    var onSelect: (Bool) -> Void = { _ in }
    var onLeave: () -> Void = {}
    /// Answers whether a key was meant for the page: ⌘↩, Esc, ↩. Tab is told, and goes on.
    var onKey: (Key) -> Bool = { _ in false }

    /// How much of the one line is in view.
    fileprivate var room: CGFloat = 0

    fileprivate var font: CodeFont { step.map { CodeInk.font($0, size) } ?? CodeInk.font(small) }
    fileprivate var mistake: NSRange? { refusal?.at }
    fileprivate var start: Int { !fills || !text.contains("\n") ? (text as NSString).length : text.hasPrefix("{\n  ") ? 4 : 0 }

    /// What goes in of a text with line breaks. A break alone was typed.
    fileprivate func taken(_ text: String) -> String {
        guard text.contains(where: \.isNewline) else { return text }
        if line || keeps == .none { return text.inOneLine }
        return keeps == .all || text.isBlank ? text : text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        host
            .overlay(alignment: .topLeading) {
                if text.isEmpty { Text(prompt).font(Font(font as CTFont)).foregroundStyle(.fgSubtle).allowsHitTesting(false).accessibilityHidden(true) }
            }
    }

    @ViewBuilder
    private var host: some View {
        #if os(iOS)
        // A text view draws no further than it is wide, so it is as wide as its text in what scrolls.
        if line {
            GeometryReader { place in
                ScrollView(.horizontal) { CodeHost(field: within(place.size.width)) }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            .frame(height: heights.lowerBound)
        } else {
            CodeHost(field: self)
        }
        #else
        CodeHost(field: self)
        #endif
    }

    private func within(_ room: CGFloat) -> Self {
        var field = self
        field.room = room
        return field
    }
}

#if os(macOS)
final class CodeView: NSTextView {
    var onKey: (CodeField.Key) -> Bool = { _ in false }
    var words: String { string }
    var code: (storage: NSTextStorage, layout: NSLayoutManager)? { textStorage.flatMap { s in layoutManager.map { (s, $0) } } }
    let note = CodeNote()
    /// Control and Return do what ⌘ and Return do.
    var runs = false
    /// It takes the keyboard once it stands in a window, after whatever had it has let go.
    var wantsKeyboard = false
    var onFocus: (Bool) -> Void = { _ in }
    var onPaste: ((String) -> Bool)?

    override func paste(_ sender: Any?) {
        if let onPaste, let text = NSPasteboard.general.string(forType: .string), onPaste(text) { return }
        pasteAsPlainText(sender)
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus(true) }
        return took
    }

    override func resignFirstResponder() -> Bool {
        let gave = super.resignFirstResponder()
        if gave {
            // What is typed after coming back is undone by itself, not with all that was typed before.
            breakUndoCoalescing()
            onFocus(false)
        }
        return gave
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard wantsKeyboard, window != nil else { return }
        wantsKeyboard = false
        Task { @MainActor in window?.makeFirstResponder(self) }
    }

    override func keyDown(with event: NSEvent) {
        if event.specialKey == .carriageReturn || event.specialKey == .enter, runsWith(event), onKey(.run) { return }
        // ⌃Space offers what could stand here, as editors do.
        if event.keyCode == 49, event.modifierFlags.contains(.control) { return complete(nil) }
        super.keyDown(with: event)
    }

    private func runsWith(_ event: NSEvent) -> Bool { !event.modifierFlags.isDisjoint(with: runs ? [.command, .control] : .command) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, event.specialKey == .carriageReturn, runsWith(event), onKey(.run) { return true }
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

    override func cancelOperation(_ sender: Any?) {
        if onKey(.leave) { return }
        // The button of a dialog that Esc presses does not hear it from a text view.
        if let event = NSApp.currentEvent, event.type == .keyDown, window?.performKeyEquivalent(with: event) == true { return }
        super.cancelOperation(sender)
    }
}

/// What is written takes all the room there is, so that a click below the last line writes too.
private final class CodeScroll: NSScrollView {
    var inForm = false

    /// The page scrolls under a field that has nothing to scroll itself.
    override func scrollWheel(with event: NSEvent) {
        if inForm, let documentView, documentView.frame.height <= contentView.bounds.height + 1, documentView.frame.width <= contentView.bounds.width + 1 { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }

    override func tile() {
        super.tile()
        guard let view = documentView as? NSTextView else { return }
        view.minSize = NSSize(width: view.isHorizontallyResizable ? contentSize.width : 0, height: contentSize.height)
        if view.frame.height < contentSize.height { view.setFrameSize(NSSize(width: contentSize.width, height: contentSize.height)) }
    }
}

private struct CodeHost: NSViewRepresentable {
    let field: CodeField

    func makeCoordinator() -> Coordinator { Coordinator(field) }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        container.widthTracksTextView = !field.line
        if field.line { container.size.width = 100_000 }
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let view = CodeView(frame: CGRect(x: 0, y: 0, width: 100, height: 20), textContainer: container)
        view.isVerticallyResizable = !field.line
        view.isHorizontallyResizable = field.line
        view.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.textContainerInset = .zero
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.writingToolsBehavior = .none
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
        scroll.inForm = field.step != nil
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = !field.line
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        context.coordinator.view = view
        context.coordinator.ground = context.environment.ground
        context.coordinator.paint(afresh: true)
        if field.focusesFirst {
            view.setSelectedRange(NSRange(location: field.start, length: 0))
            view.wantsKeyboard = true
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.update(field, on: context.environment.ground) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let view = nsView.documentView as? CodeView, let width = proposal.width, width > 0, width < 10_000 else { return nil }
        if field.fills { return CGSize(width: width, height: proposal.height ?? field.heights.upperBound) }
        if field.line { return CGSize(width: width, height: field.heights.lowerBound) }
        return CGSize(width: width, height: min(field.heights.upperBound, max(field.heights.lowerBound, context.coordinator.height(view, width))))
    }
}
#else
final class CodeView: UITextView {
    var onKey: (CodeField.Key) -> Bool = { _ in false }
    var words: String { text }
    var code: (storage: NSTextStorage, layout: NSLayoutManager)? { (textStorage, layoutManager) }
    /// `init(usingTextLayoutManager:)` leaves what these start with out: the host says both.
    var inForm = false
    var escapes = true
    var runs = false
    /// One line: it is as wide as its text, and what it stands in scrolls.
    var line = false
    var onPaste: ((String) -> Bool)?

    override func paste(_ sender: Any?) {
        if let onPaste, let text = UIPasteboard.general.string, onPaste(text) { return }
        super.paste(sender)
    }
    /// Made when it is asked for: `init(usingTextLayoutManager:)` never runs what properties start with.
    private(set) lazy var note = CodeNote()

    override func layoutSubviews() {
        super.layoutSubviews()
        note.settle(in: self)
    }

    /// Moves the scroll view it stands in sideways, until the caret is in view.
    func follow() {
        guard line, isFirstResponder, let at = selectedTextRange?.end, let page = page(from: self) else { return }
        page.layoutIfNeeded()
        page.scrollRectToVisible(convert(caretRect(for: at), to: page), animated: false)
    }

    private func page(from view: UIView) -> UIScrollView? {
        var page = view.superview
        while page != nil, !(page is UIScrollView) { page = page?.superview }
        return page as? UIScrollView
    }

    /// Room under the last line, which has no space after it.
    func leave(under height: CGFloat) { if textContainerInset.bottom != height { textContainerInset.bottom = height } }

    override var keyCommands: [UIKeyCommand]? {
        let run = UIKeyCommand(input: "\r", modifierFlags: .command, action: #selector(runKey)), leave = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(leaveKey))
        run.wantsPriorityOverSystemBehavior = true
        leave.wantsPriorityOverSystemBehavior = true
        guard inForm else { return [run, leave] }
        let on = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(tabKey)), back = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(backTabKey))
        on.wantsPriorityOverSystemBehavior = true
        back.wantsPriorityOverSystemBehavior = true
        let also = UIKeyCommand(input: "\r", modifierFlags: .control, action: #selector(runKey))
        also.wantsPriorityOverSystemBehavior = true
        return [on, back] + (escapes ? [leave] : []) + (runs ? [run, also] : [])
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
        if line { return follow() }
        guard let page = page(from: self) else { return }
        var rect = convert(caretRect(for: at), to: page).insetBy(dx: 0, dy: -20)
        rect.size.height += 64
        page.scrollRectToVisible(rect, animated: true)
    }

    @objc private func runKey() { _ = onKey(.run) }
    @objc private func leaveKey() { _ = onKey(.leave) }
    @objc private func tabKey() { goOn(1) }
    @objc private func backTabKey() { goOn(-1) }

    /// SwiftUI does not count this field among its own: the one after it on the same page is looked for.
    func goOn(_ by: Int) {
        _ = onKey(.tab)
        var above: UIResponder? = self
        while let one = above, !(one is UIViewController) { above = one.next }
        func fields(_ view: UIView) -> [UIView] {
            if view.isHidden || view.alpha == 0 || !view.isUserInteractionEnabled { return [] }
            if (view as? UITextField)?.isEnabled == true || (view as? UITextView)?.isEditable == true { return [view] }
            return view.subviews.flatMap(fields)
        }
        func place(_ view: UIView) -> CGPoint { view.convert(.zero, to: nil) }
        let all = ((above as? UIViewController)?.viewIfLoaded).map(fields)?.sorted { abs(place($0).y - place($1).y) > 4 ? place($0).y < place($1).y : place($0).x < place($1).x } ?? []
        guard let at = all.firstIndex(of: self), all.count > 1 else { return }
        all[(at + by + all.count) % all.count].becomeFirstResponder()
    }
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
        // A value may be in any script; a command or a query is written in this one.
        view.keyboardType = !field.ascii && [.plain, .code(.value), .code(.text)].contains(field.kind) || field.step != nil && field.breaks ? .default : .asciiCapable
        view.inForm = field.step != nil
        view.escapes = field.escapes
        view.runs = field.runs
        view.line = field.line
        if field.line {
            view.isScrollEnabled = false
            view.returnKeyType = .search
        }
        if field.step != nil, !field.breaks, !field.line { view.returnKeyType = .done }
        view.accessibilityLabel = field.label
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        view.text = field.text
        context.coordinator.view = view
        context.coordinator.ground = context.environment.ground
        context.coordinator.paint(afresh: true)
        if field.focusesFirst { DispatchQueue.main.async { view.becomeFirstResponder(); view.selectedRange = NSRange(location: field.start, length: 0) } }
        return view
    }

    func updateUIView(_ view: CodeView, context: Context) { context.coordinator.update(field, on: context.environment.ground) }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CodeView, context: Context) -> CGSize? {
        // A letter that is typed has its room before the field grows with it.
        if field.line { return CGSize(width: max(field.room, ceil(uiView.textStorage.size().width) + 24), height: field.heights.lowerBound) }
        guard let width = proposal.width, width > 0, width < 10_000 else { return nil }
        if field.fills { return CGSize(width: width, height: proposal.height ?? field.heights.upperBound) }
        let height = context.coordinator.height(uiView, width)
        // A field with nothing to scroll leaves the drag to the page.
        if field.step != nil { uiView.isScrollEnabled = height > field.heights.upperBound + 1 }
        return CGSize(width: width, height: min(field.heights.upperBound, max(field.heights.lowerBound, height)))
    }
}
#endif

extension CodeHost {
    @MainActor
    final class Coordinator: NSObject {
        var field: CodeField
        weak var view: CodeView?
        var ground = Ground.page
        private var painted: (kind: CodeKind, refusal: Refusal?, size: CGFloat, ground: Ground)?
        private var wasSelecting = false
        #if os(macOS)
        /// Its own: text views share their window's, and ⌘Z in one field would change another that was left and saved.
        fileprivate let undoing = UndoManager()
        #endif

        init(_ field: CodeField) { self.field = field }

        func update(_ next: CodeField, on ground: Ground) {
            field = next
            self.ground = ground
            guard let view else { return }
            next.handle.view = view
            view.onKey = next.onKey
            view.onPaste = next.onPaste
            view.runs = next.runs
            #if os(macOS)
            view.onFocus = next.onFocus
            #else
            view.escapes = next.escapes
            #endif
            if view.words != next.text {
                #if os(macOS)
                // What was typed cannot be undone in another text: its places are gone, and AppKit raises.
                view.breakUndoCoalescing()
                if let storage = view.textStorage { view.undoManager?.removeAllActions(withTarget: storage) }
                view.string = next.text
                #else
                view.text = next.text
                #endif
                paint(afresh: true)
            } else if painted?.kind != next.kind || painted?.refusal != next.refusal || painted?.size != next.font.pointSize || painted?.ground != ground {
                paint(afresh: true)
            }
        }

        func paint(afresh: Bool) {
            guard let view else { return }
            field.handle.view = view
            // The letters an input method is still making are its own.
            #if os(macOS)
            guard let storage = view.textStorage, !view.hasMarkedText() else { return }
            #else
            let storage = view.textStorage
            guard view.markedTextRange == nil else { return }
            let caret = view.selectedRange
            #endif
            painted = (field.kind, field.refusal, field.font.pointSize, ground)
            field.kind.paint(storage, font: field.font, mistake: field.mistake, ground: ground, afresh: afresh)
            #if os(iOS)
            if view.selectedRange != caret { view.selectedRange = caret }
            #endif
            view.typingAttributes = CodeKind.base(field.font)
            view.note.say(field.refusal, line: field.font.lineHeightOfCode, in: view)
        }

        func height(_ view: CodeView, _ width: CGFloat) -> CGFloat {
            let line = ceil(field.font.lineHeightOfCode) + 4
            let shown = view.words.isEmpty ? " " : view.words
            // In a form its lines have no room to spare: the field is as high as the others.
            let spare: CGFloat = field.step == nil ? 4 : 0
            let text = NSAttributedString(string: shown.hasSuffix("\n") ? shown + " " : shown, attributes: [.font: field.font, .paragraphStyle: CodeKind.lines(field.font)])
            return max(line - 4 + spare, ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height) + spare) + view.note.height(width)
        }

        fileprivate func typed() {
            guard let view else { return }
            // What comes back with an undo wears what it wore then.
            paint(afresh: view.undoManager?.isUndoing == true || view.undoManager?.isRedoing == true)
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

extension String {
    /// What is pasted or dropped into one line stays one, and what is read in a list goes on in it.
    var inOneLine: String { trimmingCharacters(in: .whitespacesAndNewlines).replacing(#/\s*\R\s*/#, with: " ") }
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
    func undoManager(for view: NSTextView) -> UndoManager? { undoing }

    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) != true, field.onKey(.enter) { return true }
            let indent = indent(view.string, view.selectedRange().location)
            guard !indent.isEmpty else { return false }
            view.insertText("\n" + indent, replacementRange: view.selectedRange())
            return true
        }
        if field.step != nil, selector == #selector(NSResponder.insertTab(_:)) || selector == #selector(NSResponder.insertBacktab(_:)) {
            _ = field.onKey(.tab)
            if selector == #selector(NSResponder.insertTab(_:)) { view.window?.selectNextKeyView(nil) } else { view.window?.selectPreviousKeyView(nil) }
            return true
        }
        if selector == #selector(NSResponder.insertTab(_:)), field.kind.indents(view.string) {
            view.insertText("  ", replacementRange: view.selectedRange())
            return true
        }
        return false
    }

    func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
        guard let text, case let taken = field.taken(text), taken != text else { return true }
        view.insertText(taken, replacementRange: range)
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
    func textViewDidChangeSelection(_ view: UITextView) {
        selected(view.selectedRange)
        // Where the caret stands is known once the text is laid out.
        if field.line { DispatchQueue.main.async { self.view?.follow() } }
    }
    func textViewDidBeginEditing(_ view: UITextView) { field.onFocus(true) }
    func textViewDidEndEditing(_ view: UITextView) {
        field.onFocus(false)
        field.onLeave()
    }

    func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if text != "\n", case let taken = field.taken(text), taken != text, let start = view.position(from: view.beginningOfDocument, offset: range.location),
           let end = view.position(from: start, offset: range.length), let at = view.textRange(from: start, to: end) {
            view.replace(at, withText: taken)
            return false
        }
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
