#if os(macOS)
import AppKit
import SwiftUI

extension View {
    /// A key that works anywhere in the window while this view shows, but not while typing in a
    /// field or with a sheet in front, as the dashboard's canvas keys (⇧↵ deploys the changes).
    func macKey(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags, action: @escaping () -> Void) -> some View {
        background(MacKeyCatcher(keyCode: keyCode, modifiers: modifiers, action: action))
    }

    /// A key matched by the character it types, whatever the keyboard layout needs for it (`/` is
    /// ⇧7 on a Turkish keyboard), and with no ⌘, ⌃ or ⌥.
    func macKey(character: String, action: @escaping () -> Void) -> some View {
        background(MacKeyCatcher(keyCode: 0, modifiers: [], character: character, action: action))
    }
}

/// Esc belongs to what is open inside a page (a row, a chosen cell) before it leads out of the page.
@MainActor
protocol MacEscapeKeeper: NSView {
    var keepsEscape: Bool { get }
}

@MainActor
enum MacEscape {
    private static let keepers = NSHashTable<NSView>.weakObjects()

    static func add(_ keeper: some MacEscapeKeeper) { keepers.add(keeper) }

    static func isKept(in window: NSWindow) -> Bool {
        keepers.allObjects.contains { $0.window === window && ($0 as? any MacEscapeKeeper)?.keepsEscape == true }
    }
}

/// Behind what closes with Esc for as long as it shows.
struct MacEscapeKept: NSViewRepresentable {
    func makeNSView(context: Context) -> Keeper { Keeper() }
    func updateNSView(_ view: Keeper, context: Context) {}

    final class Keeper: NSView, MacEscapeKeeper {
        let keepsEscape = true

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            MacEscape.add(self)
        }
    }
}

/// A menu that is walked with the keys has them all while it shows, but for Esc.
@MainActor
enum MacKeys {
    fileprivate static let keepers = NSHashTable<NSView>.weakObjects()

    static func areKept(in window: NSWindow) -> Bool { keepers.allObjects.contains { $0.window === window } }
}

struct MacKeysKept: NSViewRepresentable {
    func makeNSView(context: Context) -> Keeper { Keeper() }
    func updateNSView(_ view: Keeper, context: Context) {}
    static func dismantleNSView(_ view: Keeper, coordinator: ()) { MacKeys.keepers.remove(view) }

    final class Keeper: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            MacKeys.keepers.add(self)
        }
    }
}

private struct MacKeyCatcher: NSViewRepresentable {
    let keyCode: UInt16
    let modifiers: NSEvent.ModifierFlags
    var character: String?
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
        view.character = character
        view.action = action
    }

    static func dismantleNSView(_ view: CatcherView, coordinator: ()) { view.stop() }

    final class CatcherView: NSView {
        var keyCode: UInt16 = 0
        var modifiers: NSEvent.ModifierFlags = []
        var character: String?
        var action: (() -> Void)?
        private var monitor: Any?
        /// Of two that wait for one key, what was opened last has it: Esc closes a line before it leaves the page.
        private static var waiting: [Waiting] = []
        private struct Waiting { weak var view: CatcherView? }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            Self.waiting.append(Waiting(view: self))
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil,
                      self.matches(event), !Self.typing(in: window), event.keyCode == 53 ? !MacEscape.isKept(in: window) : !MacKeys.areKept(in: window)
                else { return event }
                self.action?()
                return nil
            }
        }

        private func matches(_ event: NSEvent) -> Bool {
            answers(event) && Self.waiting.last { $0.view?.window === window && $0.view?.answers(event) == true }?.view === self
        }

        private func answers(_ event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            if let character {
                return event.characters == character && flags.isDisjoint(with: [.command, .control, .option])
            }
            return event.keyCode == keyCode && flags == modifiers
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            Self.waiting.removeAll { $0.view == nil || $0.view === self }
        }

        /// A field, an editor or the terminal has the keyboard.
        static func typing(in window: NSWindow) -> Bool {
            guard let responder = window.firstResponder else { return false }
            if responder is NSText { return true }
            // The terminal and other text views take keys as text; SwiftUI's own hosting view does not count.
            if let view = responder as? NSView, view is NSTextInputClient, !String(describing: Swift.type(of: view)).contains("Hosting") {
                return true
            }
            return false
        }
    }
}
#endif
