import SwiftUI

/// What a service shows first: how it is, how to reach it, and how much it uses.
struct ServiceOverviewPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            OverviewTab(context: context, showTab: { route.open(service: item.id, at: $0.place) }, openDeployment: { route.open(deployment: $0.id) }).frame(maxWidth: 976)
        }
    }
}
