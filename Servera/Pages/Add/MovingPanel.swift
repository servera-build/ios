import SwiftUI

/// A move from Railway that is under way: how far it is, over the top left of the map, and its steps
/// when opened. Nothing where nothing moves.
struct MovingPanel: View {
    let project: ProjectModel
    @Environment(InstallationModel.self) private var model

    var body: some View {
        #if os(macOS)
        if let context = project.context(model.project(project.id)) {
            MacMigrationPanel(context: context, maxHeight: 520).id(context.environmentID)
        }
        #else
        EmptyView()
        #endif
    }
}
