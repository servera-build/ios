import SwiftUI

/// How the project does: what it answers, and what it takes.
struct ProjectHealthPage: View {
    let project: ProjectModel
    @Environment(InstallationModel.self) private var model

    var body: some View {
        if let context = project.context(model.project(project.id)) {
            ObservabilityScreen(context: context)
        } else {
            Waiting().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
