import SwiftUI

/// What stands on the map of a project with nothing in it.
struct EmptyProject: View {
    @Environment(Route.self) private var route

    var body: some View {
        Button { route.add() } label: { Label("Add Your First Service", .plus) }
            .buttonStyle(.pill(.primary, .tall))
    }
}
