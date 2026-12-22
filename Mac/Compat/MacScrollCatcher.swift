#if os(macOS)
import AppKit
import SwiftUI

/// Hands the scroll-wheel and trackpad scrolls over the view it backs to `handle`, with the point
/// in the view's own coordinates (top left origin); `handle` says whether it took the event.
/// SwiftUI has no scroll-wheel gesture: this watches the window's events while the view is in it.
struct MacScrollCatcher: NSViewRepresentable {
    let handle: (NSEvent, CGPoint) -> Bool

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.handle = handle
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.handle = handle
    }

    static func dismantleNSView(_ view: CatcherView, coordinator: ()) {
        view.stop()
    }

    final class CatcherView: NSView {
        var handle: ((NSEvent, CGPoint) -> Bool)?
        private var monitor: Any?

        /// A window that is filmed stands under all others.
        private static var driven: Bool {
            #if DEBUG
            MacDebug.quiet
            #else
            false
            #endif
        }

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window else { return event }
                // Only the window's own content in front: a sheet keeps its scrolls (a popover is a
                // window of its own). An inactive window scrolls too, as the Mac's windows do.
                guard window.attachedSheet == nil else { return event }
                let inWindow: NSPoint
                if let target = event.window {
                    guard target === window else { return event }
                    inWindow = event.locationInWindow
                } else {
                    // An event posted without a window carries a screen point: the window must be the
                    // one under it.
                    let screen = event.locationInWindow
                    guard Self.driven || NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == window.windowNumber else { return event }
                    inWindow = window.convertPoint(fromScreen: screen)
                }
                let point = self.convert(inWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                // Something that scrolls itself is in front there (a palette's list over the
                // canvas, a panel): the scroll is its own.
                if let content = window.contentView,
                   let hit = content.hitTest(content.convert(inWindow, from: nil)),
                   hit.enclosingScrollView != nil || hit is NSScrollView {
                    return event
                }
                return self.handle?(event, point) == true ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
#endif
