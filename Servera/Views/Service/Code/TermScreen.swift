import SwiftTerm
import SwiftUI
import UIKit

/// One terminal session on screen: SwiftTerm's emulator in the dashboard's colours and monospace,
/// with the keys a phone's keyboard lacks above it (esc, ctrl, tab, ~ | / -, the arrows). It connects
/// once it knows how many columns and rows it has, and tells the server whenever that changes. A new
/// session is a new view (the caller changes its identity), so nothing is reused across reconnects.
struct TermScreen: UIViewRepresentable {
    let client: APIClient
    let serviceID: UUID
    let environmentID: UUID
    let mode: TermMode
    let replica: Int
    let onState: (TermState) -> Void
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> TerminalView {
        let view = TermEmulatorView(frame: CGRect(x: 0, y: 0, width: 320, height: 240),
                                    font: UIFont.monospacedSystemFont(ofSize: 13, weight: .regular))
        view.terminalDelegate = context.coordinator
        view.coordinator = context.coordinator
        view.optionAsMetaKey = true
        view.allowMouseReporting = false
        view.accessibilityLabel = "Terminal"
        view.accessibilityIdentifier = "terminal"
        TermPalette.apply(to: view, dark: colorScheme == .dark)
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ view: TerminalView, context: Context) {
        context.coordinator.parent = self
        let dark = colorScheme == .dark
        if context.coordinator.dark != dark {
            context.coordinator.dark = dark
            TermPalette.apply(to: view, dark: dark)
        }
    }

    static func dismantleUIView(_ view: TerminalView, coordinator: Coordinator) {
        coordinator.connection?.close()
        coordinator.connection = nil
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency TerminalViewDelegate {
        var parent: TermScreen
        weak var view: TerminalView?
        var connection: TermConnection?
        var dark: Bool?
        private var focusedOnce = false

        init(_ parent: TermScreen) { self.parent = parent }

        /// The view has its size: open the session with it, or tell the open one the new size.
        func laidOut(_ view: TerminalView) {
            let terminal = view.getTerminal()
            let cols = terminal.cols
            let rows = terminal.rows
            guard cols > 1, rows > 1 else { return }
            if let connection {
                connection.resize(cols: cols, rows: rows)
                return
            }
            let connection = TermConnection(client: parent.client, serviceID: parent.serviceID, environmentID: parent.environmentID,
                                            mode: parent.mode, replica: parent.replica, cols: cols, rows: rows)
            connection.output = { [weak view] bytes in view?.feed(byteArray: bytes[...]) }
            connection.onState = { [weak self] state in
                guard let self else { return }
                self.parent.onState(state)
                // Ready to type the moment it opens, as the dashboard focuses its terminal.
                if state == .open, !self.focusedOnce {
                    self.focusedOnce = true
                    _ = self.view?.becomeFirstResponder()
                }
            }
            self.connection = connection
            connection.start(cols: cols, rows: rows)
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            connection?.resize(cols: newCols, rows: newRows)
        }

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            connection?.send(Array(data))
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
}

/// SwiftTerm's view, telling its coordinator when layout gave it a size.
private final class TermEmulatorView: TerminalView {
    weak var coordinator: TermScreen.Coordinator?

    override func layoutSubviews() {
        super.layoutSubviews()
        coordinator?.laidOut(self)
    }
}

/// The terminal's colours (terminalTheme.ts): the dashboard's ground and text, red, green and yellow
/// its own status colours, the rest from the same system palette, each readable on its ground.
@MainActor
enum TermPalette {
    static func apply(to view: TerminalView, dark: Bool) {
        let fg: UInt32 = dark ? 0xF5F5F7 : 0x1D1D1F
        let bg: UInt32 = dark ? 0x0B0B0C : 0xF5F5F7
        view.nativeForegroundColor = color(fg)
        view.nativeBackgroundColor = color(bg)
        view.backgroundColor = color(bg)
        view.caretColor = color(fg)
        view.selectedTextBackgroundColor = dark ? UIColor(white: 1, alpha: 0.22) : UIColor(white: 0, alpha: 0.16)
        view.keyboardAppearance = dark ? .dark : .light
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
