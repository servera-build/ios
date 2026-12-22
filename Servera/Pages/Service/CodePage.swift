import SwiftUI

/// The code of a function.
struct CodePage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            CodeTab(context: context)
        }
    }
}
