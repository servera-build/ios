import SwiftUI

/// What every service of the project writes, in one stream.
struct ProjectLogsPage: View {
    let project: ProjectModel
    @Environment(InstallationModel.self) private var model

    var body: some View {
        if let context = project.context(model.project(project.id)) {
            ProjLogsView(context: context)
        } else {
            Waiting().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
