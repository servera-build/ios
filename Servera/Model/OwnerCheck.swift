import Foundation
import LocalAuthentication

/// Asks the phone's owner (Face ID, Touch ID or the passcode) before an action that changes what
/// runs, such as a redeploy or a rollback (ADR 0075). A phone with no passcode set has no owner to
/// ask; the action's own confirmation stands then.
enum OwnerCheck {
    static func confirm(_ reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return true }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
