import AppKit
import SwiftUI

/// A YAML file to edit, coloured as it is typed (yamlHighlight.tsx): keys, strings, numbers,
/// literals, comments, anchors and the ${VAR}s the import asks for. Tab indents with two spaces, as
/// YAML takes no tabs; the line the parser stopped at is marked. The Mac's own text view, so undo,
/// find and the services menu work as anywhere on the Mac.
struct MacYAMLEditor: View {
    @Binding var text: String
    let model: MacYAMLEditorModel
    var placeholder = ""
    var invalid = false
    var errorLine: Int?
    @State private var focused = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Sized by the space it is given, never asking for more: a text view that answers with
            // what it was offered makes a window that fits its content grow without end.
            GeometryReader { geo in
                MacYAMLTextView(text: $text, model: model, errorLine: errorLine, focused: $focused)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: MacYAMLEditorModel.fontSize, design: .monospaced))
                    .lineSpacing(MacYAMLEditorModel.lineHeight - 15)
                    .foregroundStyle(DS.fgSubtle)
                    .padding(.leading, MacYAMLEditorModel.inset.width + 5)
                    .padding(.top, MacYAMLEditorModel.inset.height + 2)
                    .allowsHitTesting(false)
            }
        }
        .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .strokeBorder(invalid ? DS.danger.opacity(0.5) : focused ? DS.accent : DS.border, lineWidth: focused && !invalid ? 1.5 : 1)
        }
    }
}

/// The editor's text view, for the page to move the caret (Go to Line).
@MainActor
@Observable
final class MacYAMLEditorModel {
    static let fontSize: CGFloat = 12
    static let lineHeight: CGFloat = 20
    static let inset = NSSize(width: 12, height: 12)
    static let paragraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = lineHeight
        p.maximumLineHeight = lineHeight
        return p
    }()

    weak var textView: NSTextView?

    /// Puts the caret at the start of a line and brings it a third of the way down.
    func goTo(line: Int) {
        guard let view = textView else { return }
        let lines = view.string.components(separatedBy: "\n")
        let offset = lines.prefix(max(0, line - 1)).reduce(0) { $0 + ($1 as NSString).length + 1 }
        let location = min(offset, (view.string as NSString).length)
        view.window?.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: location, length: 0))
        if let scroll = view.enclosingScrollView {
            let y = max(0, CGFloat(line - 1) * Self.lineHeight - scroll.contentView.bounds.height / 3)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    // MARK: Colours

    private static let key = try! NSRegularExpression(
        pattern: #"^((?:"[^"]*"|'[^']*'|[^\s#'"\-\[\]{},][^:#]*?|-(?=\S)[^:#]*?))(\s*)(:)(?=\s|$)"#)
    private static let token = try! NSRegularExpression(
        pattern: #"(\s#.*$)|("(?:[^"\\]|\\.)*"?)|('(?:[^']|'')*'?)|(\$\{[^}]*\}?)|([&*][\w.-]+)|(<<)|(?:^|(?<=[\s,\[{]))(-?\d+(?:\.\d+)?(?=[\s,\]}]|$))|(?:^|(?<=[\s,\[{]))(true|false|null|yes|no|on|off|~)(?=[\s,\]}]|$)|([\[\]{},])"#,
        options: [.caseInsensitive])
    private static let variable = try! NSRegularExpression(pattern: #"\$\{[^}]*\}?"#)

    func highlight(_ view: NSTextView) {
        guard let storage = view.textStorage else { return }
        let string = view.string as NSString
        let regular = NSFont.monospacedSystemFont(ofSize: Self.fontSize, weight: .regular)
        let italic = NSFontManager.shared.convert(regular, toHaveTrait: .italicFontMask)
        let fg = NSColor(DS.fg), subtle = NSColor(DS.fgSubtle), warning = NSColor(DS.warning)
        let keyColor = NSColor(DS.syntaxType), stringColor = NSColor(DS.syntaxString)
        let number = NSColor(DS.syntaxNumber), literal = NSColor(DS.syntaxLiteral)
        let base: [NSAttributedString.Key: Any] = [.font: regular, .foregroundColor: fg, .paragraphStyle: Self.paragraph]
        storage.beginEditing()
        storage.setAttributes(base, range: NSRange(location: 0, length: string.length))
        var lineStart = 0
        for line in view.string.components(separatedBy: "\n") {
            let ns = line as NSString
            var at = 0
            while at < ns.length, ns.character(at: at) == 32 { at += 1 }
            if at < ns.length, ns.character(at: at) == 35 { // #
                storage.addAttributes([.foregroundColor: subtle, .font: italic], range: NSRange(location: lineStart + at, length: ns.length - at))
                lineStart += ns.length + 1
                continue
            }
            // List items: "- " (possibly nested "- - ").
            while at < ns.length, ns.character(at: at) == 45, at + 1 >= ns.length || ns.character(at: at + 1) == 32 {
                var end = at + 1
                while end < ns.length, ns.character(at: end) == 32 { end += 1 }
                storage.addAttribute(.foregroundColor, value: subtle, range: NSRange(location: lineStart + at, length: end - at))
                at = end
            }
            var rest = NSRange(location: at, length: ns.length - at)
            if let m = Self.key.firstMatch(in: line, range: rest) {
                storage.addAttribute(.foregroundColor, value: keyColor, range: NSRange(location: lineStart + m.range(at: 1).location, length: m.range(at: 1).length))
                storage.addAttribute(.foregroundColor, value: subtle, range: NSRange(location: lineStart + m.range(at: 3).location, length: 1))
                let end = m.range.location + m.range.length
                rest = NSRange(location: end, length: ns.length - end)
            }
            for m in Self.token.matches(in: line, range: rest) {
                func paint(_ group: Int, _ attrs: [NSAttributedString.Key: Any]) -> Bool {
                    let r = m.range(at: group)
                    guard r.location != NSNotFound else { return false }
                    storage.addAttributes(attrs, range: NSRange(location: lineStart + r.location, length: r.length))
                    return true
                }
                if paint(1, [.foregroundColor: subtle, .font: italic]) { continue }
                for group in [2, 3] where m.range(at: group).location != NSNotFound {
                    let r = m.range(at: group)
                    storage.addAttribute(.foregroundColor, value: stringColor, range: NSRange(location: lineStart + r.location, length: r.length))
                    for v in Self.variable.matches(in: line, range: r) {
                        storage.addAttribute(.foregroundColor, value: warning, range: NSRange(location: lineStart + v.range.location, length: v.range.length))
                    }
                }
                if m.range(at: 2).location != NSNotFound || m.range(at: 3).location != NSNotFound { continue }
                if paint(4, [.foregroundColor: warning]) { continue }
                if paint(5, [.foregroundColor: literal]) || paint(6, [.foregroundColor: literal]) { continue }
                if paint(7, [.foregroundColor: number]) { continue }
                if paint(8, [.foregroundColor: literal]) { continue }
                _ = paint(9, [.foregroundColor: subtle])
            }
            lineStart += ns.length + 1
        }
        storage.endEditing()
        view.typingAttributes = base
    }
}

/// The text view: mono, no substitutions (YAML is code), Tab as two spaces, the error line tinted
/// behind its text with a mark at its left.
private struct MacYAMLTextView: NSViewRepresentable {
    @Binding var text: String
    let model: MacYAMLEditorModel
    let errorLine: Int?
    @Binding var focused: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let view = YAMLTextView()
        view.onFocus = { on in context.coordinator.parent.focused = on }
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = true
        view.autoresizingMask = [.width]
        // Long lines run on, as the dashboard's editor (wrap="off") lets them.
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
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
        view.textContainerInset = MacYAMLEditorModel.inset
        view.insertionPointColor = NSColor(DS.fg)
        view.selectedTextAttributes = [.backgroundColor: NSColor(DS.accent).withAlphaComponent(0.28)]
        view.font = .monospacedSystemFont(ofSize: MacYAMLEditorModel.fontSize, weight: .regular)
        view.defaultParagraphStyle = MacYAMLEditorModel.paragraph
        view.string = text
        view.setAccessibilityLabel("Compose file")
        scroll.documentView = view
        model.textView = view
        model.highlight(view)
        return scroll
    }

    /// As much as it is given: the text scrolls inside, it never asks the window to grow.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        // An unbounded proposal (asking for an ideal size) gets a modest one, not infinity.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 320
        let height = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 240
        return CGSize(width: width, height: height)
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? YAMLTextView else { return }
        if view.string != text {
            view.string = text
            model.highlight(view)
        }
        if view.errorLine != errorLine {
            view.errorLine = errorLine
            view.needsDisplay = true
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacYAMLTextView
        init(_ parent: MacYAMLTextView) { self.parent = parent }

        func textDidChange(_ note: Notification) {
            guard let view = note.object as? NSTextView else { return }
            parent.text = view.string
            MainActor.assumeIsolated { parent.model.highlight(view) }
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertTab(_:)) else { return false }
            view.insertText("  ", replacementRange: view.selectedRange())
            return true
        }
    }
}

private final class YAMLTextView: NSTextView {
    var errorLine: Int?
    var onFocus: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocus?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocus?(false) }
        return ok
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let line = errorLine, line > 0 else { return }
        let y = textContainerOrigin.y + CGFloat(line - 1) * MacYAMLEditorModel.lineHeight
        let band = NSRect(x: 0, y: y, width: max(bounds.width, enclosingScrollView?.bounds.width ?? 0), height: MacYAMLEditorModel.lineHeight)
        NSColor(DS.danger).withAlphaComponent(0.14).setFill()
        band.fill()
        NSColor(DS.danger).setFill()
        NSRect(x: 0, y: y, width: 2, height: MacYAMLEditorModel.lineHeight).fill()
    }
}
