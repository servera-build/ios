import SwiftUI

/// A new project: what it starts with.
struct NewProjectPage: View {
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model

    var body: some View {
        #if os(macOS)
        MacNewProjectScreen(installation: model.installation, workspaceID: session.workspace?.id, onCreated: created, onCancel: { route.farther() },
                            onCompose: { route.go { $0.page = .importCompose(project: nil) } }, onRailway: { route.go { $0.page = .importRailway } })
        #else
        HomeNewProjectSheet(installation: model.installation, workspaceID: session.workspace?.id, start: nil, onCreated: created)
        #endif
    }

    private func created(_ made: HomeCreated) {
        Task { await model.load(); route.arrive(at: made) }
    }
}
