import SwiftUI

/// A new project (⇧⌘N): whatever is chosen starts one of its own.
struct NewProjectPage: View {
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        #if os(iOS)
        if wide { page } else { AddSheet() }
        #else
        page
        #endif
    }

    private var page: some View {
        GeometryReader { geo in
            AddSurface(leave: { route.farther() })
                .onPane(radius: Corner.dialog)
                .frame(maxWidth: 640)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                // Where the page above has room it stands a little over the middle, as Search does.
                .padding(.top, max(16, (geo.size.height - AddSurface.height) * 0.38))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .takesFolders()
    }
}
