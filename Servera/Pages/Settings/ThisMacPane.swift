import SwiftUI

/// The server this Mac is (ADR 0099): whether it runs, what it may take, and its end.
struct ThisMacPane: View {
    @Environment(InstallationModel.self) private var model

    var body: some View {
        #if os(macOS)
        MacHomePage(installation: model.installation, projects: model.projects?.count).frame(minHeight: 700)
        #else
        EmptyView()
        #endif
    }
}
