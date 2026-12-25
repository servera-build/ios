import AppKit
import SwiftUI

/// What each window offers the menu bar, by window. The menus ask for the one in front when a command
/// runs: SwiftUI keeps a menu item's action from the render it was made in, so a value captured there
/// can be stale.
@MainActor
final class MacWindows {
    static let shared = MacWindows()

    @MainActor final class Entry {
        weak var route: Route?
        weak var session: Session?
        weak var model: InstallationModel?
        weak var toasts: Toasts?
        var openLink: () -> Void = {}
        fileprivate var sizing: NSKeyValueObservation?
    }

    private var entries: [Int: Entry] = [:]
    /// Opens a main window, from where there is none.
    var openMain: (() -> Void)?
    /// The window last in front: links and notifications open their place there.
    private weak var lead: Route?

    func entry(_ window: NSWindow) -> Entry {
        if let entry = entries[window.windowNumber] { return entry }
        let entry = Entry()
        entries[window.windowNumber] = entry
        entry.sizing = laysOutFirst(window)
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self, weak entry] _ in
            MainActor.assumeIsolated { self?.lead = entry?.route }
        }
        let number = window.windowNumber
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.entries.removeValue(forKey: number) }
        }
        return entry
    }

    /// The system and window managers give a window a size of their own at any time. Where that meets an animated change
    /// that is not laid out yet, SwiftUI takes the size for a part of the animation and sets it again itself, further
    /// with every layout pass, until AppKit ends the app (macOS 27.2). So what waits is laid out before the size changes.
    private func laysOutFirst(_ window: NSWindow) -> NSKeyValueObservation {
        var at = false
        return window.observe(\.frame, options: [.prior]) { window, change in
            guard change.isPrior else { return }
            MainActor.assumeIsolated {
                guard !at, window.isVisible, !window.inLiveResize else { return }
                at = true
                window.layoutIfNeeded()
                at = false
            }
        }
    }

    var front: Entry? {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            // A sheet's commands are its window's.
            return entries[(window.sheetParent ?? window).windowNumber]
        }
        return entries.values.first { $0.route === lead } ?? (entries.count == 1 ? entries.values.first : nil)
    }

    /// A dialog is open in this window.
    func hasSheet(_ route: Route) -> Bool {
        entries.contains { number, entry in entry.route === route && NSApp.window(withWindowNumber: number)?.attachedSheet != nil }
    }

    /// Whether this window is the one a link opens in.
    func leads(_ route: Route) -> Bool { lead == nil || lead === route }

    /// A window to follow a link in: the one there is, or a new one.
    func ensureMain() {
        guard !NSApp.windows.contains(where: { $0.isVisible && entries[$0.windowNumber]?.route != nil }) else { return }
        lead = nil
        openMain?()
    }

    /// Shows a pane of Settings in the window in front.
    func open(settings pane: SettingsPane? = nil) {
        NSApp.activate()
        ensureMain()
        // The update window may be the one in front: then it is the page last seen.
        guard let route = front?.route ?? last?.entry.route else { return }
        if front?.route == nil, let last { NSApp.window(withWindowNumber: last.number)?.makeKeyAndOrderFront(nil) }
        route.open(settings: pane)
    }

    private var last: (number: Int, entry: Entry)? {
        let pages = entries.filter { $0.value.route != nil && NSApp.window(withWindowNumber: $0.key)?.isVisible == true }
        return (pages.first { $0.value.route === lead } ?? pages.first).map { ($0.key, $0.value) }
    }
}

extension FocusedValues {
    /// The words of the bar of the window in front.
    @Entry var macPlaces: [String]?
    /// It shows a project.
    @Entry var macInProject: Bool?
    /// What can be done with the service it shows.
    @Entry var macActions: [MacAction]?
}

/// An item of the Service menu.
struct MacAction: Identifiable, Hashable {
    let action: ServiceAction
    let label: String
    var id: ServiceAction { action }
}

/// Finds the window a view is in.
struct MacWindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.found = found
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) { view.found = found }

    final class ReaderView: NSView {
        var found: ((NSWindow) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window, let found { DispatchQueue.main.async { found(window) } }
        }
    }
}

@MainActor
enum MacAlert {
    static func show(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        if let window = NSApp.keyWindow { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
}
