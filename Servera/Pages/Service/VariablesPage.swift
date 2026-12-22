import SwiftUI

/// The variables the service starts with.
struct VariablesPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            VariablesTab(context: context).frame(maxWidth: 976)
        }
    }
}
