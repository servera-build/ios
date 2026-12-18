import AppKit
import SwiftUI

/// A window as the dashboard's page: no title and no toolbar, the content running up under the
/// title bar, and the window's buttons centred in the page's 56-point top bar beside its logo.
/// Reports how far the buttons reach, so the bar keeps its content clear of them.
struct MacWindowChrome: NSViewRepresentable {
    var barHeight: CGFloat = 56
    /// The x where the window's buttons end, in the window's content (0 in full screen).
    var lightsEnd: Binding<CGFloat>?

    func makeNSView(context: Context) -> ChromeView {
        let view = ChromeView()
        view.barHeight = barHeight
        view.report = { end in lightsEnd?.wrappedValue = end }
        return view
    }

    func updateNSView(_ view: ChromeView, context: Context) {
        view.barHeight = barHeight
        view.report = { end in
            if lightsEnd?.wrappedValue != end { lightsEnd?.wrappedValue = end }
        }
        view.place()
    }

    final class ChromeView: NSView {
        var barHeight: CGFloat = 56
        var report: ((CGFloat) -> Void)?
        private var observers: [NSObjectProtocol] = []

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.toolbar = nil
            window.isMovableByWindowBackground = false
            let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                                              NSWindow.didExitFullScreenNotification, NSWindow.didEnterFullScreenNotification,
                                              NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification]
            for name in names {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.place() }
                })
            }
            DispatchQueue.main.async { [weak self] in self?.place() }
        }

        /// Centres the buttons in the bar: AppKit puts them back on its own after some changes,
        /// so this runs after each.
        func place() {
            guard let window, let close = window.standardWindowButton(.closeButton),
                  let titlebar = close.superview, let container = titlebar.superview else { return }
            if window.styleMask.contains(.fullScreen) {
                report?(0)
                return
            }
            let height = barHeight
            let frame = NSRect(x: 0, y: window.frame.height - height, width: window.frame.width, height: height)
            if container.frame != frame { container.frame = frame }
            if titlebar.frame != container.bounds { titlebar.frame = container.bounds }
            var end: CGFloat = 0
            // The buttons keep AppKit's spacing; only their height in the bar changes, and they
            // start where they would beside a 56-point toolbar.
            let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            var x: CGFloat = 20
            for type in buttons {
                guard let button = window.standardWindowButton(type) else { continue }
                let y = ((height - button.frame.height) / 2).rounded()
                let origin = NSPoint(x: x, y: y)
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
                x += button.frame.width + 8
                end = button.frame.maxX
            }
            report?(end)
        }
    }
}

extension View {
    /// The empty parts of a bar move the window and zoom it on a double click, as a title bar does.
    func macWindowDragArea() -> some View {
        background {
            Color.clear
                .contentShape(.rect)
                .gesture(WindowDragGesture())
                .onTapGesture(count: 2) {
                    let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                    guard let window = NSApp.keyWindow else { return }
                    if action == "Minimize" { window.miniaturize(nil) } else if action != "None" { window.zoom(nil) }
                }
        }
    }
}

/// The root of every window: the dashboard's chrome (MacWindowChrome), the floating layer that
/// draws dialogs, menus and popovers, and the toasts.
struct MacWindowRoot: ViewModifier {
    var barHeight: CGFloat = 56
    @State private var lightsEnd: CGFloat = 0
    @State private var toasts = DSToasts()

    func body(content: Content) -> some View {
        content
            .environment(\.macLightsEnd, lightsEnd)
            .environment(toasts)
            .dsOverlayHost()
            .overlay { DSToastStack(toasts: toasts) }
            .background(MacWindowChrome(barHeight: barHeight, lightsEnd: $lightsEnd))
            .ignoresSafeArea(.container, edges: .top)
    }
}

extension View {
    func macWindowRoot(barHeight: CGFloat = 56) -> some View { modifier(MacWindowRoot(barHeight: barHeight)) }
}
