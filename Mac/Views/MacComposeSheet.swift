import SwiftUI

/// The Compose import for a project (/import/compose?project=…): the shared importer, with the
/// services joining this project and environment instead of a new project.
struct MacComposeSheet: View {
    let context: ProjectContext
    let content: String
    let done: (HomeCreated) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var model: HomeNewProjectModel?

    var body: some View {
        NavigationStack {
            if let model {
                HomeComposeImport(model: model,
                                  into: (context.project.id, context.environmentID, context.project.name),
                                  initialContent: content.isEmpty ? nil : content)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    }
                    .toast(Binding(get: { model.toast }, set: { model.toast = $0 }))
            }
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 640, idealHeight: 760)
        .task {
            if model == nil {
                model = HomeNewProjectModel(installation: context.installation, workspaceID: context.project.workspaceId) { created in
                    done(created)
                }
            }
        }
    }
}
