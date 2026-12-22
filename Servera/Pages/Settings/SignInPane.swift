import SwiftUI

/// The accounts people can sign in with besides a password (OpenID Connect, SAML, GitHub), and who
/// still has a password.
struct SignInPane: View {
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @State private var found: SignInSettings?
    @State private var failure: Error?
    @State private var proof: Proof?
    @State private var asking: Asked?
    @State private var picked: ProviderPreset?
    @State private var locked = false
    @State private var fresh: UUID?
    @State private var choosing: Bool?

    private enum Asked: Identifiable {
        case add, edit(SignInProvider), groups(SignInProvider), scimToken(SignInProvider), scimOff(SignInProvider), scimMade(ScimGiven), remove(SignInProvider)
        var id: String {
            switch self {
            case .add: "add"
            case .edit(let p): "edit \(p.id)"
            case .groups(let p): "groups \(p.id)"
            case .scimToken(let p), .scimOff(let p): "scim \(p.id)"
            case .scimMade(let given): "made \(given.token)"
            case .remove(let p): "remove \(p.id)"
            }
        }
    }

    private struct ScimMade: Decodable, Sendable { let token: String; let url: String }
    private struct ScimGiven { let name: String; let token: String; let url: String }

    var body: some View {
        if !session.isAdmin, session.user != nil {
            EmptyState("Only administrators can open this") {}
        } else {
            Groups {
                if let found { settings(found) } else if let failure {
                    if (failure as? APIError)?.onlyInDashboard == true {
                        Pane { EmptyRow("How people sign in is set in the dashboard") { DashboardButton(pane: "sign-in") } }
                    } else {
                        PageError(Unread.why(failure), retry: load)
                    }
                } else {
                    SkeletonRows(2, marks: true)
                }
            }
            .modifier(Asking(proof: $proof, here: asking == nil))
            .task { await load() }
            .readsAgain(load)
            .onChange(of: asking?.id) { picked = nil }
            .dialog(isPresented: Binding(get: { asking != nil && isLarge }, set: { if !$0 { asking = nil } }), size: isPicking ? .medium : .large, locked: locked) { if let asking { dialog(asking) } }
            .dialog(isPresented: Binding(get: { asking != nil && !isLarge }, set: { if !$0 { asking = nil } }), size: .medium, locked: locked) { if let asking { dialog(asking) } }
        }
    }

    private var isPicking: Bool { if case .add = asking { picked == nil } else { false } }

    private var isLarge: Bool {
        switch asking {
        case .add, .edit, .groups: true
        default: false
        }
    }

    @ViewBuilder
    private func settings(_ s: SignInSettings) -> some View {
        Pane {
            ForEach(s.providers) { row($0, s) }
            // A provider sends people back to a public address, which a private installation has not.
            if session.isPrivate {
                EmptyRow("People can sign in with other accounts once this installation is published")
            } else {
                if s.providers.isEmpty { EmptyRow("Everyone signs in with a password") }
                ListAction("Add Provider", .plus) { asking = .add }
            }
        }
        if !s.providers.isEmpty {
            Pane {
                Row("Passwords", stacks: true) {
                    Segmented("Who can sign in with a password", selection: Binding(get: { choosing ?? s.policy.providersOnly }, set: { on in Task { await choose(on) } }),
                              options: [(false, "Everyone"), (true, "Administrators")])
                }
            }
        }
    }

    private func row(_ p: SignInProvider, _ s: SignInSettings) -> some View {
        NamedRow(p.name, value: p.people, action: { asking = .edit(p) }) {
            RowLead { ProviderMark(preset: ProviderPreset(of: p)) }
        } trail: {
            FactsMenu("More for \(p.name)", facts: [
                p.place,
                p.joinWorkspaceId.map { id in
                    "New people join \(session.workspaces.first { $0.id == id }?.name ?? "a workspace") as \(PeopleRules.label(p.joinRole).lowercased())s"
                },
                p.groupMappings.isEmpty ? nil
                    : "\(Format.plural(p.groupMappings.count, "group gives", "groups give")) workspaces\(p.requireGroup == true ? ", nobody else signs in" : "")",
                p.scim ? "Adds people through SCIM" : nil,
            ]) {
                Button("Edit…") { asking = .edit(p) }
                if p.kind != "github" {
                    Button("Groups…") { asking = .groups(p) }
                    if p.scim {
                        Button("New SCIM Token…") { asking = .scimToken(p) }
                        Button("Turn Off SCIM…") { asking = .scimOff(p) }
                    } else {
                        Button("Turn On SCIM") { Task { do { try await scim(p) } catch { fail(error) } } }
                    }
                }
                if p.kind == "saml" {
                    Button("Copy Entity ID") { Clipboard.copy(s.samlEntityId ?? "") }
                    Button("Copy ACS URL") { Clipboard.copy(s.samlAcsUrl ?? "") }
                } else {
                    Button("Copy Redirect URI") { Clipboard.copy(s.redirectUri) }
                }
                Divider()
                Button("Remove…", role: .destructive) { asking = .remove(p) }
            }
        }
        .fresh(fresh == p.id)
    }

    @ViewBuilder
    private func dialog(_ asked: Asked) -> some View {
        switch asked {
        case .add: if let found { ProviderDialog(settings: found, provider: nil, picked: $picked) { saved($0, new: true) } }
        case .edit(let p): if let found { ProviderDialog(settings: found, provider: p, picked: $picked) { saved($0, new: false) } }
        case .groups(let p): GroupsDialog(provider: p) { Task { await load() } }
        case .scimToken(let p):
            QuestionFrame("New SCIM Token for \(p.name)?", text: "The one it has stops working.", action: "Make", danger: false) { try await scim(p) }
                .modifier(Asking(proof: $proof))
        case .scimOff(let p):
            QuestionFrame("Turn Off SCIM for \(p.name)?", text: "Its token stops working. Accounts and their workspaces stay as they are.", action: "Turn Off") {
                try await proof?.run { try await session.client.delete("/settings/sign-in/providers/\(p.id.uuidString)/scim-token") }
                asking = nil
                await load()
            }
            .modifier(Asking(proof: $proof))
        case .scimMade(let given):
            DialogFrame("SCIM for \(given.name)", text: "Give both to \(given.name). It then adds people here, and shuts them out when they leave. The token is not shown again.", closes: false) {
                VStack(alignment: .leading, spacing: 20) {
                    FormField("Base URL") { CopyField(given.url) }
                    FormField("Token") { CopyField(given.token) }
                }
            } footer: {
                Button("Done") { asking = nil; locked = false }.modifier(MainDialogButton(leaves: true))
            }
        case .remove(let p):
            QuestionFrame("Remove \(p.name)?", text: found?.providers.count == 1 && found?.policy.providersOnly == true
                ? "Everyone signs in with a password again. Their accounts stay." : "Whoever signs in with it needs another way in from now on. Their accounts stay.", action: "Remove") {
                try await proof?.run { try await session.client.delete("/settings/sign-in/providers/\(p.id.uuidString)") }
                asking = nil
                await load()
            }
            .modifier(Asking(proof: $proof))
        }
    }

    private func saved(_ provider: SignInProvider, new: Bool) {
        if new { fresh = provider.id }
        Task { await load() }
    }

    private func load() async {
        do {
            let settings: SignInSettings = try await session.client.get("/settings/sign-in")
            withAnimation(found == nil ? nil : .panel) { found = settings }
            failure = nil
        } catch { if found == nil, !Task.isCancelled { failure = error } }
    }

    private func choose(_ providersOnly: Bool) async {
        choosing = providersOnly
        do {
            try await proof?.run { try await session.client.send("PUT", "/settings/sign-in/policy", body: ["providersOnly": providersOnly]) }
            await load()
        } catch { fail(error) }
        withAnimation(.surface) { choosing = nil }
    }

    /// The provider then adds people, switches them off and keeps their groups, with a token that is
    /// shown once. Nothing happens until it has both.
    private func scim(_ p: SignInProvider) async throws {
        guard let proof else { return }
        let made: ScimMade = try await proof.run { try await session.client.call("POST", "/settings/sign-in/providers/\(p.id.uuidString)/scim-token") }
        locked = true
        asking = .scimMade(ScimGiven(name: p.name, token: made.token, url: made.url))
        await load()
    }

    private func fail(_ error: Error) { if !(error is CancellationError) { toasts.fail(error) } }
}
