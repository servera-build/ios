import SwiftUI

/// A dialog that belongs to no page: a menu of the bar opens it, or Search.
enum FrameDialog: Identifiable, Equatable {
    case newWorkspace, invitation(Session.Invitation), deleted, newEnvironment, sync, review, addServer, signOut, connect

    var id: String {
        switch self {
        case .invitation(let invitation): "invitation-\(invitation.id)"
        default: "\(self)"
        }
    }

    fileprivate var size: DialogSize? {
        switch self {
        case .newWorkspace, .newEnvironment: .medium
        case .invitation, .signOut: .small
        case .deleted, .sync, .review, .addServer: .large
        case .connect: nil
        }
    }
}

struct FrameQuestions: ViewModifier {
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model
    /// The Git accounts a new workspace may use, read before its dialog comes so that it does not grow
    /// under the eyes. When no answer comes soon, it does not wait for one.
    @State private var accounts: [GitAccount]?

    func body(content: Content) -> some View {
        content
            .task(id: route.dialog) {
                guard route.dialog == .newWorkspace else { accounts = nil; return }
                let client = model.installation.client()
                accounts = await withTaskGroup(of: [GitAccount]?.self) { group in
                    group.addTask { await GitAccount.all(client) }
                    group.addTask { try? await Task.sleep(for: .milliseconds(500)); return nil }
                    defer { group.cancelAll() }
                    return await group.next() ?? nil
                } ?? []
            }
            .dialog(item: showing { $0.size == .small }, size: .small) { inside($0) }
            .dialog(item: showing { $0.size == .medium && ($0 != .newWorkspace || accounts != nil) }, size: .medium) { inside($0) }
            .dialog(item: showing { $0.size == .large }, size: .large) { inside($0) }
            #if os(macOS)
            .sheet(item: showing { $0 == .connect }) { _ in ConnectAnother { route.dialog = nil } }
            #else
            // It is the first page again, so it is shown as that.
            .fullScreenCover(item: showing { $0 == .connect }) { _ in ConnectAnother { route.dialog = nil } }
            #endif
            .modifier(DeletedNews())
    }

    private func showing(_ which: @escaping (FrameDialog) -> Bool) -> Binding<FrameDialog?> {
        Binding(get: { route.dialog.flatMap { which($0) ? $0 : nil } }, set: { if $0 == nil, route.dialog.map(which) == true { route.dialog = nil } })
    }

    @ViewBuilder
    private func inside(_ dialog: FrameDialog) -> some View {
        switch dialog {
        case .newWorkspace: NewWorkspaceDialog(accounts: accounts ?? [])
        case .invitation(let invitation): InvitationDialog(invitation: invitation)
        case .deleted: RecentlyDeletedDialog()
        case .newEnvironment: if let project = route.place.project { NewEnvironmentDialog(project: model.open(project)) }
        case .sync: if let project = route.place.project { SyncDialog(project: model.open(project)) }
        case .review: if let project = route.place.project { ReviewChanges(project: model.open(project)) { route.dialog = nil } }
        case .addServer: AddServerDialog(servers: .of(model.installation))
        case .signOut: SignOutDialog()
        case .connect: EmptyView()
        }
    }
}

/// The way out of an installation, or of the demo.
private struct SignOutDialog: View {
    @Environment(AppModel.self) private var app
    @Environment(InstallationModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let installation = model.installation, demo = installation.isDemo
        QuestionFrame(demo ? "Leave the demo?" : "Sign out of \(installation.title)?", text: demo ? nil : "Your projects keep running.",
                      action: demo ? "Leave Demo" : "Sign Out", danger: false) {
            dismiss()
            await app.unpair(installation)
        }
    }
}

/// An invitation is taken or declined; closing it leaves it for later.
private struct InvitationDialog: View {
    let invitation: Session.Invitation
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss
    @State private var answering = false

    private var text: String {
        let role = invitation.role ?? "member", a = role == "owner" || role == "admin" ? "an \(role)" : "a \(role)"
        return invitation.invitedBy.map { "\($0) invited you as \(a)." } ?? "You are invited as \(a)."
    }

    var body: some View {
        DialogFrame("Join \(invitation.workspace ?? "the workspace")?", text: text) {
            EmptyView()
        } footer: {
            WorkButton("Decline") { try await answer(join: false) }.disabled(answering)
            WorkButton("Join", .primary) { try await answer(join: true) }.disabled(answering)
        }
    }

    private func answer(join: Bool) async throws {
        struct Accepted: Decodable, Sendable { let workspaceId: UUID }
        answering = true
        defer { answering = false }
        let path = "/me/invites/\(invitation.id.uuidString)"
        if join {
            let accepted: Accepted = try await session.client.call("POST", "\(path)/accept", body: Empty())
            await session.load()
            session.workspaceID = accepted.workspaceId
            await model.load()
            route.home()
        } else {
            try await session.client.send("POST", "\(path)/decline")
            await session.load()
        }
        dismiss()
    }
}

/// A name, and the installation's Git accounts it may use (ADR 0042): all of them, unless one is
/// turned off.
private struct NewWorkspaceDialog: View {
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State var accounts: [GitAccount]
    @State private var name = ""
    @State private var off: Set<String> = []

    private var named: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        DialogFrame("New Workspace") {
            VStack(alignment: .leading, spacing: 24) {
                FormField("Name") { Field("Name", text: $name, focusesFirst: true) { if !named.isEmpty { Task { await submit() } } } }
                if !accounts.isEmpty {
                    FormField("Can deploy from") {
                        Pane {
                            ForEach(accounts) { account in
                                SwitchRow(account.name, note: account.twin ? account.host : nil,
                                          isOn: Binding(get: { !off.contains(account.id) }, set: { if $0 { off.remove(account.id) } else { off.insert(account.id) } }))
                            }
                        }
                    }
                }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton()
            WorkButton("Create", .primary) { try await create() }.disabled(named.isEmpty)
        }
        .onChange(of: name) { if name.count > 60 { name = String(name.prefix(60)) } }
        .task {
            guard accounts.isEmpty else { return }
            let found = await GitAccount.all(session.client)
            withAnimation(.panel) { accounts = found }
        }
    }

    private func submit() async { do { try await create() } catch { toasts.fail(error) } }

    private func create() async throws {
        struct Body: Encodable, Sendable { let name: String; let github: [String] }
        struct Created: Decodable, Sendable { let id: UUID; let name: String }
        // With those still on their way left out, the workspace could deploy from nowhere.
        if accounts.isEmpty { accounts = await GitAccount.all(session.client) }
        let created: Created = try await session.client.post("/workspaces", body: Body(name: named, github: accounts.map(\.id).filter { !off.contains($0) }))
        await session.load()
        session.workspaceID = created.id
        dismiss()
        route.home()
        toasts.show("\(created.name) created")
    }
}

/// An account of a Git host the installation is connected to.
private struct GitAccount: Identifiable, Sendable {
    let id: String
    let name: String
    let host: String
    /// Another one has the same name: then its host tells them apart.
    var twin = false

    static func all(_ client: APIClient) async -> [GitAccount] {
        struct Status: Decodable, Sendable {
            struct Installation: Decodable, Sendable { let account: String }
            let installations: [Installation]?
            let staticToken: Bool?
        }
        struct Connection: Decodable, Sendable { let id: UUID; let kind: String; let flavor: String?; let name: String; let account: String }
        let hosts = ["github": "GitHub", "gitlab": "GitLab", "gitea": "Gitea", "forgejo": "Forgejo"]
        async let github: Status? = try? await client.get("/github")
        async let connections: [Connection]? = try? await client.get("/git/connections")
        let (status, others) = await (github, connections ?? [])
        var list = (status?.installations ?? []).map { GitAccount(id: $0.account.lowercased(), name: $0.account, host: "GitHub") }
        if status?.staticToken == true { list.append(GitAccount(id: "@token", name: "Access token", host: "GitHub")) }
        list += others.map { GitAccount(id: "\($0.kind):\($0.id.uuidString.lowercased())", name: $0.name, host: "\($0.account) on \(hosts[$0.flavor ?? $0.kind] ?? $0.kind)") }
        return list.map { a in
            var a = a
            a.twin = list.filter { $0.name == a.name }.count > 1
            return a
        }
    }
}
