import SwiftUI

/// The variables the service starts with.
struct VariablesPage: View {
    let project: ProjectModel
    let item: CanvasService

    var body: some View {
        Page { VariablesEditor(project, service: item.id).id(project.environmentID) }
    }
}
