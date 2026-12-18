import SwiftUI

/// The root of every window: the dashboard's toasts, and the layer that draws what floats in-window.
struct MacWindowRoot: ViewModifier {
    @State private var toasts = DSToasts()

    func body(content: Content) -> some View {
        content
            .environment(toasts)
            .dsOverlayHost()
            .overlay { DSToastStack(toasts: toasts) }
    }
}

extension View {
    func macWindowRoot() -> some View { modifier(MacWindowRoot()) }
}
