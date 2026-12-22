import SwiftUI

/// How the service is built, reached and run.
struct ServiceSettingsPage: View {
    let project: ProjectModel
    let item: CanvasService
    /// The pane, or the group in it, that was asked for.
    var section: String?
    var pushed = false
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            ServiceSettingsTab(context: context).frame(maxWidth: 976)
        }
    }
}
