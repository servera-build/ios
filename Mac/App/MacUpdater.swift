import Sparkle
import SwiftUI

/// Updates for the Mac app outside the App Store (docs/mac.md): Sparkle reads the appcast this
/// repository publishes, checks each item's EdDSA signature against the key in Info.plist, and
/// installs through its sandboxed installer service. Debug builds never check.
@MainActor
final class MacUpdater {
    static let shared = MacUpdater()
    let controller: SPUStandardUpdaterController

    private init() {
        #if DEBUG
        let start = UserDefaults.standard.bool(forKey: "macUpdates")
        #else
        let start = true
        #endif
        controller = SPUStandardUpdaterController(startingUpdater: start, updaterDelegate: nil, userDriverDelegate: nil)
    }

    func checkForUpdates() { controller.checkForUpdates(nil) }
}
