import SwiftUI

/// A new environment (EnvironmentSwitcher.tsx, NewEnvironmentDialog): its name, and the one it is
/// copied from, or none.
struct ProjNewEnvironmentSheet: View {
    let context: ProjectContext
    let environments: [ProjEnvironment]
    let defaultFrom: UUID?
    let created: (UUID) -> Void
    @State private var name = ""
    @State private var from: UUID?
    @State private var busy = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ProjFormSheet(title: "New Environment",
                      detail: "Environments are isolated copies of your services with their own variables, domains and deployments.",
                      action: "Create Environment", enabled: !name.trimmingCharacters(in: .whitespaces).isEmpty, busy: busy,
                      failure: failure, detents: [.medium, .large], run: submit) {
            ProjField(label: "Name", text: $name, placeholder: "staging")
            ProjMenuField(label: "Copy from",
                          hint: from == nil ? "Services appear in an empty environment but have no configuration there yet."
                              : "Copies service configuration, variables and volumes. Domains and deployments are not copied.",
                          selection: $from, options: [(nil, "Empty environment")] + environments.map { (Optional($0.id), $0.name) })
        }
        .onAppear { if from == nil { from = defaultFrom } }
    }

    private struct Payload: Encodable, Sendable {
        let name: String
        let from: UUID?
    }

    private func submit() {
        Task {
            busy = true
            defer { busy = false }
            do {
                let env: ProjEnvironment = try await context.client.call("POST", "/projects/\(context.project.id.uuidString)/environments",
                                                                         body: Payload(name: name.trimmingCharacters(in: .whitespaces), from: from))
                dismiss()
                created(env.id)
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
