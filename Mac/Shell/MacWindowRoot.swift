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
    /// The window toolbar on every page: the page's own colour under it and the dashboard's
    /// hairline below, so a page with a canvas and one with a list look the same.
    func macToolbarGround() -> some View {
        toolbarBackgroundVisibility(.visible, for: .windowToolbar)
            .toolbarBackground(DS.bg, for: .windowToolbar)
    }
}
