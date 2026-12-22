import SwiftUI

/// The rows of a database, to look at and to change.
struct DataPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            DatabaseTab(context: context)
        }
    }
}
