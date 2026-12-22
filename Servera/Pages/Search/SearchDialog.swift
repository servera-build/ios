import SwiftUI

/// Search (⌘K): projects, services, places and what can be done, by typing a few letters. Over a
/// laptop's page it floats near the top; on a phone it is a page of its own.
struct SearchDialog: View {
    let close: () -> Void
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Field("Search", text: $text, prompt: "Projects and services", focusesFirst: true)
            let found = (model.projects ?? []).filter { text.isEmpty || $0.name.localizedCaseInsensitiveContains(text) }.prefix(8)
            Pane {
                ForEach(found) { project in
                    Row(project.name) { close(); route.open(project: project.id) }
                }
            }
        }
        .padding(20)
    }
}

/// Search over a laptop's page.
struct SearchLayer: View {
    let close: () -> Void
    @State private var window = CGSize.zero

    var body: some View {
        FloatLayer(inset: EdgeInsets(top: window.height * 0.12, leading: 16, bottom: 16, trailing: 16), close: close) {
            SearchDialog(close: close)
                .frame(width: min(600, max(320, window.width - 32)))
                .accessibilityIdentifier("search")
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { window = $0 }
    }
}
