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
    /// `reason` says what is about to happen: "Redeploy api". `asked`: a dialog has just put the plain
    /// question, which is not put twice.
    static func confirm(_ reason: String, asked: Bool = false) async -> Bool {
        let context = LAContext()
        #if DEBUG
        // -noPasscode YES: as on a device without one.
        if UserDefaults.standard.bool(forKey: "noPasscode") { return asked ? true : await ask(reason) }
        #endif
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return asked ? true : await ask(reason) }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    /// The button says what it does, as in every other question: "Redeploy".
    private static func verb(_ reason: String) -> String {
        reason.hasPrefix("Put back") ? "Put Back" : String(reason.prefix { $0 != " " })
    }

    #if os(macOS)
    private static func ask(_ reason: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "\(reason)?"
        alert.addButton(withTitle: verb(reason))
        alert.addButton(withTitle: "Cancel")
        guard let window = NSApp.keyWindow else { return alert.runModal() == .alertFirstButtonReturn }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
    #else
    private static func ask(_ reason: String) async -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return false }
        // In a window of its own: a menu or a sheet on its way out would take the question with it.
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        return await withCheckedContinuation { answer in
            let alert = UIAlertController(title: "\(reason)?", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer.resume(returning: false) })
            let go = UIAlertAction(title: verb(reason), style: .default) { _ in answer.resume(returning: true) }
            alert.addAction(go)
            alert.preferredAction = go
            window.rootViewController?.present(alert, animated: true)
        }
    }
    #endif
}
