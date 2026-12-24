import SwiftUI

/// What is typed in one field of a variable: its text, where the caret stands, and the variables it
/// could lead to. A `$` opens them; the arrows move, Return or Tab takes one, Esc closes them.
@MainActor
@Observable
final class TypedText {
    enum Start { case all, end, range(NSRange) }
    enum Key { case enter, escape, tab, backTab, up, down }

    private(set) var text: String
    private(set) var caret = NSRange(location: 0, length: 0)
    fileprivate(set) var focused = false
    /// The field takes the keyboard once it is on the screen.
    @ObservationIgnored var start: Start?
    /// A name has one line, and only what a name can have.
    let isName: Bool
    /// What it is coloured as: one value, or the lines of a .env file.
    @ObservationIgnored let lang: Syntax.Lang

    // MARK: What it can lead to

    var references: References? { didSet { if references != oldValue { candidates = nil; look() } } }
    /// The variable's name: what suits it is offered first, and never the variable itself.
    var name = "" { didSet { if name != oldValue { candidates = nil; look() } } }
    /// The service the value belongs to, none for a shared one.
    @ObservationIgnored let service: String?
    private(set) var typed: TypedReference?
    private(set) var matches: [ReferenceMatch] = []
    var active = 0
    /// Another one is chosen in the place of the one that stands here; typing looks for it.
    @ObservationIgnored private var replacing: NSRange?
    @ObservationIgnored private var replaces = false
    @ObservationIgnored private var closed: Int?
    @ObservationIgnored private var candidates: [References.Candidate]?
    /// One was just pressed: the field that lost the keyboard for it goes on.
    @ObservationIgnored fileprivate(set) var took = false

    /// The pointer is over the list: a press there leaves nothing.
    @ObservationIgnored var listed = false
    /// Where the reference being typed stands in the field, for a list in a text of many lines.
    fileprivate(set) var place = CGRect.zero

    var offers: Bool { typed != nil && !matches.isEmpty }

    // MARK: Whose it is

    @ObservationIgnored var onEnter: () -> Void = {}
    @ObservationIgnored var onEscape: () -> Void = {}
    /// Tab, where the list is closed; true: it went somewhere.
    @ObservationIgnored var onTab: (_ back: Bool) -> Bool = { _ in false }
    @ObservationIgnored var onBlur: () -> Void = {}
    @ObservationIgnored var onChange: () -> Void = {}
    /// What was pasted; true: it was taken as something else than text.
    @ObservationIgnored var onPaste: (String) -> Bool = { _ in false }
    /// Another reference was taken in the place of one, and that was all there was to do here.
    @ObservationIgnored var onReplaced: (() -> Void)?
    @ObservationIgnored fileprivate weak var editor: (any TypingView)?
    @ObservationIgnored private var telling = false

    init(_ text: String = "", isName: Bool = false, lang: Syntax.Lang = .value, start: Start? = nil, references: References? = nil, service: String? = nil, name: String = "") {
        self.text = text
        caret = NSRange(location: text.utf16.count, length: 0)
        self.isName = isName
        self.lang = lang
        self.start = start
        self.references = references
        self.service = service
        self.name = name
        if case let .range(range) = start { replacing = range; replaces = true }
        look()
    }

    func set(_ next: String) {
        text = next
        caret = NSRange(location: next.utf16.count, length: 0)
        // A field in the middle of taking a key would not draw what is written into it.
        if telling { Task { editor?.write(text) } } else { editor?.write(next) }
        look()
    }

    func focus() { editor?.focus() }

    #if os(iOS)
    func reveal(below: CGFloat) { editor?.reveal(below: below) }
    #endif

    /// Opens the list where the caret is, for a keyboard that hides its `$`.
    func offer() {
        focus()
        guard typed == nil else { return }
        let before = caret.location > 0 ? (text as NSString).substring(with: NSRange(location: caret.location - 1, length: 1)) : ""
        editor?.replace(caret, with: before.range(of: "[A-Za-z0-9$]", options: .regularExpression) == nil ? "$" : "${{")
    }

    func take(_ candidate: References.Candidate) {
        guard let typed else { return }
        active = 0
        took = true
        replacing = nil
        editor?.replace(typed.range, with: "${{\(candidate.path)}}")
        editor?.focus()
        Task { took = false }
        if replaces, let onReplaced { onReplaced() }
    }

    /// True: the key was the list's, or its owner's.
    func press(_ key: Key) -> Bool {
        if offers, focused {
            switch key {
            case .up, .down:
                active = (active + (key == .down ? 1 : -1) + matches.count) % matches.count
                return true
            case .enter, .tab:
                take(matches[min(active, matches.count - 1)].candidate)
                return true
            case .escape:
                closed = typed?.range.location
                replacing = nil
                look()
                return true
            case .backTab: break
            }
        }
        switch key {
        case .enter: onEnter(); return true
        case .escape: onEscape(); return true
        case .tab: return onTab(false)
        case .backTab: return onTab(true)
        case .up, .down: return false
        }
    }

    // MARK: From the editor

    fileprivate func changed(_ next: String, _ at: NSRange) {
        telling = true
        defer { telling = false }
        let same = next == text
        text = next
        caret = at
        if !same {
            active = 0
            if let old = replacing {
                replacing = nil
                // What is typed over a reference that is to be replaced looks for another one.
                if at.location > old.location, !(next as NSString).substring(from: old.location).hasPrefix("$") { Task { search(from: old.location) } }
            }
            onChange()
        } else if let old = replacing, at != old {
            replacing = nil
        }
        look()
    }

    private func search(from start: Int) {
        guard caret.location > start, caret.location <= text.utf16.count else { return }
        let range = NSRange(location: start, length: caret.location - start)
        editor?.replace(range, with: "${{" + (text as NSString).substring(with: range))
    }

    fileprivate func left() {
        guard focused else { return }
        focused = false
        // By then it is known what took the keyboard, or that a press on the list did.
        Task { if !focused, !took { onBlur() } }
    }

    private func look() {
        guard !isName, let references else {
            if typed != nil { typed = nil; matches = [] }
            return
        }
        let next = replacing.map { TypedReference(range: $0, query: "") } ?? (caret.length > 0 ? nil : TypedReference.at(caret.location, in: text))
        if next == nil { closed = nil }
        guard let next, closed != next.range.location else {
            if typed != nil { typed = nil; matches = [] }
            return
        }
        let all = candidates ?? references.candidates(for: service, except: name)
        candidates = all
        typed = next
        matches = ReferenceMatch.rank(next.query, all, for: name)
        active = min(active, max(0, matches.count - 1))
    }

    @ObservationIgnored private var seen: (text: String, references: References?, looks: [Syntax.Stretch])?

    /// How its parts look. The caret moves far more often than the text changes, so they are kept.
    fileprivate func looks() -> [Syntax.Stretch] {
        guard !isName else { return [] }
        if let seen, seen.text == text, seen.references == references { return seen.looks }
        let next = Syntax.looks(text, lang) { [references, service] in references?.gap($0, in: service) != nil }
        seen = (text, references, next)
        return next
    }
}

@MainActor
private protocol TypingView: AnyObject {
    func write(_ text: String)
    func replace(_ range: NSRange, with text: String)
    func focus()
    #if os(iOS)
    func reveal(below: CGFloat)
    #endif
}

// MARK: - The field

/// A field for a name, a value, or a text of many lines. It stands exactly where the text it opens over
/// stood, and grows with what is typed.
struct TypedField: View {
    let label: String
    let typed: TypedText
    var prompt = ""
    var wrong = false
    var weight: Font.Weight = .regular
    /// As high as this, whatever is in it.
    var height: CGFloat?
    /// A field of a form is higher than one that opens in a row.
    var tall = false
    @Environment(\.ground) private var ground

    private var inset: CGSize { tall ? CGSize(width: 14, height: max(10, (Size.field - TypedMetrics.line) / 2)) : CGSize(width: 12, height: TypedMetrics.room) }

    var body: some View {
        TextEditorView(typed: typed, text: typed.text, references: typed.references, label: label, inset: inset, weight: weight, fixed: height, ground: ground)
            // Opened again in the same place it is another text, which takes the keyboard anew.
            .id(ObjectIdentifier(typed))
            .background(alignment: .topLeading) {
                if typed.text.isEmpty {
                    Text(prompt).type(.caption, mono: typed.isName).foregroundStyle(.fgSubtle).lineLimit(1)
                        .padding(.horizontal, inset.width).padding(.vertical, inset.height)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: height)
            .modifier(FieldGround(focused: typed.focused, wrong: wrong))
            .anchorPreference(key: OfferPlace.self, value: .bounds) { [Offer(typed: typed, bounds: $0, lines: height != nil)] }
    }
}

enum TypedMetrics {
    /// Between two lines of a value, in a field as in the list.
    static let spacing: CGFloat = 4
    /// Over and under a value in a row, which the largest text makes higher than 36.
    static var room: CGFloat { max(6, (36 - line) / 2) }

    #if os(macOS)
    static func font(_ weight: Font.Weight) -> NSFont { .monospacedSystemFont(ofSize: TypeStep.caption.points, weight: weight == .medium ? .medium : .regular) }
    static let line: CGFloat = NSLayoutManager().defaultLineHeight(for: font(.regular))
    #else
    static func font(_ weight: Font.Weight) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: .footnote).pointSize
        return .monospacedSystemFont(ofSize: size, weight: weight == .medium ? .medium : .regular)
    }
    static var line: CGFloat { font(.regular).lineHeight }
    #endif
}

/// What every letter of a field was painted for.
private struct Painted: Equatable {
    let size: CGFloat
    let weight: Font.Weight
    let ground: Ground
}

@MainActor
private enum Paint {
    static func base(_ weight: Font.Weight, _ ground: Ground) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = TypedMetrics.spacing
        style.lineBreakMode = .byCharWrapping
        return [.font: TypedMetrics.font(weight), .paragraphStyle: style, .foregroundColor: color(.fg, ground)]
    }

    #if os(macOS)
    static func color(_ ink: Ink, _ ground: Ground) -> NSColor { NSColor(ink.color(on: ground)) }
    #else
    static func color(_ ink: Ink, _ ground: Ground) -> UIColor { UIColor(ink.color(on: ground)) }
    #endif

    static func height(_ text: String, _ base: [NSAttributedString.Key: Any], width: CGFloat) -> CGFloat {
        let shown = text.isEmpty || text.hasSuffix("\n") ? text + "x" : text
        return NSAttributedString(string: shown, attributes: base)
            .boundingRect(with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height.rounded(.up)
    }

    /// A long value scrolls in its own field from here on.
    static let highest: CGFloat = 260
}

#if os(macOS)
private struct TextEditorView: NSViewRepresentable {
    let typed: TypedText
    let text: String
    let references: References?
    let label: String
    let inset: CGSize
    let weight: Font.Weight
    let fixed: CGFloat?
    let ground: Ground

    func makeCoordinator() -> Coordinator { Coordinator(typed) }

    func makeNSView(context: Context) -> Scroll {
        let view = Editor(usingTextLayoutManager: false)
        view.typed = typed
        view.string = text
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.inlinePredictionType = .no
        view.writingToolsBehavior = .none
        view.focusRingType = .none
        view.textContainerInset = NSSize(width: inset.width, height: inset.height)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let scroll = Scroll()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .none
        scroll.contentView.drawsBackground = false
        scroll.documentView = view
        typed.editor = view
        return scroll
    }

    func updateNSView(_ scroll: Scroll, context: Context) {
        guard let view = scroll.documentView as? Editor else { return }
        view.setAccessibilityLabel(label)
        view.insertionPointColor = Paint.color(.fg, ground)
        view.ground = ground
        view.many = fixed != nil
        view.weight = weight
        view.paint()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Scroll, context: Context) -> CGSize? {
        let width = proposal.width ?? 240
        guard width.isFinite else { return nil }
        if let fixed { return CGSize(width: width, height: fixed) }
        let height = Paint.height(text, Paint.base(weight, ground), width: width - inset.width * 2) + inset.height * 2
        return CGSize(width: width, height: min(Paint.highest, max(TypedMetrics.line + inset.height * 2, height)))
    }

    /// The page scrolls under a field that has nothing to scroll itself.
    final class Scroll: NSScrollView {
        override func scrollWheel(with event: NSEvent) {
            if let documentView, documentView.frame.height > contentView.bounds.height + 1 { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let typed: TypedText
        /// Its own: text views share their window's, and ⌘Z in one field would change another.
        private let undoing = UndoManager()
        init(_ typed: TypedText) { self.typed = typed }

        func undoManager(for view: NSTextView) -> UndoManager? { undoing }
        func textDidEndEditing(_ notification: Notification) { (notification.object as? Editor)?.breakUndoCoalescing() }
        func textDidChange(_ notification: Notification) { tell(notification) }
        func textViewDidChangeSelection(_ notification: Notification) { tell(notification) }

        private func tell(_ notification: Notification) {
            guard let view = notification.object as? Editor, !view.writing else { return }
            if typed.isName {
                let name = VariableList.asName(view.string)
                if name != view.string {
                    let caret = view.selectedRange()
                    view.write(name)
                    view.setSelectedRange(NSRange(location: min(caret.location, name.utf16.count), length: 0))
                }
            }
            typed.changed(view.string, view.selectedRange())
            view.paint()
            if let at = typed.typed?.range.location { typed.place = view.line(at) }
        }

        func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
            if (view as? Editor)?.many == true, !typed.offers {
                switch command {
                case #selector(NSResponder.insertNewline(_:)): return false
                case #selector(NSResponder.insertTab(_:)):
                    view.window?.selectNextKeyView(nil)
                    return true
                default: break
                }
            }
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true, !typed.isName { return false }
                return typed.press(.enter)
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): return typed.isName
            case #selector(NSResponder.cancelOperation(_:)): return typed.press(.escape)
            case #selector(NSResponder.insertTab(_:)): return typed.press(.tab) || typed.isName
            case #selector(NSResponder.insertBacktab(_:)): return typed.press(.backTab) || typed.isName
            case #selector(NSResponder.moveUp(_:)): return typed.press(.up)
            case #selector(NSResponder.moveDown(_:)): return typed.press(.down)
            default: return false
            }
        }
    }

    final class Editor: NSTextView, TypingView {
        var typed: TypedText?
        var ground: Ground = .page
        var weight: Font.Weight = .regular
        var many = false
        private var painted: Painted?
        private(set) var writing = false

        func paint() {
            guard let textStorage, let typed, !hasMarkedText() else { return }
            let base = Paint.base(weight, ground), now = Painted(size: TypedMetrics.font(weight).pointSize, weight: weight, ground: ground)
            // What comes back with an undo wears what it wore then.
            let back = undoManager?.isUndoing == true || undoManager?.isRedoing == true
            CodePaint(base: base, ground: ground).paint(textStorage, typed.looks(), afresh: painted != now || back)
            painted = now
            typingAttributes = base
        }

        func write(_ text: String) {
            guard string != text else { return }
            writing = true
            // What was typed cannot be undone in another text: its places are gone, and AppKit raises. A name keeps them: "_" for a space.
            if string.utf16.count != text.utf16.count {
                breakUndoCoalescing()
                undoManager?.removeAllActions()
            }
            string = text
            painted = nil
            writing = false
            paint()
        }

        func replace(_ range: NSRange, with text: String) {
            guard range.upperBound <= string.utf16.count else { return }
            insertText(text, replacementRange: range)
        }

        /// Where a character stands, as the field shows it.
        func line(_ at: Int) -> CGRect {
            guard let layoutManager, let textContainer, let clip = enclosingScrollView?.contentView else { return .zero }
            let glyph = layoutManager.glyphIndexForCharacter(at: at)
            let box = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
            return box.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y - clip.bounds.minY)
        }

        func focus() {
            guard let window else { return }
            if window.firstResponder !== self { window.makeFirstResponder(self) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, let start = typed?.start else { return }
            typed?.start = nil
            // Once the row that opened it has its place.
            Task {
                focus()
                switch start {
                case .all: selectAll(nil)
                case .end: setSelectedRange(NSRange(location: string.utf16.count, length: 0))
                case let .range(range): if range.upperBound <= string.utf16.count { setSelectedRange(range) }
                }
                scrollToVisible(bounds)
            }
        }

        override func becomeFirstResponder() -> Bool {
            let took = super.becomeFirstResponder()
            if took { typed?.focused = true }
            return took
        }

        override func resignFirstResponder() -> Bool {
            let gave = super.resignFirstResponder()
            if gave { typed?.left() }
            return gave
        }

        override func paste(_ sender: Any?) {
            guard let text = Pasted.text(NSPasteboard.general) else { return }
            if typed?.onPaste(text) == true { return }
            pasteAsPlainText(sender)
        }
    }
}

/// What the pasteboard holds as text: itself, or the file that was copied in Finder.
enum Pasted {
    @MainActor static func text(_ board: NSPasteboard) -> String? {
        if let file = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first,
           let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 1 << 20, let text = try? String(contentsOf: file, encoding: .utf8) {
            return text
        }
        return board.string(forType: .string)
    }
}
#else
private struct TextEditorView: UIViewRepresentable {
    let typed: TypedText
    let text: String
    let references: References?
    let label: String
    let inset: CGSize
    let weight: Font.Weight
    let fixed: CGFloat?
    let ground: Ground
    @Environment(\.dynamicTypeSize) private var size

    func makeCoordinator() -> Coordinator { Coordinator(typed) }

    func makeUIView(context: Context) -> Editor {
        let view = Editor(usingTextLayoutManager: false)
        view.typed = typed
        view.text = text
        view.selectedRange = NSRange(location: text.utf16.count, length: 0)
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.autocorrectionType = .no
        view.autocapitalizationType = typed.isName ? .allCharacters : .none
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.inlinePredictionType = .no
        if #available(iOS 18.0, *) { view.writingToolsBehavior = .none }
        view.keyboardType = .asciiCapable
        view.returnKeyType = fixed != nil ? .default : typed.isName ? .next : .done
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        typed.editor = view
        return view
    }

    func updateUIView(_ view: Editor, context: Context) {
        view.accessibilityLabel = label
        view.tintColor = Paint.color(.fg, ground)
        // Set anew it would lay the text out under a finger, which then finds the start of it.
        let insets = UIEdgeInsets(top: inset.height, left: inset.width, bottom: inset.height, right: inset.width)
        if view.textContainerInset != insets { view.textContainerInset = insets }
        view.ground = ground
        view.weight = weight
        view.many = fixed != nil
        view.paint()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Editor, context: Context) -> CGSize? {
        let width = proposal.width ?? 240
        guard width.isFinite else { return nil }
        if let fixed { return CGSize(width: width, height: fixed) }
        let height = Paint.height(text, Paint.base(weight, ground), width: width - inset.width * 2) + inset.height * 2
        let shown = min(Paint.highest, max(TypedMetrics.line + inset.height * 2, height))
        uiView.isScrollEnabled = height > shown + 1
        return CGSize(width: width, height: shown)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        let typed: TypedText
        init(_ typed: TypedText) { self.typed = typed }

        func textViewDidChange(_ view: UITextView) { tell(view) }
        func textViewDidChangeSelection(_ view: UITextView) { tell(view) }
        func textViewDidBeginEditing(_ view: UITextView) {
            typed.focused = true
            guard let view = view as? Editor, !view.many, !view.placed else { return }
            // The first press goes on where the text ends, as in every field of the system.
            Task { view.selectedRange = NSRange(location: view.text.utf16.count, length: 0) }
        }
        func textViewDidEndEditing(_ view: UITextView) { typed.left() }

        private func tell(_ view: UITextView) {
            guard let view = view as? Editor, !view.writing, view.markedTextRange == nil else { return }
            if typed.isName {
                let name = VariableList.asName(view.text)
                if name != view.text {
                    let caret = view.selectedRange
                    view.write(name)
                    view.selectedRange = NSRange(location: min(caret.location, name.utf16.count), length: 0)
                }
            }
            typed.changed(view.text, view.selectedRange)
            view.paint()
            if let at = typed.typed?.range.location, let from = view.position(from: view.beginningOfDocument, offset: at) {
                typed.place = view.caretRect(for: from).offsetBy(dx: 0, dy: -view.contentOffset.y)
            }
        }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard let view = view as? Editor else { return true }
            // The Tab of an iPad's own keyboard.
            if text == "\t", typed.offers || !view.many { return !typed.press(.tab) && !typed.isName }
            guard text == "\n" else { return true }
            if typed.offers { return !typed.press(.enter) }
            return view.many ? true : !typed.press(.enter)
        }
    }

    final class Editor: UITextView, TypingView {
        var typed: TypedText?
        var ground: Ground = .page
        var weight: Font.Weight = .regular
        var many = false
        private var painted: Painted?
        /// Where the caret goes is said already.
        private(set) var placed = false
        private(set) var writing = false

        func paint() {
            guard let typed, markedTextRange == nil else { return }
            let base = Paint.base(weight, ground), at = selectedRange, was = writing
            let now = Painted(size: TypedMetrics.font(weight).pointSize, weight: weight, ground: ground)
            let back = undoManager?.isUndoing == true || undoManager?.isRedoing == true
            writing = true
            CodePaint(base: base, ground: ground).paint(textStorage, typed.looks(), afresh: painted != now || back)
            painted = now
            typingAttributes = base
            if selectedRange != at { selectedRange = at }
            writing = was
        }

        func write(_ next: String) {
            guard text != next else { return }
            writing = true
            text = next
            painted = nil
            writing = false
            paint()
        }

        func replace(_ range: NSRange, with next: String) {
            guard let from = position(from: beginningOfDocument, offset: range.location), let to = position(from: from, offset: range.length),
                  let place = textRange(from: from, to: to) else { return }
            replace(place, withText: next)
            typed?.changed(text, selectedRange)
            paint()
        }

        func focus() {
            guard !isFirstResponder else { return }
            placed = true
            becomeFirstResponder()
            placed = false
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, let start = typed?.start else { return }
            typed?.start = nil
            Task {
                // A sheet on its way up does not give the keyboard yet.
                for _ in 0..<20 where !isFirstResponder && window != nil {
                    focus()
                    if !isFirstResponder { try? await Task.sleep(for: .milliseconds(80)) }
                }
                let end = text.utf16.count
                switch start {
                case .all: selectedRange = NSRange(location: 0, length: end)
                case .end: selectedRange = NSRange(location: end, length: 0)
                case let .range(range): if range.upperBound <= end { selectedRange = range }
                }
                // Out from under the keyboard, once that is up.
                try? await Task.sleep(for: .milliseconds(400))
                reveal(below: 24)
            }
        }

        /// Scrolls the sheet or the page it is in until it is seen, and this much under it.
        func reveal(below: CGFloat) {
            var above = superview
            while let view = above, !(view is UIScrollView) { above = view.superview }
            guard let page = above as? UIScrollView else { return }
            page.scrollRectToVisible(convert(CGRect(x: 0, y: -24, width: bounds.width, height: bounds.height + 24 + below), to: page), animated: true)
        }

        override func paste(_ sender: Any?) {
            if let pasted = UIPasteboard.general.string, typed?.onPaste(pasted) == true { return }
            super.paste(sender)
        }

        override var keyCommands: [UIKeyCommand]? {
            func command(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
                let key = UIKeyCommand(input: input, modifierFlags: flags, action: action)
                key.wantsPriorityOverSystemBehavior = true
                return key
            }
            var all = [command(UIKeyCommand.inputEscape, [], #selector(escapeKey)), command("\t", .shift, #selector(backTabKey))]
            if typed?.offers == true || !many { all.append(command("\t", [], #selector(tabKey))) }
            if !many, typed?.isName == false { all.append(command("\r", .shift, #selector(lineKey))) }
            if typed?.offers == true {
                all += [command(UIKeyCommand.inputUpArrow, [], #selector(upKey)), command(UIKeyCommand.inputDownArrow, [], #selector(downKey))]
            }
            return all
        }

        @objc private func escapeKey() { _ = typed?.press(.escape) }
        @objc private func tabKey() { _ = typed?.press(.tab) }
        @objc private func backTabKey() { _ = typed?.press(.backTab) }
        @objc private func upKey() { _ = typed?.press(.up) }
        @objc private func downKey() { _ = typed?.press(.down) }
        @objc private func lineKey() { replace(selectedRange, with: "\n") }
    }
}
#endif

// MARK: - A press beside it

extension View {
    /// A press outside this view takes the keyboard from what is typed in it, once whatever was pressed
    /// has done its work: nothing moves away under the pointer.
    func leavesOnPressOutside(_ fields: [TypedText]) -> some View { background { PressOutside(fields: fields) } }
}

#if os(macOS)
private struct PressOutside: NSViewRepresentable {
    let fields: [TypedText]
    func makeNSView(context: Context) -> Watch { Watch() }
    func updateNSView(_ view: Watch, context: Context) { view.fields = fields }
    static func dismantleNSView(_ view: Watch, coordinator: ()) { view.stop() }

    final class Watch: NSView {
        var fields: [TypedText] = []
        private var monitor: Any?
        private var outside = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                guard let self, event.window === self.window, self.fields.contains(where: \.focused) else { return event }
                if event.type == .leftMouseDown {
                    // The second press of a double click on a row was meant to open it as well.
                    self.outside = event.clickCount == 1 && !self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                } else if self.outside {
                    self.outside = false
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(30))
                        guard let window = self.window, self.fields.contains(where: { $0.focused && !$0.took && !$0.listed }) else { return }
                        window.makeFirstResponder(nil)
                    }
                }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
#else
private struct PressOutside: UIViewRepresentable {
    let fields: [TypedText]
    func makeUIView(context: Context) -> Watch { Watch() }
    func updateUIView(_ view: Watch, context: Context) { view.fields = fields }

    final class Watch: UIView, UIGestureRecognizerDelegate {
        var fields: [TypedText] = []
        private var tap: UITapGestureRecognizer?

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

        override func willMove(toWindow next: UIWindow?) {
            super.willMove(toWindow: next)
            if let tap { tap.view?.removeGestureRecognizer(tap) }
            tap = nil
            guard let next else { return }
            let new = UITapGestureRecognizer(target: self, action: #selector(tapped))
            new.cancelsTouchesInView = false
            new.delegate = self
            next.addGestureRecognizer(new)
            tap = new
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc private func tapped(_ tap: UITapGestureRecognizer) {
            guard fields.contains(where: \.focused), !bounds.contains(tap.location(in: self)) else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                guard fields.contains(where: { $0.focused && !$0.took && !$0.listed }) else { return }
                window?.endEditing(true)
            }
        }
    }
}
#endif
