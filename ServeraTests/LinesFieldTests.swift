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
        @State private var focused = false
        var body: some View {
            CodeInput(label: "Headers", text: $typed.text, lang: .headers, breaks: breaks, focused: $focused, onSubmit: { typed.sent += 1 }).frame(width: 320)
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

    private func look(_ view: CodeView, _ part: String) -> String? {
        view.code?.storage.attribute(CodePaint.mark, at: (view.words as NSString).range(of: part).location, effectiveRange: nil) as? String
    }

    /// A window lives as long as it is held.
    private static var windows: [AnyObject] = []

    #if os(macOS)
    /// In a window that is never shown.
    private func field(_ typed: Typed, breaks: Bool) throws -> CodeView {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Holder(typed: typed, breaks: breaks))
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
    private func pressReturn(_ view: CodeView) { view.doCommand(by: #selector(NSResponder.insertNewline(_:))) }

    private func pressReturn(_ view: CodeView, with modifier: NSEvent.ModifierFlags) throws {
        view.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifier, timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                                         characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
    }
    #else
    private func field(_ typed: Typed, breaks: Bool) throws -> CodeView {
        let host = UIHostingController(rootView: Holder(typed: typed, breaks: breaks))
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

    private func pressReturn(_ view: CodeView) {
        if view.delegate?.textView?(view, shouldChangeTextIn: view.selectedRange, replacementText: "\n") == true { view.insertText("\n") }
    }

    private func pressReturn(_ view: CodeView, with modifier: UIKeyModifierFlags) throws {
        let press = try #require(view.keyCommands?.first { $0.input == "\r" && $0.modifierFlags == modifier })
        view.perform(press.action)
    }
    #endif
}
