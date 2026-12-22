import SwiftUI

/// The copies of a database, and the way back to them.
struct BackupsPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            BackupsTab(context: context).frame(maxWidth: 976)
        }
    }
}
