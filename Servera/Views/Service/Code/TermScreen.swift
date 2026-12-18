import SwiftTerm
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The terminal sessions of the project in view, one per service: a session outlives the panel and
/// the full-screen terminal that show it, so moving between them never reconnects. They end when the
/// project closes, or when a session for another program or replica takes a service's place.
@MainActor
@Observable
final class TermSessions {
    /// What each service's terminal runs, and in which replica: the panel and the full screen share it.
    var modes: [UUID: TermMode] = [:]
    var replicas: [UUID: Int] = [:]
    /// The service whose terminal is open full screen.
    var expanded: UUID?

    @ObservationIgnored private var sessions: [UUID: TermSession] = [:]

    /// The service's session for this program and replica: the one there is, or a new one in its place.
    func session(client: APIClient, serviceID: UUID, environmentID: UUID, mode: TermMode, replica: Int, deploymentID: UUID) -> TermSession {
        let key = TermSession.Key(serviceID: serviceID, environmentID: environmentID, mode: mode, replica: replica, deploymentID: deploymentID)
        if let session = sessions[serviceID], session.key == key { return session }
        sessions[serviceID]?.close()
        let session = TermSession(client: client, key: key)
        sessions[serviceID] = session
        return session
    }

    func closeAll() {
        sessions.values.forEach { $0.close() }
        sessions = [:]
        expanded = nil
    }
}

/// One terminal session: SwiftTerm's emulator in the dashboard's colours, and its connection. The
/// emulator view moves between the screens that show it; the session connects the first time one
/// lays it out, and tells the server whenever its size changes (a rotation, an unfolded Duo, a pinch).
@MainActor
@Observable
final class TermSession: NSObject, @preconcurrency TerminalViewDelegate {
    struct Key: Hashable {
        let serviceID: UUID
        let environmentID: UUID
        let mode: TermMode
        let replica: Int
        let deploymentID: UUID
    }

    let key: Key
    private(set) var state: TermState = .idle
    /// The last lines on screen, for the panel's glance.
    private(set) var preview: [String] = []

    @ObservationIgnored let view: TermEmulatorView
    @ObservationIgnored private let client: APIClient
    @ObservationIgnored private var connection: TermConnection?
    @ObservationIgnored private var previewPending = false
    #if os(iOS)
    @ObservationIgnored private var bar: TermKeyBar?
    #endif
    @ObservationIgnored var dark: Bool?

    static let defaultFontSize: CGFloat = 13
    static var fontSize: CGFloat {
        get { UserDefaults.standard.object(forKey: "terminal.fontSize") as? CGFloat ?? defaultFontSize }
        set { UserDefaults.standard.set(newValue, forKey: "terminal.fontSize") }
    }

    init(client: APIClient, key: Key) {
        self.client = client
        self.key = key
        view = TermEmulatorView(frame: CGRect(x: 0, y: 0, width: 320, height: 240),
                                font: UIFont.monospacedSystemFont(ofSize: Self.fontSize, weight: .regular))
        super.init()
        view.session = self
        view.terminalDelegate = self
        view.optionAsMetaKey = true
        view.allowMouseReporting = false
        #if os(iOS)
        view.accessibilityLabel = "Terminal"
        view.accessibilityIdentifier = "terminal"
        let bar = TermKeyBar(terminal: view)
        view.inputAccessoryView = bar
        self.bar = bar
        #else
        view.setAccessibilityLabel("Terminal")
        view.setAccessibilityIdentifier("terminal")
        #endif
    }

    /// Puts the caret in the emulator, ready to type.
    func focus() {
        #if os(iOS)
        _ = view.becomeFirstResponder()
        #else
        view.window?.makeFirstResponder(view)
        #endif
    }

    func theme(dark: Bool) {
        guard self.dark != dark else { return }
        self.dark = dark
        TermPalette.apply(to: view, dark: dark)
    }

    /// The emulator has its size: open the session with it, or tell the open one.
    func laidOut() {
        let terminal = view.getTerminal()
        let cols = terminal.cols
        let rows = terminal.rows
        guard cols > 1, rows > 1, view.window != nil else { return }
        if let connection {
            connection.resize(cols: cols, rows: rows)
            return
        }
        let connection = TermConnection(client: client, serviceID: key.serviceID, environmentID: key.environmentID,
                                        mode: key.mode, replica: key.replica, cols: cols, rows: rows)
        connection.output = { [weak self] bytes in
            self?.view.feed(byteArray: bytes[...])
            self?.schedulePreview()
        }
        connection.onState = { [weak self] state in
            guard let self else { return }
            self.state = state
            // Ready to type the moment it opens, as the dashboard focuses its terminal.
            if state == .open, self.view.window != nil { self.focus() }
        }
        self.connection = connection
        connection.start(cols: cols, rows: rows)
    }

    /// A new session in place of this one, on a cleared screen.
    func restart() {
        connection?.close()
        connection = nil
        view.getTerminal().resetToInitialState()
        view.setNeedsDisplay()
        preview = []
        state = .idle
        laidOut()
    }

    func close() {
        connection?.close()
        connection = nil
        _ = view.resignFirstResponder()
    }

    /// Larger or smaller type: the server hears of the new columns and rows.
    func setFontSize(_ size: CGFloat) {
        let size = min(max(size.rounded(), 9), 24)
        guard size != view.font.pointSize else { return }
        Self.fontSize = size
        view.font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    private func schedulePreview() {
        guard !previewPending else { return }
        previewPending = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.previewPending = false
            self?.refreshPreview()
        }
    }

    private func refreshPreview() {
        let terminal = view.getTerminal()
        var lines: [String] = []
        for row in 0..<terminal.rows {
            lines.append(terminal.getLine(row: row)?.translateToString(trimRight: true) ?? "")
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        preview = Array(lines.suffix(8))
    }

    // MARK: TerminalViewDelegate

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        connection?.resize(cols: newCols, rows: newRows)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        connection?.send(Array(data))
        #if os(iOS)
        bar?.refresh()
        #endif
    }

    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link), ["http", "https"].contains(url.scheme) { UIApplication.shared.open(url) }
    }
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {
        UIPasteboard.general.string = String(decoding: content, as: UTF8.self)
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

#if os(iOS)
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

/// A session on screen: its emulator, filling the space, larger or smaller type with a pinch.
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

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func attach(_ session: TermSession) {
        self.session = session
        let view = session.view
        view.removeFromSuperview()
        view.frame = bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(view)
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

/// The keys a phone's keyboard lacks, above it: esc, ctrl, tab, the characters shells use most,
/// the arrows (held, they repeat), the function keys in a menu, and a key to put the keyboard away.
final class TermKeyBar: UIInputView {
    private weak var terminal: TerminalView?
    private var ctrl: UIButton?
    private var repeatStart: Task<Void, Never>?

    init(terminal: TerminalView) {
        self.terminal = terminal
        let phone = UITraitCollection.current.horizontalSizeClass != .regular
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: phone ? 46 : 52), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: frame.height) }

    /// ctrl lights while it is waiting for its key, and goes out once the key is sent.
    func refresh() {
        ctrl?.isSelected = terminal?.controlModifier ?? false
        ctrl?.setNeedsUpdateConfiguration()
    }

    private func build() {
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        let keys = UIStackView()
        keys.axis = .horizontal
        keys.spacing = 6
        keys.alignment = .center

        keys.addArrangedSubview(key("esc") { [weak self] in self?.send([0x1b]) })
        let ctrl = key("ctrl") { [weak self] in
            guard let self, let terminal = self.terminal else { return }
            terminal.controlModifier.toggle()
            self.refresh()
        }
        self.ctrl = ctrl
        keys.addArrangedSubview(ctrl)
        keys.addArrangedSubview(key("tab", systemImage: "arrow.right.to.line") { [weak self] in self?.send([0x09]) })
        for text in ["~", "|", "/", "-"] {
            keys.addArrangedSubview(key(text) { [weak self] in self?.terminal?.send(txt: text) })
        }
        keys.addArrangedSubview(arrow("arrow.left", app: EscapeSequences.moveLeftApp, normal: EscapeSequences.moveLeftNormal, label: "Left"))
        keys.addArrangedSubview(arrow("arrow.down", app: EscapeSequences.moveDownApp, normal: EscapeSequences.moveDownNormal, label: "Down"))
        keys.addArrangedSubview(arrow("arrow.up", app: EscapeSequences.moveUpApp, normal: EscapeSequences.moveUpNormal, label: "Up"))
        keys.addArrangedSubview(arrow("arrow.right", app: EscapeSequences.moveRightApp, normal: EscapeSequences.moveRightNormal, label: "Right"))
        keys.addArrangedSubview(functionKeys())

        let hide = key("Hide keyboard", systemImage: "keyboard.chevron.compact.down") { [weak self] in
            _ = self?.terminal?.resignFirstResponder()
        }

        keys.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        hide.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(keys)
        addSubview(scroll)
        addSubview(hide)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: hide.leadingAnchor, constant: -4),
            hide.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
            hide.centerYAnchor.constraint(equalTo: centerYAnchor),
            keys.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            keys.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            keys.centerYAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerYAnchor),
            keys.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor, constant: -10),
        ])
    }

    private func send(_ bytes: [UInt8]) {
        UIDevice.current.playInputClick()
        terminal?.send(bytes)
    }

    private func style(_ button: UIButton, title: String?, systemImage: String?) {
        var config = UIButton.Configuration.gray()
        config.cornerStyle = .medium
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        if let systemImage {
            config.image = UIImage(systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        } else if let title {
            var text = AttributedString(title)
            text.font = UIFont.monospacedSystemFont(ofSize: 16, weight: .medium)
            config.attributedTitle = text
        }
        config.baseForegroundColor = .label
        button.configuration = config
        button.configurationUpdateHandler = { button in
            var config = button.configuration
            config?.background.backgroundColor = button.isSelected ? .label : .secondarySystemFill
            config?.baseForegroundColor = button.isSelected ? .systemBackground : .label
            button.configuration = config
        }
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
    }

    private func key(_ title: String, systemImage: String? = nil, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(primaryAction: UIAction { _ in action() })
        style(button, title: title, systemImage: systemImage)
        button.accessibilityLabel = title
        return button
    }

    /// An arrow: once on touch, then again and again while held, as a keyboard's keys repeat.
    private func arrow(_ systemImage: String, app: [UInt8], normal: [UInt8], label: String) -> UIButton {
        let button = UIButton()
        style(button, title: nil, systemImage: systemImage)
        button.accessibilityLabel = label
        button.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.press(app: app, normal: normal)
            self.repeatStart = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                while !Task.isCancelled {
                    self?.press(app: app, normal: normal)
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }
        }, for: .touchDown)
        button.addAction(UIAction { [weak self] _ in self?.stopRepeating() }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        return button
    }

    private func press(app: [UInt8], normal: [UInt8]) {
        guard let terminal else { return }
        send(terminal.getTerminal().applicationCursor ? app : normal)
    }

    private func stopRepeating() {
        repeatStart?.cancel()
        repeatStart = nil
    }

    /// F1 to F10, rarely needed, behind one key.
    private func functionKeys() -> UIButton {
        let actions = (0..<10).map { i in
            UIAction(title: "F\(i + 1)") { [weak self] _ in self?.send(EscapeSequences.cmdF[i]) }
        }
        let button = UIButton()
        style(button, title: nil, systemImage: "ellipsis")
        button.accessibilityLabel = "Function keys"
        button.menu = UIMenu(title: "Function keys", children: actions)
        button.showsMenuAsPrimaryAction = true
        return button
    }
}

#endif

/// The terminal's colours (terminalTheme.ts): the dashboard's ground and text, red, green and yellow
/// its own status colours, the rest from the same system palette, each readable on its ground.
@MainActor
enum TermPalette {
    static func background(dark: Bool) -> SwiftUI.Color { SwiftUI.Color(uiColor: color(dark ? 0x0B0B0C : 0xF5F5F7)) }

    static func apply(to view: TerminalView, dark: Bool) {
        let fg: UInt32 = dark ? 0xF5F5F7 : 0x1D1D1F
        let bg: UInt32 = dark ? 0x0B0B0C : 0xF5F5F7
        view.nativeForegroundColor = color(fg)
        view.nativeBackgroundColor = color(bg)
        #if os(iOS)
        view.backgroundColor = color(bg)
        view.keyboardAppearance = dark ? .dark : .light
        #endif
        view.caretColor = color(fg)
        view.selectedTextBackgroundColor = dark ? UIColor(white: 1, alpha: 0.22) : UIColor(white: 0, alpha: 0.16)
        view.installColors((dark ? darkANSI : lightANSI).map(ansi))
    }

    // black, red, green, yellow, blue, magenta, cyan, white, then the bright eight.
    private static let darkANSI: [UInt32] = [
        0x8E8E93, 0xFF453A, 0x30D158, 0xFF9F0A, 0x409CFF, 0xBF5AF2, 0x64D2FF, 0xD1D1D6,
        0x98989D, 0xFF6961, 0x4AE36F, 0xFFD60A, 0x70B4FF, 0xDA8FFF, 0x8BE4FF, 0xF5F5F7,
    ]
    private static let lightANSI: [UInt32] = [
        0x1D1D1F, 0xD70015, 0x1F7A35, 0xA65F00, 0x0040DD, 0x8944AB, 0x00668F, 0x58585D,
        0x636366, 0xB0000F, 0x1B6B2E, 0x875000, 0x0034B8, 0x7A2F9A, 0x005878, 0x48484A,
    ]

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func ansi(_ hex: UInt32) -> SwiftTerm.Color {
        // 8-bit channels widened to SwiftTerm's 16-bit ones.
        SwiftTerm.Color(red: UInt16((hex >> 16) & 0xFF) * 257, green: UInt16((hex >> 8) & 0xFF) * 257, blue: UInt16(hex & 0xFF) * 257)
    }
}
