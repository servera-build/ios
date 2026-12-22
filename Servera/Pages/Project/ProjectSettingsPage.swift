import SwiftUI

/// A project's settings.
struct ProjectSettingsPage: View {
    let project: ProjectModel
    let pane: ProjectPane?
    @Environment(InstallationModel.self) private var model

    var body: some View {
        if let context = project.context(model.project(project.id)) {
            ProjectSettingsScreen(context: context, start: pane.flatMap { ProjSettingsSection(rawValue: $0 == .access ? "tokens" : $0.rawValue) })
        } else {
            Waiting().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
