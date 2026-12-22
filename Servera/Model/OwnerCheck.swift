import LocalAuthentication
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Asks the owner (Face ID, Touch ID or the passcode) before an action that changes what runs, such as
/// a redeploy or a rollback (ADR 0075). A device with no passcode set has no owner to ask: the same
/// question stands there as a plain one.
@MainActor
enum OwnerCheck {
    /// `reason` says what is about to happen: "Redeploy api".
    static func confirm(_ reason: String) async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return await ask(reason) }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    #if os(macOS)
    private static func ask(_ reason: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "\(reason)?"
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        guard let window = NSApp.keyWindow else { return alert.runModal() == .alertFirstButtonReturn }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
    #else
    private static func ask(_ reason: String) async -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard var top = scene?.keyWindow?.rootViewController else { return false }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return await withCheckedContinuation { answer in
            let alert = UIAlertController(title: "\(reason)?", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer.resume(returning: false) })
            let go = UIAlertAction(title: "Continue", style: .default) { _ in answer.resume(returning: true) }
            alert.addAction(go)
            alert.preferredAction = go
            top.present(alert, animated: true)
        }
    }
    #endif
}
