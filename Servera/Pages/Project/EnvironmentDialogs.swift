import SwiftUI

/// A new environment, empty or as another one is.
struct NewEnvironmentDialog: View {
    let project: ProjectModel
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(model.project(project.id)) {
            ProjNewEnvironmentSheet(context: context, environments: project.environments, defaultFrom: project.environmentID) { id in
                Task { await project.load(); route.go { $0.environment = id } }
            }
        }
    }
}
