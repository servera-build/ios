#if os(iOS)
import SwiftUI

/// A question over whatever is open, a dialog with something half typed too: SwiftUI would close that to
/// present its own.
struct ApproveSheet: View {
    @State var question: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ApprovePage(id: question) { next in if let next { question = next } else { dismiss() } }
            // It is made outside the scene, which would say that it is in the background.
            .environment(\.scenePhase, .active)
    }

    /// Presents it when something is in front of the page, or the page itself is `busy`; false when it can
    /// open as the page it is.
    static func show(_ question: UUID, busy: Bool, @ViewBuilder _ content: (UUID) -> some View) -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow, let root = window.rootViewController else { return false }
        guard busy || root.presentedViewController != nil else { return false }
        var top = root
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let sheet = Host(rootView: AnyView(content(question)))
        sheet.tag = question
        if let before = top as? Host {
            guard before.tag != question, let under = before.presentingViewController else { return true }
            before.dismiss(animated: false) { under.present(sheet, animated: false) }
        } else {
            top.present(sheet, animated: true)
        }
        return true
    }

    private final class Host: UIHostingController<AnyView> { var tag: UUID? }
}
#endif
