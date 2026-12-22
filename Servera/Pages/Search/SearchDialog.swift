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

/// Search over a laptop's page: a click beside it, or Esc, closes it.
struct SearchLayer: View {
    let close: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color.black.opacity(0.001).contentShape(.rect).onTapGesture(perform: close)
                SearchDialog(close: close)
                    .frame(width: min(600, geo.size.width - 32))
                    .onOver()
                    .padding(.top, max(12, geo.size.height * 0.12))
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityIdentifier("search")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        #if os(macOS)
        .onExitCommand(perform: close)
        #endif
        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
    }
}
