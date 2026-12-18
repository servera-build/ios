#if os(macOS)
import AppKit
import SwiftTerm
import SwiftUI

/// SwiftTerm's Mac view, telling its session when layout gave it a size. The Mac has a real
/// keyboard: no key bar, and ⌘C, ⌘V and the arrows work as in any terminal.
final class TermEmulatorView: TerminalView {
    weak var session: TermSession?

    override func layout() {
        super.layout()
        // The dashboard's terminal shows no scroller: the wheel and the trackpad scroll the history.
        for case let scroller as NSScroller in subviews where !scroller.isHidden { scroller.isHidden = true }
        session?.laidOut()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { session?.laidOut() }
    }
}

/// A session on screen: its emulator, filling the space; ⌘+ and ⌘− or a pinch change the type size.
struct TermHost: NSViewRepresentable {
    let session: TermSession
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> TermHostView {
        let host = TermHostView()
        host.attach(session)
        return host
    }

    func updateNSView(_ host: TermHostView, context: Context) {
        if host.session !== session { host.attach(session) }
        session.theme(dark: colorScheme == .dark)
    }

    static func dismantleNSView(_ host: TermHostView, coordinator: ()) {
        // The session lives on: only this screen goes.
        if host.session?.view.superview === host { host.session?.view.removeFromSuperview() }
    }
}

final class TermHostView: NSView {
    private(set) weak var session: TermSession?
    private var pinchStart: CGFloat = TermSession.defaultFontSize

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        addGestureRecognizer(NSMagnificationGestureRecognizer(target: self, action: #selector(pinched(_:))))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func attach(_ session: TermSession) {
        self.session = session
        let view = session.view
        view.removeFromSuperview()
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
    }

    @objc private func pinched(_ pinch: NSMagnificationGestureRecognizer) {
        guard let session else { return }
        switch pinch.state {
        case .began: pinchStart = session.view.font.pointSize
        case .changed: session.setFontSize(pinchStart * (1 + pinch.magnification))
        default: break
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let session, event.modifierFlags.contains(.command), window?.firstResponder === session.view else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "+", "=": session.setFontSize(session.view.font.pointSize + 1); return true
        case "-": session.setFontSize(session.view.font.pointSize - 1); return true
        case "0": session.setFontSize(TermSession.defaultFontSize); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }
}
#endif
