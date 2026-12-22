import SwiftUI

// What the imports from Compose and Railway still stand on; Add itself is Servera/Pages/Add.

enum HomeNewRoute: Hashable { case compose, railway }

/// What an import works with: where the project is made, and what happens when it is there.
@MainActor
@Observable
final class HomeNewProjectModel {
    let installation: Installation
    let workspaceID: UUID?
    let onCreated: (HomeCreated) -> Void
    var toast: Toast?

    init(installation: Installation, workspaceID: UUID?, onCreated: @escaping (HomeCreated) -> Void) {
        self.installation = installation
        self.workspaceID = workspaceID
        self.onCreated = onCreated
    }

    var client: APIClient { installation.client() }

    func createProject(name: String) async throws -> HomeCreatedProject {
        struct Body: Encodable, Sendable { let name: String; let workspaceId: UUID? }
        return try await client.post("/projects", body: Body(name: name, workspaceId: workspaceID))
    }
}

/// An import as a page of its own on a phone.
struct HomeNewProjectSheet: View {
    let installation: Installation
    let workspaceID: UUID?
    let start: HomeNewRoute
    let onCreated: (HomeCreated) -> Void
    @State private var model: HomeNewProjectModel?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    Group {
                        switch start {
                        case .compose: HomeComposeImport(model: model)
                        case .railway: HomeRailwayImport(model: model)
                        }
                    }
                    .toast(Binding(get: { model.toast }, set: { model.toast = $0 }))
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .tint(Theme.fg)
        .onAppear {
            if model == nil { model = HomeNewProjectModel(installation: installation, workspaceID: workspaceID, onCreated: onCreated) }
        }
    }
}

extension Color {
    /// A colour from "#rrggbb", as the catalog gives a template's mark.
    init?(homeHex text: String) {
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
