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
                // As far down as on the dashboard, or as high as a small window needs it.
                .padding(.top, max(16, min(40 + geo.size.height * 0.04, geo.size.height - AddSurface.height - 24)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .takesFolders()
    }
}
