import SwiftUI

// The colours of code, the same ones wherever it is typed or read (docs/design.md): `CodeText` shows
// it, `CodePaint` colours what stands in a text view, and `CodeInput` is a field for it.

extension Syntax {
    /// How a stretch of code looks. Of a reference the braces step back and the name stays; one that
    /// leads nowhere is underlined, as a mistake is.
    enum Look: String, Sendable {
        case key, string, number, literal, comment, punct, variable, brace, path, broken

        var ink: Ink {
            switch self {
            case .key: .syntaxType
            case .string: .syntaxString
            case .number, .path: .syntaxNumber
            case .literal: .syntaxLiteral
            case .comment, .punct, .brace: .fgSubtle
            case .variable, .broken: .warning
            }
        }
    }

    struct Stretch: Equatable, Sendable {
        let range: NSRange
        let look: Look
    }

    /// The parts of a text as they look, in order; between them it is only text.
    static func looks(_ text: String, _ lang: Lang, isBroken: (Reference) -> Bool = { _ in false }) -> [Stretch] {
        let whole = text as NSString
        return parts(text, lang).flatMap { part -> [Stretch] in
            guard part.kind == .reference else { return [Stretch(range: part.range, look: Look(rawValue: part.kind.rawValue) ?? .punct)] }
            let blank = CharacterSet.whitespacesAndNewlines
            var from = part.range.location + 3, to = NSMaxRange(part.range) - 2
            while from < to, let c = UnicodeScalar(whole.character(at: from)), blank.contains(c) { from += 1 }
            while to > from, let c = UnicodeScalar(whole.character(at: to - 1)), blank.contains(c) { to -= 1 }
            let broken = Reference.whole(whole.substring(with: part.range)).map(isBroken) ?? false
            return [Stretch(range: NSRange(location: part.range.location, length: from - part.range.location), look: .brace),
                    Stretch(range: NSRange(location: from, length: to - from), look: broken ? .broken : .path),
                    Stretch(range: NSRange(location: to, length: NSMaxRange(part.range) - to), look: .brace)]
        }
    }

    /// A text in its colours; what has none takes that of the view it stands in. `breaks`: a long value
    /// goes on in the next line between its parts, as `String.followed` does, and not inside a "${{".
    static func coloured(_ text: String, _ lang: Lang, on ground: Ground, breaks: Bool = false) -> AttributedString {
        let whole = text as NSString
        let steps = breaks && whole.length <= 1000 ? CharacterSet(charactersIn: "/@:?&=,-") : nil
        func splits(_ at: Int) -> Bool {
            guard let steps, at + 1 < whole.length, let c = UnicodeScalar(whole.character(at: at)), steps.contains(c) else { return false }
            return UnicodeScalar(whole.character(at: at + 1)).map { !steps.contains($0) } ?? true
        }
        func piece(_ range: NSRange) -> String {
            guard steps != nil else { return whole.substring(with: range) }
            var out = "", from = range.location
            for at in range.location..<NSMaxRange(range) where splits(at) {
                out += whole.substring(with: NSRange(location: from, length: at + 1 - from)) + "\u{200B}"
                from = at + 1
            }
            return out + whole.substring(with: NSRange(location: from, length: NSMaxRange(range) - from))
        }
        var out = AttributedString(), at = 0
        for stretch in looks(text, lang) {
            if stretch.range.location > at { out += AttributedString(piece(NSRange(location: at, length: stretch.range.location - at))) }
            var said = piece(stretch.range)
            if steps != nil, stretch.look == .brace, said.hasPrefix("${") { said.insert("\u{2060}", at: said.index(after: said.startIndex)) }
            var part = AttributedString(said)
            part.foregroundColor = stretch.look.ink.color(on: ground)
            if stretch.look == .comment { part.inlinePresentationIntent = .emphasized }
            out += part
            at = NSMaxRange(stretch.range)
        }
        if at < whole.length { out += AttributedString(piece(NSRange(location: at, length: whole.length - at))) }
        return out
    }
}

/// Code to read, in its colours. It takes its letters and the colour of plain text from outside, as any
/// text does: `CodeText(command, .shell).type(.caption, mono: true).foregroundStyle(.fg)`. Never made
/// of a value that is hidden.
struct CodeText: View {
    let text: String
    let lang: Syntax.Lang
    /// A long value goes on in the next line between its parts. A screen reader still reads it whole.
    var breaks = false
    /// A command that is copied by eye: it goes on in the next line between its words, not at a hyphen in one.
    var holds = false
    /// Its lines after one another, where there is room for one.
    var flat = false
    @Environment(\.ground) private var ground

    init(_ text: String, _ lang: Syntax.Lang, breaks: Bool = false, holds: Bool = false, flat: Bool = false) {
        self.text = text
        self.lang = lang
        self.breaks = breaks
        self.holds = holds
        self.flat = flat
    }

    var body: some View {
        let coloured = Syntax.coloured(text, lang, on: ground, breaks: breaks)
        let shown = Text(holds ? coloured.held : flat ? coloured.inOneLine : coloured)
        // A hyphen at the end of a line would read as part of it.
        Group { if breaks || holds { shown.accessibilityLabel(text) } else { shown } }.unhyphenated()
    }
}

extension AttributedString {
    /// `String.inOneLine` for a text that has its colours already: a comment in it ends where its line did.
    var inOneLine: AttributedString {
        let all = characters
        guard all.contains(where: \.isNewline) else { return self }
        var out = AttributedString(), at = startIndex
        while let first = all[at...].firstIndex(where: { !$0.isWhitespace }) {
            let end = all[first...].firstIndex(where: \.isNewline) ?? endIndex
            let last = all[first..<end].lastIndex { !$0.isWhitespace } ?? first
            if !out.characters.isEmpty { out += AttributedString(" ") }
            out += AttributedString(self[first...last])
            at = end
        }
        return out
    }

    /// The same with hyphens a line does not break at. They are put in once it has its colours, which know an option by its own.
    var held: AttributedString {
        var out = self
        while let hyphen = out.range(of: "-") { out.characters.replaceSubrange(hyphen, with: "\u{2011}") }
        return out
    }

    /// The same with a colour for what has none. Texts are joined so, not by putting one into the words of another: those
    /// have a language of their own, and with it hyphens (`unhyphenated`).
    func inked(_ ink: Ink, on ground: Ground) -> AttributedString {
        var out = self
        out.mergeAttributes(AttributeContainer().foregroundColor(ink.color(on: ground)), mergePolicy: .keepCurrent)
        return out
    }
}

// MARK: - In a text view

/// Colours the text of a text view as it is typed. Only attributes change, and only where a stretch
/// looks otherwise than before: the text, the caret and what can be undone stay as they are, and a long
/// text is not laid out anew for a letter.
@MainActor
struct CodePaint {
    typealias Attributes = [NSAttributedString.Key: Any]

    /// How a stretch was painted, to tell what has to change.
    static let mark = NSAttributedString.Key("servera.look")

    let base: Attributes
    let ground: Ground

    private static var made: [String: GridColor] = [:]

    static func colour(_ look: Syntax.Look, _ ground: Ground) -> GridColor {
        let name = "\(look).\(ground)"
        if let known = made[name] { return known }
        let new = GridColor(look.ink.color(on: ground))
        made[name] = new
        return new
    }

    private static func italic(_ font: CodeFont) -> CodeFont {
        #if os(macOS)
        NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        #else
        font.fontDescriptor.withSymbolicTraits([.traitItalic, .traitMonoSpace]).map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
        #endif
    }

    private func attributes(_ look: Syntax.Look?) -> Attributes { look.map { base.merging(colours($0)) { $1 } } ?? base }

    /// What a look adds to the letters it stands in.
    func colours(_ look: Syntax.Look) -> Attributes {
        var all: Attributes = [Self.mark: look.rawValue, .foregroundColor: Self.colour(look, ground)]
        if look == .comment, let font = base[.font] as? CodeFont { all[.font] = Self.italic(font) }
        if look == .broken { all[.underlineStyle] = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue }
        return all
    }

    /// `afresh` where the letters themselves changed: their size, the ground, or what an undo brought back.
    func paint(_ storage: NSTextStorage, _ looks: [Syntax.Stretch], afresh: Bool) {
        storage.beginEditing()
        if afresh { storage.setAttributes(base, range: NSRange(location: 0, length: storage.length)) }
        func put(_ from: Int, _ to: Int, _ look: Syntax.Look?) {
            guard to > from, to <= storage.length else { return }
            let range = NSRange(location: from, length: to - from)
            var same = NSRange()
            let was = storage.attribute(Self.mark, at: from, longestEffectiveRange: &same, in: range) as? String
            if was != look?.rawValue || same != range || !wears(look, range) { storage.setAttributes(attributes(look), range: range) }
        }
        // What is typed or pasted over a coloured stretch takes over its mark, but not its colour.
        func wears(_ look: Syntax.Look?, _ range: NSRange) -> Bool {
            guard let look else { return true }
            var same = NSRange()
            let ink = storage.attribute(.foregroundColor, at: range.location, longestEffectiveRange: &same, in: range) as? GridColor
            return ink == Self.colour(look, ground) && same == range
        }
        var at = 0
        for stretch in looks {
            put(at, stretch.range.location, nil)
            put(stretch.range.location, NSMaxRange(stretch.range), stretch.look)
            at = NSMaxRange(stretch.range)
        }
        put(at, storage.length, nil)
        storage.endEditing()
    }
}

// MARK: - A field

/// A field of a form for a command, a value or a document, in its colours as it is typed. It wraps and
/// grows with its text; its ground and its room around are its owner's, as with a `TextField`.
struct CodeInput: View {
    let label: String
    @Binding var text: String
    let lang: Syntax.Lang
    var prompt = ""
    /// The prompt is an example of what is typed, and not a word for an empty field.
    var example = false
    var step = TypeStep.caption
    var lines = 1...6
    /// One line that moves sideways, in a bar that cannot grow.
    var line = false
    /// Return begins a line, as in every field of several; elsewhere it sends the form.
    var breaks = false
    /// What stays of the line breaks in what is pasted.
    var keeps = CodeField.Breaks.all
    /// It is typed in ASCII, as an address is, though its language is a value's.
    var ascii = false
    @Binding var focused: Bool
    /// Return, where it is the field's own to use; in a field where that begins a line, with ⌘ or Control.
    var onSubmit: (() -> Void)?
    var onEscape: (() -> Void)?
    var onTab: () -> Void = {}
    var onPaste: ((String) -> Bool)?
    @State private var handle = CodeHandle()
    @State private var has = false
    @Environment(\.pressReturn) private var pressReturn
    @Environment(\.asked) private var asked
    @Environment(\.dynamicTypeSize) private var size
    @Environment(Wants.self) private var wants: Wants?

    var body: some View {
        CodeField(text: $text, kind: .code(lang), label: label, handle: handle, step: step, size: size, line: line,
                  heights: height(lines.lowerBound)...height(line ? lines.lowerBound : lines.upperBound),
                  breaks: breaks, escapes: onEscape != nil, keeps: keeps, ascii: ascii, runs: breaks && onSubmit != nil, onFocus: { has = $0; focused = $0 }, onPaste: onPaste, onKey: { key in
            switch key {
            case .enter where !breaks:
                if let onSubmit { onSubmit() } else { pressReturn() }
                return true
            case .run where breaks:
                onSubmit?()
                return onSubmit != nil
            case .leave:
                onEscape?()
                return onEscape != nil
            case .tab: onTab()
            default: break
            }
            return false
        })
        .frame(maxWidth: .infinity, alignment: .leading)
        // An empty field is as high as the word that stands for it.
        .background(alignment: lines.lowerBound > 1 ? .topLeading : .leading) {
            if text.isEmpty { Text(prompt).font(.step(example ? step : .body, mono: example)).foregroundStyle(.fgSubtle).lineLimit(1).accessibilityHidden(true) }
        }
        .onChange(of: focused) { _, now in
            guard now != has else { return }
            if now { handle.focus(atEnd: true) } else { handle.blur() }
        }
        .onChange(of: asked) { _, now in if now > 0 { handle.focus(atEnd: true) } }
        .onChange(of: text) { wants?.forget() }
    }

    private func height(_ lines: Int) -> CGFloat { CodeInk.height(of: lines, step, size) }
}

/// The same with the ground of a field, where nothing else stands in it. What is copied from a terminal
/// brings the end of its line, which is no part of a value.
struct CodeLine: View {
    let label: String
    @Binding var text: String
    let lang: Syntax.Lang
    var prompt = ""
    var wrong = false
    var onSubmit: (() -> Void)?
    var onPaste: ((String) -> Bool)?
    @State private var focused = false

    var body: some View {
        CodeInput(label: label, text: $text, lang: lang, prompt: prompt, example: true, step: .body, keeps: .within, focused: $focused, onSubmit: onSubmit, onPaste: onPaste)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(minHeight: Size.field)
            .contentShape(.rect)
            .onTapGesture { focused = true }
            .modifier(FieldGround(focused: focused, wrong: wrong))
    }
}

extension EnvironmentValues {
    /// What Return does in a field that is not SwiftUI's own, which `onSubmit` does not hear.
    @Entry var pressReturn: @MainActor () -> Void = {}
}
