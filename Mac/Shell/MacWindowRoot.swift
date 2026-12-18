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

extension View {
    /// The window toolbar on every page: clear, over the page's own colour, which runs up under it.
    /// The sidebar keeps its colour to the top of the window, under the window's buttons.
    func macToolbarGround() -> some View {
        toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .background(DS.bg.ignoresSafeArea())
    }
}
