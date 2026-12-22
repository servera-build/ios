import SwiftUI

/// What was put online, newest first.
struct DeploymentsPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            DeploymentsTab(context: context) { route.open(deployment: $0.id) }.frame(maxWidth: 976)
        }
    }
}

/// One deployment: what it brought, how it went, and what can be done with it.
struct DeploymentPage: View {
    let project: ProjectModel
    let item: CanvasService
    let deployment: UUID
    @Environment(Route.self) private var route
    @State private var found: Deployment?
    @State private var failure: String?

    var body: some View {
        Loaded(found, failure: failure, retry: load) { found in
            if let context = project.context(for: item, route: route) {
                DeploymentSheet(context: context, deployment: found, back: { route.farther() }).frame(maxWidth: 976)
            }
        }
        .task(id: deployment) { await load() }
    }

    private func load() async {
        do { found = try await project.client.get("/deployments/\(deployment.uuidString)") } catch { failure = error.localizedDescription }
    }
}
