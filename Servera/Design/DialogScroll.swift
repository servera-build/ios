import SwiftUI

/// What is long scrolls between a dialog's title and its actions, so that these are always in reach.
struct DialogScroll<Content: View>: View {
    /// What else needs room beside the actions.
    var spare: CGFloat = 0
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0
    /// As much as the window has left.
    @State private var most: CGFloat = 460
    /// There is more below the edge.
    @State private var more = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        // Words this large leave no room for a part that scrolls: the sheet scrolls as a whole.
        if type.isAccessibilitySize { content } else { scrolling }
    }

    private var scrolling: some View {
        ScrollView {
            content.padding(.horizontal, 24).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY < $0.contentSize.height - 8 } action: { more = $1 }
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(more ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 32)
            }
            .animation(.press, value: more)
        }
        .frame(minHeight: min(max(height, 1), 120), idealHeight: tall, maxHeight: tall)
        .padding(.horizontal, -24)
        .onAppear(perform: measure)
    }

    private var tall: CGFloat { min(max(height, 1), max(200, most - spare)) }

    private func measure() {
        #if os(macOS)
        guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && !$0.isSheet }) else { return }
        most = min(640, (window.sheetParent ?? window).frame.height - 300)
        #else
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        most = window.bounds.inset(by: window.safeAreaInsets).height - 240
        #endif
    }
}
