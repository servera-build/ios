import SwiftUI

/// A second workspace: its name, and which of the installation's Git accounts it may use. All of
/// them unless unticked, so someone who works alone does nothing.
struct NewWorkspace: View {
    let done: () -> Void
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var accounts: [Account] = []
    @State private var off = Set<String>()
    @State private var failure: Error?

    private struct Account: Identifiable { let id: String; let label: String; let note: String }
    private struct Wanted: Encodable, Sendable { let name: String; let github: [String] }
    private struct Made: Decodable, Sendable { let id: UUID; let name: String }

    private struct GitHub: Decodable, Sendable {
        struct Installation: Decodable, Sendable { let account: String; let accountType: String; let repositorySelection: String }
        let installations: [Installation]?
        let staticToken: Bool?
    }
    private struct Connection: Decodable, Sendable { let id: UUID; let kind: String; let flavor: String?; let name: String; let account: String }

    private var typed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        DialogFrame("New Workspace", text: "Keeps projects and people apart. Servers stay shared.") {
            VStack(alignment: .leading, spacing: 20) {
                FormField("Name") { Field("Name", text: $name, prompt: "Side Projects", focusesFirst: true) }
                    .onChange(of: name) { _, now in if now.count > 60 { name = String(now.prefix(60)) } }
                if !accounts.isEmpty {
                    FormField("Its members deploy from") {
                        VStack(spacing: 4) {
                            ForEach(accounts) { account in
                                TickRow(account.label, note: account.note, on: !off.contains(account.id)) { off.formSymmetricDifference([account.id]) } lead: {}
                            }
                        }
                    }
                }
                if let failure { Problem(failure, pane: "people") }
            }
            .animation(.panel, value: accounts.count)
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Create", .primary) { await create() }.disabled(typed.isEmpty).keyboardShortcut(.defaultAction)
        }
        .task { await load() }
    }

    private func load() async {
        let github: GitHub? = try? await session.client.get("/github")
        let connections: [Connection] = (try? await session.client.get("/git/connections")) ?? []
        let names = ["github": "GitHub", "gitlab": "GitLab", "gitea": "Gitea", "forgejo": "Forgejo"]
        accounts = (github?.installations ?? []).map {
            Account(id: $0.account.lowercased(), label: $0.account, note: $0.repositorySelection == "all" ? "Every repository on GitHub" : "Some repositories on GitHub")
        } + (github?.staticToken == true ? [Account(id: "@token", label: "Access token", note: "SERVERA_GITHUB_TOKEN on the server")] : [])
            + connections.map { Account(id: "\($0.kind):\($0.id.uuidString.lowercased())", label: $0.name, note: "\(names[$0.flavor ?? $0.kind] ?? $0.kind), as \($0.account)") }
    }

    private func create() async {
        failure = nil
        do {
            let made: Made = try await session.client.post("/workspaces", body: Wanted(name: typed, github: accounts.map(\.id).filter { !off.contains($0) }))
            await session.load()
            session.workspaceID = made.id
            await model.load()
            done()
            toasts.show("\(made.name) created")
        } catch { failure = error }
    }
}
