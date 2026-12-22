import AppKit

/// The second half of a double click is for the window that took the first. Where a dialog closed or
/// opened under the pointer in between, something else lies there, and nobody hears it.
@MainActor
enum SecondClick {
    struct Press: Equatable {
        let time: TimeInterval
        /// On the screen.
        let point: NSPoint
        let window: Int
    }

    private static var first: Press?
    private static var swallows = false

    /// How far apart the two halves may be, in points.
    private static let near: CGFloat = 6

    static func watch() {
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            MainActor.assumeIsolated { hears(event) } ? event : nil
        }
    }

    private static func hears(_ event: NSEvent) -> Bool {
        if event.type == .leftMouseUp {
            defer { swallows = false }
            return !swallows
        }
        guard let window = event.window else { return true }
        let press = Press(time: event.timestamp, point: window.convertPoint(toScreen: event.locationInWindow), window: event.windowNumber)
        swallows = first.map { isStray(press, after: $0) } ?? false
        if !swallows { first = press }
        return !swallows
    }

    static func isStray(_ press: Press, after first: Press) -> Bool {
        press.window != first.window && press.time - first.time < Motion.doubleClick
            && abs(press.point.x - first.point.x) <= near && abs(press.point.y - first.point.y) <= near
    }
}
