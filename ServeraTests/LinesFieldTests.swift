import SwiftUI
import Testing
@testable import Servera

/// A field of several lines in its colours, as the headers of a request are typed.
@MainActor
struct LinesFieldTests {
    @Observable
    final class Typed {
        var text: String
        var sent = 0
        init(_ text: String) { self.text = text }
    }

    private struct Holder: View {
        @Bindable var typed: Typed
        let breaks: Bool
        let keeps: CodeField.Breaks
        @State private var focused = false
        var body: some View {
            CodeInput(label: "Headers", text: $typed.text, lang: .headers, breaks: breaks, keeps: keeps, focused: $focused, onSubmit: { typed.sent += 1 }).frame(width: 320)
        }
    }

    @Test func returnBeginsALine() throws {
        let typed = Typed("X-Team: shop"), view = try field(typed, breaks: true)
        #expect(look(view, "X-Team") == "key")
        pressReturn(view)
        write("X-Key: 1", in: view)
        #expect(typed.text == "X-Team: shop\nX-Key: 1")
        #expect(look(view, "X-Key") == "key")
        #expect(typed.sent == 0)
    }

    /// ⌘ or Control with Return saves it, and writes nothing.
    @Test func returnWithCommandOrControlSaves() throws {
        let typed = Typed("X-Team: shop"), view = try field(typed, breaks: true)
        try pressReturn(view, with: .command)
        #expect(typed.sent == 1)
        try pressReturn(view, with: .control)
        #expect(typed.sent == 2)
        #expect(typed.text == "X-Team: shop")
    }

    @Test func returnSavesAFieldOfOneCommand() throws {
        let typed = Typed("X-Team: shop"), view = try field(typed, breaks: false)
        pressReturn(view)
        #expect(typed.sent == 1)
        #expect(typed.text == "X-Team: shop")
    }

    /// What a terminal gives with its line's end is one value.
    @Test func whatIsPastedKeepsOnlyTheBreaksOfItsField() throws {
        func pasted(_ text: String, _ keeps: CodeField.Breaks, into: String = "") throws -> String {
            let typed = Typed(into), view = try field(typed, breaks: false, keeps: keeps)
            paste(text, into: view)
            #expect(view.words == typed.text)
            return typed.text
        }
        #expect(try pasted("token\n", .none) == "token" && pasted("token\r\n", .within) == "token")
        #expect(try pasted("a\n  b\n", .none, into: "x=") == "x=a b")
        // A key of several lines stays one.
        #expect(try pasted("BEGIN\nabc\nEND\n", .within) == "BEGIN\nabc\nEND")
        #expect(try pasted("npm ci\nnpm start\n", .all) == "npm ci\nnpm start\n")
        #expect(try pasted(" b ", .none, into: "a") == "a b ")
    }

    /// Esc puts back what was there, a saved text comes back trimmed: ⌘Z then has nothing of the text before.
    @Test func undoLeavesATextAloneThatWasPutThere() async throws {
        for next in ["npm run start", ""] {
            let typed = Typed(""), view = try field(typed, breaks: false)
            write("npm run start ", in: view)
            #expect(typed.text == "npm run start ")
            try await Task.sleep(for: .milliseconds(50))
            typed.text = next
            for _ in 0..<100 where view.words != next { try await Task.sleep(for: .milliseconds(10)) }
            #expect(view.words == next)
            view.undoManager?.undo()
            #expect(view.words == next && typed.text == next)
            // What is typed from here on can be undone.
            write("x", in: view)
            #expect(view.words == next + "x")
            try await Task.sleep(for: .milliseconds(50))
            view.undoManager?.undo()
            #expect(view.words == next && typed.text == next)
        }
    }

    @Observable
    final class Asked {
        var next = (at: 0, count: 0)
        var has: Int?
        func ask(_ at: Int) { next = (at, next.count + 1) }
    }

    private struct Secrets: View {
        let asked: Asked
        var body: some View {
            VStack {
                ForEach(0..<3, id: \.self) { at in
                    PasteLine(label: "KEY", text: .constant(""), secure: true, asked: asked.next.at == at ? asked.next.count : 0,
                              focus: { if $0 { asked.has = at } }, paste: { _ in }, enter: {})
                }
            }
        }
    }

    /// Back at an earlier secret, Return goes to the one after it, not on to the one that was asked before.
    @Test func onlyTheSecretThatIsAskedTakesTheKeyboard() async throws {
        let asked = Asked()
        try show(Secrets(asked: asked))
        for at in [0, 1, 2, 1] {
            asked.ask(at)
            for _ in 0..<100 where asked.has != at { try await Task.sleep(for: .milliseconds(10)) }
            // The others had their turn too.
            try await Task.sleep(for: .milliseconds(100))
            #expect(asked.has == at)
        }
    }

    /// In a window of the tests' own; on a Mac it never comes on the screen.
    private func show(_ view: some View) throws {
        #if os(macOS)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
        #else
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        window.rootViewController?.view.layoutIfNeeded()
        // The keyboard on the screen would move the app's own page behind it.
        func fields(_ view: UIView) -> [UITextField] { (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        for field in fields(try #require(window.rootViewController?.view)) { field.inputView = UIView() }
        #endif
        Self.windows.append(window)
    }

    private func look(_ view: CodeView, _ part: String) -> String? {
        view.code?.storage.attribute(CodePaint.mark, at: (view.words as NSString).range(of: part).location, effectiveRange: nil) as? String
    }

    /// A window lives as long as it is held.
    private static var windows: [AnyObject] = []

    /// What is typed or pasted over a coloured stretch has its own colours, not plain letters where that one began.
    @Test func whatIsPutOverColoursIsColoured() throws {
        let typed = Typed("X-Team: shop"), view = try field(typed, breaks: true)
        #if os(macOS)
        view.setSelectedRange(NSRange(location: 0, length: 12))
        #else
        view.selectedRange = NSRange(location: 0, length: 12)
        #endif
        #if os(macOS)
        let board = NSPasteboard(name: .init("build.servera.tests.board"))
        board.clearContents()
        board.setString("X-Key: 1\nX-Other: 2", forType: .string)
        #expect(view.readSelection(from: board, type: .string))
        #else
        write("X-Key: 1\nX-Other: 2", in: view)
        #endif
        for (part, look) in [("X-Key", Syntax.Look.key), ("X-Other", .key), (": 1", .punct), (": 2", .punct)] {
            let at = (view.words as NSString).range(of: part).location
            #expect(view.code?.storage.attribute(.foregroundColor, at: at, effectiveRange: nil) as? GridColor == CodePaint.colour(look, .page), "\(part)")
        }
    }

    #if os(macOS)
    /// ⌘Z in one field leaves alone what was typed, and saved, in the one before it.
    @Test func undoIsTheFieldsOwn() throws {
        let first = Typed("a"), second = Typed("b")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: VStack { Holder(typed: first, breaks: true, keeps: .all); Holder(typed: second, breaks: true, keeps: .all) })
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        Self.windows.append(window)
        func all(_ view: NSView) -> [CodeView] { (view as? CodeView).map { [$0] } ?? view.subviews.flatMap(all) }
        let views = all(host), one = try #require(views.first { $0.string == "a" }), other = try #require(views.first { $0.string == "b" })
        func type(_ text: String, _ view: CodeView) {
            window.makeFirstResponder(view)
            view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
            // One step, as the events of the keys make it; a test has none.
            view.undoManager?.groupsByEvent = false
            view.undoManager?.beginUndoGrouping()
            write(text, in: view)
            view.undoManager?.endUndoGrouping()
        }
        type("1", one)
        window.makeFirstResponder(other)
        window.firstResponder?.tryToPerform(Selector(("undo:")), with: nil)
        #expect(first.text == "a1" && second.text == "b")
        type("2", other)
        type("3", one)
        window.firstResponder?.tryToPerform(Selector(("undo:")), with: nil)
        #expect(first.text == "a1")
        #expect(second.text == "b2")
        window.firstResponder?.tryToPerform(Selector(("undo:")), with: nil)
        #expect(first.text == "a" && second.text == "b2")
    }

    /// A secret's field is the system's own, which keeps the end of a line that was copied with it.
    @Test func aSecretEndsWithItsLine() throws {
        let typed = Typed(""), (view, editor) = try secret(PasteLine(label: "KEY", text: Bindable(typed).text, secure: true, focus: { _ in }, paste: { typed.text = "pasted " + $0 }, enter: {}))
        editor.insertText("token\n", replacementRange: editor.selectedRange())
        #expect(typed.text == "token" && view.stringValue == "token")
        editor.insertText("s", replacementRange: NSRange(location: 5, length: 0))
        #expect(typed.text == "tokens")
        editor.insertText("BEGIN\nabc\n", replacementRange: NSRange(location: 0, length: 6))
        #expect(typed.text == "pasted BEGIN\nabc\n")

        let other = Typed(""), (_, plain) = try secret(Field("KEY", text: Bindable(other).text, secure: true))
        plain.insertText("token\n", replacementRange: plain.selectedRange())
        #expect(other.text == "token")
    }

    /// A Compose file in the field of Add is a file: its lines are handed over before the line shows them.
    @Test func theAddFieldHandsOverLines() throws {
        let typed = Typed("x"), given = Typed("")
        func field() -> AddField {
            AddField(label: "Add", text: typed.text, secret: false, focuses: 0, write: { typed.text = $0 },
                     paste: { given.text = [$0, $1, $2].joined(separator: "|") }, key: { _ in false })
        }
        let (view, editor) = try secret(field())
        editor.insertText("services:\n  web:", replacementRange: NSRange(location: 1, length: 0))
        #expect(given.text == "services:\n  web:|x|" && editor.string == "x" && typed.text == "x")
        editor.insertText("a.dev\n", replacementRange: NSRange(location: 1, length: 0))
        #expect(given.text == "a.dev\n|x|" && editor.string == "x")
        editor.insertText("y", replacementRange: NSRange(location: 1, length: 0))
        #expect(typed.text == "xy" && view.stringValue == "xy")
    }

    /// The mark behind a faulty line of a Compose file counts lines of 20 points: they are that from the start.
    @Test func linesOfAComposeFileAreAsHighAsTheirMark() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ComposeEditor(text: "services:\n  web: # front\n    image: a\nx: [", problemLine: nil, hand: ComposeEditorHand(), change: { _, _ in }, leave: {}))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        Self.windows.append(window)
        func find(_ view: NSView) -> NSTextView? { view as? NSTextView ?? view.subviews.lazy.compactMap(find).first }
        let view = try #require(find(host))
        #expect(view.textLayoutManager == nil)
        let last = try #require(view.layoutManager).lineFragmentRect(forGlyphAt: (view.string as NSString).length - 1, effectiveRange: nil)
        #expect(last.minY == 60 && last.height == 20)
    }

    /// A cell being changed: what replaces its JSON has its colours, and its undo is not the window's.
    @Test func aCellIsColouredAndUndoneByItself() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        var kept: String?? = .some("nothing yet")
        let cell = GridFieldEditor(value: #"{"a": 1}"#, typing: nil, blank: "", end: false, font: .monospacedSystemFont(ofSize: 13, weight: .regular)) { value, _ in kept = value }
        window.contentView = cell
        Self.windows.append(window)
        cell.begin()
        let view = try #require(window.firstResponder as? NSTextView)
        func colour(_ part: String) -> NSColor? {
            let at = (view.string as NSString).range(of: part)
            return at.location == NSNotFound ? nil : view.textStorage?.attribute(.foregroundColor, at: at.location, effectiveRange: nil) as? NSColor
        }
        let (key, number, colon) = (colour("a"), colour("1"), colour(":"))
        #expect(Set([key, number, colon]).count == 3)
        let board = NSPasteboard(name: .init("servera.test.cell"))
        board.clearContents()
        board.setString(#"{"b": 2, "c": 1}"#, forType: .string)
        view.selectAll(nil)
        #expect(view.readSelection(from: board))
        #expect(view.string == #"{"b": 2, "c": 1}"#)
        #expect(colour("b") == key && colour("2") == number && colour(":") == colon && colour(",") == colon)
        #expect(view.undoManager?.canUndo == true && window.undoManager?.canUndo != true)
        view.undoManager?.undo()
        #expect(view.string == #"{"a": 1}"# && colour("1") == number)
        cell.end(keep: true, .stay)
        // Back to what it was: nothing to save.
        #expect(kept == .none)
    }

    private func secret(_ field: some View) throws -> (NSTextField, NSTextView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: field)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        Self.windows.append(window)
        func find(_ view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(find).first }
        let view = try #require(find(host))
        window.makeFirstResponder(view)
        return (view, try #require(view.currentEditor() as? NSTextView))
    }

    /// In a window that is never shown.
    private func field(_ typed: Typed, breaks: Bool, keeps: CodeField.Breaks = .all) throws -> CodeView {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Holder(typed: typed, breaks: breaks, keeps: keeps))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        Self.windows.append(window)
        func find(_ view: NSView) -> CodeView? { view as? CodeView ?? view.subviews.lazy.compactMap(find).first }
        let view = try #require(find(host))
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        return view
    }

    private func write(_ text: String, in view: CodeView) { view.insertText(text, replacementRange: view.selectedRange()) }
    /// The clipboard is the person's own; its text comes in the same way.
    private func paste(_ text: String, into view: CodeView) { write(text, in: view) }
    private func pressReturn(_ view: CodeView) { view.doCommand(by: #selector(NSResponder.insertNewline(_:))) }

    private func pressReturn(_ view: CodeView, with modifier: NSEvent.ModifierFlags) throws {
        view.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifier, timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                                         characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
    }
    #else
    private func field(_ typed: Typed, breaks: Bool, keeps: CodeField.Breaks = .all) throws -> CodeView {
        let host = UIHostingController(rootView: Holder(typed: typed, breaks: breaks, keeps: keeps))
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        Self.windows.append(window)
        func find(_ view: UIView) -> CodeView? { view as? CodeView ?? view.subviews.lazy.compactMap(find).first }
        let view = try #require(find(host.view))
        view.becomeFirstResponder()
        view.selectedRange = NSRange(location: (view.text as NSString).length, length: 0)
        return view
    }

    private func write(_ text: String, in view: CodeView) { view.insertText(text) }

    /// The clipboard is the person's own; the field is asked about its text in the same way.
    private func paste(_ text: String, into view: CodeView) {
        if view.delegate?.textView?(view, shouldChangeTextIn: view.selectedRange, replacementText: text) == true { view.insertText(text) }
    }

    private func pressReturn(_ view: CodeView) {
        if view.delegate?.textView?(view, shouldChangeTextIn: view.selectedRange, replacementText: "\n") == true { view.insertText("\n") }
    }

    private func pressReturn(_ view: CodeView, with modifier: UIKeyModifierFlags) throws {
        let press = try #require(view.keyCommands?.first { $0.input == "\r" && $0.modifierFlags == modifier })
        view.perform(press.action)
    }
    #endif
}
