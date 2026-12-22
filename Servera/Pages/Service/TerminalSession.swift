import SwiftTerm
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The terminal sessions of the project in view, one per service: a session outlives the page that
/// shows it, so coming back to it finds the shell where it was. They end when the project closes, or
/// when a session for another program or replica takes a service's place.
@MainActor
@Observable
final class TermSessions {
    @ObservationIgnored private var sessions: [UUID: TermSession] = [:]
    /// What each service's terminal runs, and in which replica.
    var modes: [UUID: TermMode] = [:]
    var replicas: [UUID: Int] = [:]

    /// The service's session for this program and replica: the one there is, or a new one in its place.
    /// It stays when a newer deployment comes, to say that its own is gone.
    func session(client: APIClient, key: TermSession.Key, deployment: UUID) -> TermSession {
        if let session = sessions[key.serviceID], session.key == key { return session }
        sessions[key.serviceID]?.close()
        let session = TermSession(client: client, key: key, deployment: deployment)
        sessions[key.serviceID] = session
        return session
    }

    /// What was opened in a service before, whatever runs now.
    func opened(_ service: UUID) -> TermSession? { sessions[service] }

    func closeAll() {
        sessions.values.forEach { $0.close() }
        sessions = [:]
    }
}

/// One terminal session: SwiftTerm's emulator in the design's colours, and its connection. It connects
/// the first time a page lays it out, and tells the server whenever its size changes (a rotation, an
/// unfolded Duo, a pinch).
@MainActor
@Observable
final class TermSession: NSObject, @preconcurrency TerminalViewDelegate {
    struct Key: Hashable {
        let serviceID: UUID
        let environmentID: UUID
        let mode: TermMode
        let replica: Int
    }

    let key: Key
    /// The deployment it runs in.
    private(set) var deployment: UUID
    private(set) var state: TermState = .idle
    /// Something is on its screen.
    private(set) var printed = false
    /// Why the last one ended: it stays while the next one is on its way.
    private(set) var end: TermEnd?
    /// What Enter does once it is over.
    @ObservationIgnored var again: () -> Void = {}
    #if os(iOS)
    /// Ctrl waits for its key.
    var ctrl = false
    #endif

    @ObservationIgnored let view: TermEmulatorView
    @ObservationIgnored private let client: APIClient
    @ObservationIgnored private var connection: TermConnection?
    @ObservationIgnored private var dark: Bool?

    static let defaultFontSize: CGFloat = 13
    static var fontSize: CGFloat {
        get { UserDefaults.standard.object(forKey: "terminal.fontSize") as? CGFloat ?? defaultFontSize }
        set { UserDefaults.standard.set(newValue, forKey: "terminal.fontSize") }
    }

    init(client: APIClient, key: Key, deployment: UUID) {
        self.client = client
        self.key = key
        self.deployment = deployment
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
        view.inputAccessoryView = TermKeyBar(session: self)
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
            guard let self else { return }
            view.feed(byteArray: bytes[...])
            if !printed { printed = true }
            if end != nil { end = nil }
        }
        connection.onState = { [weak self] state in
            guard let self else { return }
            self.state = state
            if let end = state.end { self.end = end }
            // Ready to type the moment it opens.
            if state == .open, self.view.window != nil { self.focus() }
        }
        self.connection = connection
        connection.start(cols: cols, rows: rows)
    }

    /// A new session in place of this one, under what is there.
    func restart(in deployment: UUID) {
        connection?.close()
        connection = nil
        self.deployment = deployment
        // Whatever the last program left on (its own screen, a hidden caret, colours) goes with it.
        if printed { view.feed(text: "\u{1b}[?1049l\u{1b}[!p\u{1b}[?25h\u{1b}[0m\r\n") }
        state = .connecting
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

    // MARK: TerminalViewDelegate

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        connection?.resize(cols: newCols, rows: newRows)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        if state.end != nil { if data.contains(13) { again() } } else { connection?.send(Array(data)) }
        #if os(iOS)
        ctrl = view.controlModifier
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

/// The terminal's colours (terminalTheme.ts): the dashboard's ground and text, red, green and yellow
/// its own status colours, the rest from the same system palette, each readable on its ground.
@MainActor
enum TermPalette {
    static func apply(to view: TerminalView, dark: Bool) {
        func color(_ ink: Ink) -> UIColor { Self.color((dark ? ink.page.dark : ink.page.light).hex) }
        view.nativeForegroundColor = color(.fg)
        view.nativeBackgroundColor = color(.bg)
        #if os(iOS)
        view.backgroundColor = color(.bg)
        view.keyboardAppearance = dark ? .dark : .light
        #endif
        view.caretColor = color(.fg)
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
