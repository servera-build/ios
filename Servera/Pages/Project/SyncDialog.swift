import SwiftUI

/// Brings what differs in another environment into the one in view.
struct SyncDialog: View {
    let project: ProjectModel
    @Environment(InstallationModel.self) private var model

    var body: some View {
        if let context = project.context(model.project(project.id)), let environment = project.environment {
            ProjSyncEnvironmentSheet(context: context, environments: project.environments, target: environment)
        }
    }
}
