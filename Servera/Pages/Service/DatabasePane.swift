import SwiftUI

/// What only a database has to set, as a pane of its service's settings.
struct DatabasePane: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) { DatabaseSettingsSection(context: context) }
    }
}
