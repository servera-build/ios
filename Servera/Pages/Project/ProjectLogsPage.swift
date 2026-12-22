import SwiftUI

/// What every service of the project writes, in one stream.
struct ProjectLogsPage: View {
    let project: ProjectModel
    /// What it was asked to show, by a link or another page.
    var query: String?
    @Environment(InstallationModel.self) private var model

    var body: some View {
        if let context = project.context(model.project(project.id)) {
            ProjLogsView(context: context, initialQuery: query ?? "").id(query)
        } else {
            Waiting().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
