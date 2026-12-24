#if os(iOS)
import SwiftUI
import Testing
import UIKit
@testable import Servera

/// The editor of queries and documents, laid out as a page lays it out.
@MainActor
struct CodeFieldTests {
    private func field(_ text: String, _ refusal: Refusal?) throws -> CodeView {
        let host = UIHostingController(rootView: CodeField(text: .constant(text), kind: .shell, label: "Query", refusal: refusal, heights: 72...400).frame(width: 320))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        func find(_ view: UIView) -> CodeView? { view as? CodeView ?? view.subviews.lazy.compactMap(find).first }
        let view = try #require(find(host.view))
        view.layoutIfNeeded()
        return view
    }

    private func note(_ view: CodeView) -> UITextView? { view.subviews.compactMap { $0 as? UITextView }.first }

    private func top(_ line: String, in view: CodeView) -> CGFloat {
        let at = view.layoutManager.glyphIndexForCharacter(at: (view.text as NSString).range(of: line).location)
        return view.layoutManager.lineFragmentRect(forGlyphAt: at, effectiveRange: nil).minY
    }

    @Test func opensWithoutAnythingWrong() throws { #expect(try note(field("select 1", nil)) == nil) }

    @Test func saysWhatIsWrongUnderItsLine() throws {
        let text = "select nothing,\n1 + 1\nfrom mark"
        let view = try field(text, Refusal(text: "Column \"nothing\" does not exist", at: (text as NSString).range(of: "nothing")))
        let note = try #require(note(view))
        #expect(note.text == "Column \"nothing\" does not exist")
        #expect(note.frame.minY > 0 && note.frame.maxY <= top("1 + 1", in: view))
        #expect(note.frame.height >= note.sizeThatFits(CGSize(width: note.frame.width, height: .greatestFiniteMagnitude)).height)
    }

    @Test func makesRoomUnderTheLastLine() throws {
        let text = "select 1,\n2,\n3,\n4,\n5,\nnothing"
        let plain = try field(text, nil), view = try field(text, Refusal(text: "Column \"nothing\" does not exist", more: "Perhaps you meant to reference the column \"orders.nothing_at_all\", or one of a table that is not in the list yet.", at: (text as NSString).range(of: "nothing")))
        let note = try #require(note(view))
        #expect(note.frame.minY > top("nothing", in: view) && note.frame.maxY <= view.bounds.height)
        #expect(view.bounds.height > plain.bounds.height)
        #expect(note.frame.height >= note.sizeThatFits(CGSize(width: note.frame.width, height: .greatestFiniteMagnitude)).height)
    }

    /// What is said without a place stands under the field, not in it.
    @Test func leavesOutWhatHasNoPlace() throws { #expect(try note(field("select 1", Refusal(text: "The database did not answer."))) == nil) }

    /// Colours come and go around the caret; what was typed can be undone as in any field.
    @Test func keepsTheCaretAndWhatCanBeUndone() throws {
        let view = try coloured("npm run build", .shell)
        #expect(view.textStorage.attribute(CodePaint.mark, at: 0, effectiveRange: nil) as? String == "key")
        view.becomeFirstResponder()
        view.selectedRange = NSRange(location: 3, length: 0)
        view.insertText("x")
        #expect(view.text == "npmx run build")
        #expect(view.selectedRange == NSRange(location: 4, length: 0))
        #expect(view.textStorage.attribute(CodePaint.mark, at: 3, effectiveRange: nil) as? String == "key")
        view.undoManager?.undo()
        #expect(view.text == "npm run build")
        #expect(view.textStorage.attribute(CodePaint.mark, at: 5, effectiveRange: nil) == nil)
    }

    /// Letters an input method is still making keep the look it gives them.
    @Test func leavesAloneWhatIsStillBeingComposed() throws {
        let view = try coloured("echo ", .shell)
        view.becomeFirstResponder()
        view.selectedRange = NSRange(location: 5, length: 0)
        view.setMarkedText("$a", selectedRange: NSRange(location: 2, length: 0))
        #expect(view.markedTextRange != nil)
        #expect(view.textStorage.attribute(CodePaint.mark, at: 5, effectiveRange: nil) == nil)
        view.unmarkText()
        view.insertText("b")
        #expect(view.text == "echo $ab")
        #expect(view.textStorage.attribute(CodePaint.mark, at: 6, effectiveRange: nil) as? String == "variable")
    }

    /// The filter stands in a bar that cannot grow: its text runs on, and the caret stays in view.
    @Test func aFieldOfOneLineMovesSideways() async throws {
        let view = try coloured("{ status: \"active\", age: { $gt: 21 }, name: /^ab/i, created: ISODate(\"2026-01-01\"), other: null }", .mongo, line: true)
        let page = try #require(sequence(first: view as UIView, next: \.superview).dropFirst().compactMap { $0 as? UIScrollView }.first)
        view.layoutManager.ensureLayout(for: view.textContainer)
        var lines = 0
        view.layoutManager.enumerateLineFragments(forGlyphRange: view.layoutManager.glyphRange(for: view.textContainer)) { _, _, _, _, _ in lines += 1 }
        #expect(lines == 1)
        // It draws no further than it is wide.
        #expect(view.bounds.width >= view.layoutManager.usedRect(for: view.textContainer).width)
        #expect(page.bounds.width <= 320 && page.contentSize.width > page.bounds.width)
        view.becomeFirstResponder()
        view.selectedRange = NSRange(location: (view.text as NSString).length, length: 0)
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.bounds.contains(view.convert(view.caretRect(for: view.endOfDocument), to: page).insetBy(dx: 0, dy: 4)))
        #expect(page.contentOffset.x > 0)
        view.selectedRange = NSRange(location: 0, length: 0)
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.contentOffset.x == 0)
    }

    /// A value may be a name in any script; a command is not.
    @Test func aValueIsTypedOnAnyKeyboard() throws {
        for lang in [Syntax.Lang.value, .text] { #expect(try coloured("", lang).keyboardType == .default) }
        #expect(try coloured("", .shell).keyboardType == .asciiCapable)
        // An address is coloured as a value, and typed as a command.
        #expect(try coloured("", .value, ascii: true).keyboardType == .asciiCapable)
    }

    private struct Holder: View {
        @State var text: String
        let lang: Syntax.Lang
        let line: Bool
        let ascii: Bool
        @State private var focused = false
        var body: some View { CodeInput(label: "Command", text: $text, lang: lang, line: line, ascii: ascii, focused: $focused).frame(width: 320) }
    }

    private func coloured(_ text: String, _ lang: Syntax.Lang, line: Bool = false, ascii: Bool = false) throws -> CodeView {
        let host = UIHostingController(rootView: Holder(text: text, lang: lang, line: line, ascii: ascii))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        Self.windows.append(window)
        func find(_ view: UIView) -> CodeView? { view as? CodeView ?? view.subviews.lazy.compactMap(find).first }
        return try #require(find(host.view))
    }
    /// A hyphen at the end of a line would read as part of an address.
    @Test func noHyphens() throws {
        let address = "target.servera.internal"
        func drawn(_ view: some View) throws -> Data {
            try #require(ImageRenderer(content: view.font(.body.monospaced()).foregroundStyle(.black).frame(width: 150, alignment: .leading)).uiImage?.pngData())
        }
        let bare = try drawn(Text(verbatim: address).unhyphenated())
        try #require(try drawn(Text(verbatim: address)) != bare, "this width asks for no hyphen")
        #expect(try drawn(CodeText(address, .text)) == bare)
        // As Review joins what runs with what will.
        #expect(try drawn(Text(AttributedString("target.servera.") + AttributedString("internal")).unhyphenated()) == bare)
    }

    /// The pill of changes waits behind a keyboard, not behind the bar an iPad shows beside real keys.
    @Test func keyboardCovers() {
        let screen = CGRect(x: 0, y: 0, width: 402, height: 874)
        #expect(ScreenKeyboard.covers(CGRect(x: 0, y: 573, width: 402, height: 301), of: screen))
        #expect(!ScreenKeyboard.covers(CGRect(x: 0, y: 805, width: 402, height: 69), of: screen))
        #expect(!ScreenKeyboard.covers(CGRect(x: 0, y: 874, width: 402, height: 301), of: screen))
    }

    /// A window lives as long as it is held.
    private static var windows: [UIWindow] = []
}
#endif
