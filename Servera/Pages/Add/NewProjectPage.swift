import SwiftUI

/// A page that takes the whole window for a while: making a project, or bringing one in.
struct FullPageStage: View {
    let page: FullPage
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model

    var body: some View {
        #if os(macOS)
        let workspace = session.workspace?.id
        switch page {
        case .newProject:
            MacNewProjectScreen(installation: model.installation, workspaceID: workspace, onCreated: created, onCancel: { route.farther() },
                                onCompose: { route.go { $0.page = .importCompose(project: nil) } }, onRailway: { route.go { $0.page = .importRailway } })
        case .importCompose:
            MacComposeImportScreen(installation: model.installation, workspaceID: workspace, onCreated: created, back: { route.go { $0.page = .newProject } })
        case .importRailway:
            MacRailwayImportScreen(installation: model.installation, workspaceID: workspace, onCreated: created, back: { route.go { $0.page = .newProject } })
        }
        #else
        let start: HomeNewRoute? = switch page {
        case .newProject: nil
        case .importCompose: .compose
        case .importRailway: .railway
        }
        HomeNewProjectSheet(installation: model.installation, workspaceID: session.workspace?.id, start: start, onCreated: created)
        #endif
    }

    private func created(_ made: HomeCreated) {
        Task {
            await model.load()
            route.go { p in
                p.page = nil
                p.leaveProject()
                p.home = .projects
                p.project = made.projectID
                p.environment = made.environmentID
                p.projectPlace = .services
                p.service = made.serviceID
                p.servicePlace = .overview
            }
        }
    }
}
