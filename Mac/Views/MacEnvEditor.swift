import AppKit
import SwiftUI

/// A .env file to edit: the names, the values, comments and every ${{…}} reference in their own
/// colours as it is typed, and the references a value can use listed at the caret when "$" or
/// "${{" is typed (↑ ↓ move, Return or Tab inserts, Esc closes). The dashboard's RawEditor, in the
/// Mac's own text view, so undo, find and the services menu work as anywhere on the Mac.
struct MacEnvEditor: View {
    @Binding var text: String
    let references: SvcReferenceSet
    var placeholder = "NAME=value"
    @State private var model = MacEnvEditorModel()

    var body: some View {
        ZStack(alignment: .topLeading) {
            MacEnvTextView(text: $text, model: model)
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: MacEnvEditorModel.fontSize, design: .monospaced))
                    .foregroundStyle(DS.fgSubtle)
                    .padding(.leading, MacEnvEditorModel.inset.width + 5)
                    .padding(.top, MacEnvEditorModel.inset.height)
                    .allowsHitTesting(false)
            }
            if model.open {
                list
                    .offset(x: max(8, model.caret.minX - 10), y: model.caret.maxY + 6)
                    .transition(.opacity)
            }
        }
        .onAppear { model.references = references }
        .onChange(of: references.candidates.count) { model.references = references }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.shown.enumerated()), id: \.element.candidate) { i, match in
                SvcCandidateRow(match: match, references: references, active: i == model.active)
                    .onHover { if $0 { model.active = i } }
                    .onTapGesture { model.pick(i) }
            }
            if model.matches.count > model.shown.count {
                Text("\(model.matches.count - model.shown.count) more: keep typing to narrow")
                    .ds(DS.Text.micro).foregroundStyle(DS.fgSubtle)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(6)
        .frame(width: 380)
        .dsMaterial(radius: DS.Radius.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Variables to reference")
    }
}

/// The editor's state shared by the text view and the list over it.
@MainActor
@Observable
final class MacEnvEditorModel {
    static let fontSize: CGFloat = 13
    static let inset = NSSize(width: 14, height: 12)
    static let listed = 10
    /// Lines a little apart, as the dashboard's editor sets them.
    static let paragraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = 1.35
        return p
    }()

    weak var textView: NSTextView?
    var references = SvcReferenceSet()
    /// Where the "$" being typed starts (UTF-16), while a reference is being typed.
    private(set) var start: Int?
    private var dismissed: Int?
    private(set) var matches: [SvcMatch] = []
    var active = 0
    /// The caret's line, in the editor's own coordinates.
    private(set) var caret: CGRect = .zero

    var open: Bool { start != nil && start != dismissed && !matches.isEmpty }
    var shown: [SvcMatch] { Array(matches.prefix(Self.listed)) }

    /// Reads what is being typed at the caret, and where the caret is drawn. Only typing opens the
    /// list: a click into a reference already written leaves it closed.
    func update(typing typed: Bool = false) {
        guard let view = textView else { return }
        guard typed || start != nil else { return }
        let string = view.string
        let location = view.selectedRange().location
        guard view.selectedRange().length == 0, location <= (string as NSString).length,
              let caretIndex = String.Index(utf16Offset: location, in: string).samePosition(in: string),
              let typing = SvcRefs.atCaret(string, caret: caretIndex)
        else {
            start = nil
            matches = []
            return
        }
        let at = typing.start.utf16Offset(in: string)
        if at != start { active = 0; if dismissed != at { dismissed = nil } }
        start = at
        matches = SvcRefs.rank(typing.query, references.candidates)
        active = min(active, max(0, shown.count - 1))
        caret = caretRect(in: view, at: location)
    }

    func move(_ by: Int) {
        let n = shown.count
        guard n > 0 else { return }
        active = (active + by + n) % n
    }

    func close() { dismissed = start }

    /// Writes the chosen reference over what was typed, through the text view so it can be undone.
    func pick(_ index: Int) {
        guard let view = textView, let start, index < shown.count else { return }
        let string = view.string as NSString
        let caret = view.selectedRange().location
        var end = caret
        // A "}}" already after the caret closes the reference: it is replaced, not doubled.
        let rest = string.substring(from: caret)
        if let closing = rest.prefixMatch(of: #/\s*\}\}/#) {
            end += rest[closing.range].utf16.count
        }
        let reference = "${{\(shown[index].candidate.path)}}"
        let range = NSRange(location: start, length: end - start)
        if view.shouldChangeText(in: range, replacementString: reference) {
            view.replaceCharacters(in: range, with: reference)
            view.didChangeText()
        }
        view.setSelectedRange(NSRange(location: start + (reference as NSString).length, length: 0))
        self.start = nil
        matches = []
        view.window?.makeFirstResponder(view)
    }

    private func caretRect(in view: NSTextView, at location: Int) -> CGRect {
        guard let layout = view.layoutManager, let container = view.textContainer, let scroll = view.enclosingScrollView else { return .zero }
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: location, length: 0), actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        if location >= (view.string as NSString).length, let last = layout.extraLineFragmentRect as CGRect?, last.height > 0,
           view.string.hasSuffix("\n") {
            rect = last
        }
        rect.origin.x += view.textContainerOrigin.x
        rect.origin.y += view.textContainerOrigin.y
        let inScroll = view.convert(rect, to: scroll)
        // NSScrollView is not flipped: SwiftUI's origin is its top left.
        return scroll.isFlipped ? inScroll : CGRect(x: inScroll.minX, y: scroll.bounds.height - inScroll.maxY,
                                                    width: inScroll.width, height: inScroll.height)
    }

    // MARK: Colours

    /// The dashboard's code colours (--syntax-*): names as types, "=" quiet, values as strings,
    /// numbers and true/false as literals, references in a tint of their own (amber when they point
    /// at nothing known), comments quiet and italic. A line that is not NAME=value stays muted.
    func highlight(_ view: NSTextView) {
        guard let storage = view.textStorage else { return }
        let string = view.string
        let ns = string as NSString
        let regular = NSFont.monospacedSystemFont(ofSize: Self.fontSize, weight: .regular)
        let bold = NSFont.monospacedSystemFont(ofSize: Self.fontSize, weight: .medium)
        let italic = NSFontManager.shared.convert(regular, toHaveTrait: .italicFontMask)
        let fg = NSColor(DS.fg), muted = NSColor(DS.fgMuted), subtle = NSColor(DS.fgSubtle)
        let name = NSColor(DS.syntaxNumber), value = NSColor(DS.syntaxString), literal = NSColor(DS.syntaxLiteral)
        let ref = NSColor(DS.syntaxType), warning = NSColor(DS.warning)
        let known = references.refs == nil ? nil : references.known
        let base: [NSAttributedString.Key: Any] = [.font: regular, .foregroundColor: fg, .paragraphStyle: Self.paragraph]
        storage.beginEditing()
        storage.setAttributes(base, range: NSRange(location: 0, length: ns.length))
        var lineStart = 0
        for line in string.split(separator: "\n", omittingEmptySubsequences: false) {
            let length = line.utf16.count
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("#") {
                storage.addAttributes([.foregroundColor: subtle, .font: italic], range: NSRange(location: lineStart, length: length))
            } else if let eq = line.firstIndex(of: "=") {
                let keyLength = line[..<eq].utf16.count
                storage.addAttributes([.font: bold, .foregroundColor: name], range: NSRange(location: lineStart, length: keyLength))
                storage.addAttributes([.foregroundColor: subtle], range: NSRange(location: lineStart + keyLength, length: 1))
                let raw = String(line[line.index(after: eq)...])
                let bare = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                let isLiteral = !bare.isEmpty && (Double(bare) != nil || ["true", "false", "yes", "no", "on", "off"].contains(bare.lowercased()))
                var at = lineStart + keyLength + 1
                storage.addAttributes([.foregroundColor: isLiteral ? literal : value], range: NSRange(location: at, length: raw.utf16.count))
                for part in SvcRefs.split(raw, known: known) {
                    let n = part.text.utf16.count
                    if part.ref {
                        storage.addAttributes([.backgroundColor: (part.known ? ref : warning).withAlphaComponent(0.16),
                                               .foregroundColor: part.known ? ref : warning],
                                              range: NSRange(location: at, length: n))
                    }
                    at += n
                }
            } else if !trimmed.isEmpty {
                // Not a NAME=value line: muted, as the parser below the editor names the problem.
                storage.addAttributes([.foregroundColor: muted], range: NSRange(location: lineStart, length: length))
            }
            lineStart += length + 1
        }
        storage.endEditing()
        view.typingAttributes = base
    }
}

/// The text view under the editor: mono, the dashboard's field colours, no smart quotes or
/// substitutions (a .env file is code), its keys going to the list while it is open.
private struct MacEnvTextView: NSViewRepresentable {
    @Binding var text: String
    let model: MacEnvEditorModel

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        guard let view = scroll.documentView as? NSTextView else { return scroll }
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
        view.textContainerInset = MacEnvEditorModel.inset
        view.insertionPointColor = NSColor(DS.fg)
        view.selectedTextAttributes = [.backgroundColor: NSColor(DS.fg).withAlphaComponent(0.18)]
        view.font = .monospacedSystemFont(ofSize: MacEnvEditorModel.fontSize, weight: .regular)
        view.defaultParagraphStyle = MacEnvEditorModel.paragraph
        view.string = text
        view.setAccessibilityLabel("Variables in .env format")
        model.textView = view
        model.highlight(view)
        DispatchQueue.main.async { view.window?.makeFirstResponder(view); view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0)) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text {
            view.string = text
            model.highlight(view)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacEnvTextView
        init(_ parent: MacEnvTextView) { self.parent = parent }

        func textDidChange(_ note: Notification) {
            guard let view = note.object as? NSTextView else { return }
            parent.text = view.string
            MainActor.assumeIsolated {
                parent.model.highlight(view)
                parent.model.update(typing: true)
            }
        }

        func textViewDidChangeSelection(_ note: Notification) {
            MainActor.assumeIsolated { parent.model.update() }
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            MainActor.assumeIsolated {
                let model = parent.model
                guard model.open else { return false }
                switch selector {
                case #selector(NSResponder.moveDown(_:)): model.move(1)
                case #selector(NSResponder.moveUp(_:)): model.move(-1)
                case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): model.pick(model.active)
                case #selector(NSResponder.cancelOperation(_:)): model.close()
                default: return false
                }
                return true
            }
        }
    }
}
