import SwiftUI

/// Search (⌘K): projects, services, places and what can be done, by typing a few letters.
struct SearchDialog: View {
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        DialogFrame("Search") {
            VStack(alignment: .leading, spacing: 16) {
                Field("Search", text: $text, prompt: "Projects and services", focusesFirst: true)
                let found = (model.projects ?? []).filter { text.isEmpty || $0.name.localizedCaseInsensitiveContains(text) }.prefix(8)
                Pane {
                    ForEach(found) { project in
                        Row(project.name) { dismiss(); route.open(project: project.id) }
                    }
                }
            }
        }
    }
}
