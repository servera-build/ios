#if os(macOS)
import AppKit
import SwiftUI

extension View {
    /// A key that works anywhere in the window while this view shows, but not while typing in a
    /// field or with a sheet in front, as the dashboard's canvas keys (⇧↵ deploys the changes).
    func macKey(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags, action: @escaping () -> Void) -> some View {
        background(MacKeyCatcher(keyCode: keyCode, modifiers: modifiers, action: action))
    }
}

private struct MacKeyCatcher: NSViewRepresentable {
    let keyCode: UInt16
    let modifiers: NSEvent.ModifierFlags
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        update(view)
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) { update(view) }

    private func update(_ view: CatcherView) {
        view.keyCode = keyCode
        view.modifiers = modifiers
        view.action = action
    }

    static func dismantleNSView(_ view: CatcherView, coordinator: ()) { view.stop() }

    final class CatcherView: NSView {
        var keyCode: UInt16 = 0
        var modifiers: NSEvent.ModifierFlags = []
        var action: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil,
                      event.keyCode == self.keyCode,
                      event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]) == self.modifiers,
                      !Self.typing(in: window)
                else { return event }
                self.action?()
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// A field, an editor or the terminal has the keyboard.
        static func typing(in window: NSWindow) -> Bool {
            guard let responder = window.firstResponder else { return false }
            if responder is NSText { return true }
            // The terminal and other text views take keys as text; SwiftUI's own hosting view does not count.
            if let view = responder as? NSView, view is NSTextInputClient, !String(describing: type(of: view)).contains("Hosting") {
                return true
            }
            return false
        }
    }
}
#endif

#if os(macOS)
/// 1 to 7 switch the service panel's sections, as on the dashboard (not while typing).
struct MacPanelDigits: ViewModifier {
    let tabs: [PanelTab]
    let select: (PanelTab) -> Void
    private static let codes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    func body(content: Content) -> some View {
        content.background {
            ZStack {
                ForEach(Array(tabs.prefix(9).enumerated()), id: \.offset) { index, tab in
                    Color.clear.macKey(Self.codes[index], modifiers: []) { select(tab) }
                }
            }
        }
    }
}
#endif
