import SwiftTerm
import SwiftUI
#if os(macOS)
import AppKit

/// SwiftTerm's Mac view, telling its session when layout gave it a size. The Mac has a real
/// keyboard: no key bar, and ⌘C, ⌘V and the arrows work as in any terminal.
final class TermEmulatorView: TerminalView {
    weak var session: TermSession?

    override func layout() {
        super.layout()
        // No scroller: the wheel and the trackpad scroll the history.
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
        // A new host has no size yet: the emulator keeps the one it had until layout gives this
        // one a real size. Sized to nothing, it shrank to a column or two, the shell was told so,
        // and coming back to the tab showed one character of the prompt.
        view.autoresizingMask = []
        if Self.usable(bounds.size) { view.frame = bounds }
        addSubview(view)
        if session.state == .open { Task { session.focus() } }
    }

    override func layout() {
        super.layout()
        guard let view = session?.view, view.superview === self, Self.usable(bounds.size), view.frame != bounds else { return }
        view.frame = bounds
    }

    /// Room for a terminal worth showing: a few columns and lines, not a host still being laid out.
    private static func usable(_ size: CGSize) -> Bool { size.width >= 120 && size.height >= 60 }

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
#else
import UIKit

/// SwiftTerm's view, telling its session when layout gave it a size.
final class TermEmulatorView: TerminalView {
    weak var session: TermSession?

    override func layoutSubviews() {
        super.layoutSubviews()
        session?.laidOut()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { session?.laidOut() }
    }
}

/// A session on screen: its emulator, filling the space above the keyboard, larger or smaller type
/// with a pinch.
struct TermHost: UIViewRepresentable {
    let session: TermSession
    @Environment(\.colorScheme) private var colorScheme

    func makeUIView(context: Context) -> TermHostView {
        let host = TermHostView()
        host.attach(session)
        return host
    }

    func updateUIView(_ host: TermHostView, context: Context) {
        if host.session !== session { host.attach(session) }
        session.theme(dark: colorScheme == .dark)
    }

    static func dismantleUIView(_ host: TermHostView, coordinator: ()) {
        // The session lives on: only this screen goes.
        if host.session?.view.superview === host { host.session?.view.removeFromSuperview() }
    }
}

final class TermHostView: UIView {
    private(set) weak var session: TermSession?
    private var pinchStart: CGFloat = TermSession.defaultFontSize
    /// Where the keyboard is, in the window.
    private var keyboard: CGRect?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoves(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func attach(_ session: TermSession) {
        self.session = session
        let view = session.view
        view.removeFromSuperview()
        addSubview(view)
        setNeedsLayout()
        if session.state == .open { Task { session.focus() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let view = session?.view, view.superview === self, bounds.width > 60, bounds.height > 60 else { return }
        var room = bounds
        if let keyboard, let window {
            let covered = convert(keyboard, from: window).minY
            if covered < room.height { room.size.height = max(60, covered - 4) }
        }
        if view.frame != room { view.frame = room }
    }

    @objc private func keyboardMoves(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, let window else { return }
        let frame = window.convert(end, from: window.screen.coordinateSpace)
        keyboard = frame.minY < window.bounds.height ? frame : nil
        setNeedsLayout()
        UIView.animate(withDuration: note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25) { self.layoutIfNeeded() }
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        guard let session else { return }
        switch pinch.state {
        case .began: pinchStart = session.view.font.pointSize
        case .changed: session.setFontSize(pinchStart * pinch.scale)
        default: break
        }
    }
}

/// The keys a phone's keyboard lacks, above it.
final class TermKeyBar: UIInputView, UIInputViewAudioFeedback {
    private var host: UIHostingController<TermKeys>?
    var enableInputClicksWhenVisible: Bool { true }

    init(session: TermSession) {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 52), inputViewStyle: .default)
        allowsSelfSizing = true
        let host = UIHostingController(rootView: TermKeys(session: session))
        host.view.backgroundColor = .clear
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.safeAreaRegions = []
        addSubview(host.view)
        self.host = host
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 52) }
}

/// Esc, Tab, Ctrl and the arrows; then what shells use most and the function keys. A key that is held
/// goes on being pressed.
private struct TermKeys: View {
    let session: TermSession

    var body: some View {
        KeyRow {
            Button("Esc") { send([0x1b]) }.buttonStyle(KeyCap())
            Button("Tab") { send([0x09]) }.buttonStyle(KeyCap())
            Button("Ctrl") {
                session.view.controlModifier.toggle()
                session.ctrl = session.view.controlModifier
            }
            .buttonStyle(KeyCap(on: session.ctrl))
            .accessibilityAddTraits(session.ctrl ? .isSelected : [])
            arrow(.arrowLeft, "Left", app: EscapeSequences.moveLeftApp, normal: EscapeSequences.moveLeftNormal)
            arrow(.arrowDown, "Down", app: EscapeSequences.moveDownApp, normal: EscapeSequences.moveDownNormal)
            arrow(.arrowUp, "Up", app: EscapeSequences.moveUpApp, normal: EscapeSequences.moveUpNormal)
            arrow(.arrowRight, "Right", app: EscapeSequences.moveRightApp, normal: EscapeSequences.moveRightNormal)
            ForEach(["|", "/", "-", "~"], id: \.self) { text in Button(text) { session.view.send(txt: text) }.buttonStyle(KeyCap()) }
            Menu("F1…") { ForEach(0..<10, id: \.self) { i in Button("F\(i + 1)") { send(EscapeSequences.cmdF[i]) } } }
                .menuStyle(.button)
                .buttonStyle(KeyCap())
                .accessibilityLabel("Function Keys")
        } hide: {
            _ = session.view.resignFirstResponder()
        }
    }

    private func send(_ bytes: [UInt8]) {
        UIDevice.current.playInputClick()
        session.view.send(bytes)
    }

    private func arrow(_ icon: Icons, _ label: String, app: [UInt8], normal: [UInt8]) -> some View {
        Button { send(session.view.getTerminal().applicationCursor ? app : normal) } label: { Icon(icon) }
            .buttonStyle(KeyCap())
            .buttonRepeatBehavior(.enabled)
            .accessibilityLabel(label)
    }
}
#endif
