import SwiftUI

/// A Docker Compose file and what it becomes: a project of its own, or services of `into`.
struct ComposeImportPage: View {
    let into: UUID?
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model

    var body: some View {
        #if os(macOS)
        if let into, let context = model.open(into).context(model.project(into)) {
            MacComposeSheet(context: context, content: route.compose ?? "", close: { route.farther() }, done: created)
        } else {
            MacComposeImportScreen(installation: model.installation, workspaceID: session.workspace?.id, onCreated: created, back: { route.farther() })
        }
        #else
        HomeNewProjectSheet(installation: model.installation, workspaceID: session.workspace?.id, start: .compose, onCreated: created)
        #endif
    }

    private func created(_ made: HomeCreated) {
        Task { await model.load(); route.arrive(at: made) }
    }
}
