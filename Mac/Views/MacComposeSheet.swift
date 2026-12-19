import SwiftUI

/// The Compose import for a project (/import/compose?project=…): the import page over the
/// project, with the services joining this project and environment instead of a new project.
struct MacComposeSheet: View {
    let context: ProjectContext
    let content: String
    let close: () -> Void
    let done: (HomeCreated) -> Void
    @State private var model: HomeNewProjectModel?

    var body: some View {
        ZStack {
            DS.bg
            if let model {
                MacComposeImportPage(model: model,
                                     into: (context.project.id, context.environmentID, context.project.name),
                                     initialContent: content.isEmpty ? nil : content,
                                     back: close)
                    .toast(Binding(get: { model.toast }, set: { model.toast = $0 }))
            }
        }
        .task {
            if model == nil {
                model = HomeNewProjectModel(installation: context.installation, workspaceID: context.project.workspaceId) { created in
                    done(created)
                }
            }
        }
    }
}
