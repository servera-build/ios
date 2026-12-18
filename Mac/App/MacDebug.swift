#if DEBUG
import AppKit
import SwiftUI

/// Launch arguments a development build takes, for screenshots and checks without a pointer:
///
/// - `-macSignIn "https://host|email|password"` signs in and pairs at launch.
/// - `-macNav projects|servers|agents|project:<name>` opens a place in the main window.
/// - `-macSection observability|logs|settings` opens a project's section.
/// - `-openLink servera://open?…` opens a place, as a notification would.
/// - `-macAppearance dark|light` sets the app's appearance.
/// - `-macSize 900x600` sets the main window's size.
/// - `-macSettings <pane>|thisMac` opens Settings on a pane.
/// - `-macPalette add|all` opens the command palette.
@MainActor
enum MacDebug {
    static var nav: String? { UserDefaults.standard.string(forKey: "macNav") }
    static var section: String? { UserDefaults.standard.string(forKey: "macSection") }
    static var settings: String? { UserDefaults.standard.string(forKey: "macSettings") }
    static var palette: String? { UserDefaults.standard.string(forKey: "macPalette") }

    static func launched(model: AppModel) {
        if let appearance = UserDefaults.standard.string(forKey: "macAppearance") {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if let text = UserDefaults.standard.string(forKey: "macSignIn") {
            let parts = text.split(separator: "|", maxSplits: 2).map(String.init)
            if parts.count == 3, let server = MacSignIn.server(from: parts[0]) {
                Task {
                    do {
                        if case .paired(let link) = try await MacSignIn.start(server: server, email: parts[1], password: parts[2]) {
                            try await model.pair(link)
                        }
                    } catch {
                        NSLog("macSignIn failed: \(error.localizedDescription)")
                    }
                }
            }
        }
        if let text = UserDefaults.standard.string(forKey: "openLink"), let url = URL(string: text) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                MacLinks.shared.handle(url, model: model)
            }
        }
        if let size = UserDefaults.standard.string(forKey: "macSize") {
            let parts = size.split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 {
                Task {
                    try? await Task.sleep(for: .seconds(0.6))
                    for window in NSApp.windows where window.isVisible && window.frame.width > 400 {
                        window.setFrame(NSRect(x: 80, y: 80, width: parts[0], height: parts[1]), display: true)
                    }
                }
            }
        }
    }
}

/// Opens Settings at launch when `-macSettings` asks for it.
struct MacDebugSettingsOpener: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Color.clear.task {
            guard MacDebug.settings != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            openSettings()
        }
    }
}
#endif
