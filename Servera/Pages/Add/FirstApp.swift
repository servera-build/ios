import SwiftUI

/// An empty installation, or an empty workspace: one way in.
struct FirstApp: View {
    var workspace: String?
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        VStack(spacing: 32) {
            Text(workspace.map { "Nothing in \($0) yet" } ?? "Put your first app online")
                .type(wide ? .display : .heading, .semibold)
                .foregroundStyle(.fg)
                .multilineTextAlignment(.center)
            Button { route.show(.newProject) } label: { Label("New Project", .plus) }
                .buttonStyle(.pill(.primary, .tall))
        }
        .frame(maxWidth: .infinity)
        .containerRelativeFrame(.vertical) { height, _ in height * 0.7 }
    }
}
