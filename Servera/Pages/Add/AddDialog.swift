import SwiftUI

/// Adds something to the project in view (⌘N): what it is made from, then the one thing it needs.
struct AddDialog: View {
    let project: ProjectModel
    var start: String?
    @Environment(InstallationModel.self) private var model

    var body: some View {
        DialogFrame("Add to \(project.project?.name ?? "Project")") { EmptyView() }
    }
}
