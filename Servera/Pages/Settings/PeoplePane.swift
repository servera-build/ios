import SwiftUI

/// Who is in the workspace, and what is the workspace's: its name, how people sign in, what they did.
struct PeoplePane: View {
    @Environment(Session.self) private var session

    var body: some View {
        if let workspace = session.workspace {
            Groups {
                PeopleList(workspace: workspace)
                if session.isWorkspaceAdmin || session.isAdmin { WorkspaceRows(workspace: workspace) }
            }
            .id(workspace.id)
        } else if session.user != nil {
            EmptyState("You are in no workspace", text: "An invitation brings you into one.")
        } else {
            UnknownPerson()
        }
    }
}

/// Everyone in the workspace with their role, and who was invited to it.
private struct PeopleList: View {
    let workspace: Session.Workspace
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @State private var found: SetMembers?
    @State private var failure: String?
    @State private var all = false
    @State private var asking: Asked?
    @State private var fresh: UUID?
    /// The invitation that gets a new link.
    @State private var renewing: UUID?

    private enum Asked: Identifiable {
        case invite, link(SetCreatedInvite), remove(SetMember), leave
        var id: String {
            switch self {
            case .invite, .link: "invite"
            case .remove(let member): member.id.uuidString
            case .leave: "leave"
            }
        }
    }

    private static let first = 8
    private var path: String { "/workspaces/\(workspace.id.uuidString)" }
    private var mine: String { workspace.role ?? "viewer" }

    var body: some View {
        Group {
            if let found { list(found) } else if let failure { Pane { UnreadRow("People", failure, retry: load) } } else { SkeletonRows(3, marks: true) }
        }
        .task { await load() }
        .whenBack(load)
        .readsAgain {
            await session.load()
            await load()
        }
        .dialog(item: $asking) { dialog($0) }
    }

    private func list(_ people: SetMembers) -> some View {
        let me = session.user?.id
        let members = PeopleRules.inOrder(people.members, me: me)
        let invites = session.isWorkspaceAdmin ? people.invites ?? [] : []
        let same = PeopleRules.sharedNames(members)
        let shown = all || members.count <= Self.first + 1 ? members : Array(members.prefix(Self.first))
        let onlyOwner = members.count { $0.role == "owner" } == 1
        return Pane {
            ForEach(shown) { member in row(member, isMe: member.id == me, same: same, onlyOwner: onlyOwner) }
            if shown.count < members.count {
                ListAction("Show \(members.count - shown.count) More", .chevronDown, width: 32) { withAnimation(.panel) { all = true } }
            }
            ForEach(invites) { row($0) }
            if session.isWorkspaceAdmin {
                if session.isPrivate { EmptyRow("People can be invited once this installation is published") } else {
                    ListAction("Invite People", .plus, width: 32) { asking = .invite }
                }
            }
        }
    }

    private func row(_ member: SetMember, isMe: Bool, same: Set<String>, onlyOwner: Bool) -> some View {
        let who = member.who
        let manages = !isMe && PeopleRules.mayManage(mine, member.role)
        return NamedRow(who, aside: isMe ? "you" : nil, note: same.contains(member.name) ? member.email : nil,
                        value: member.disabled == true ? "Disabled" : PeopleRules.label(member.role)) {
            PersonPicture(name: who, address: member.avatar).opacity(member.disabled == true ? 0.5 : 1)
        } trail: {
            FactsMenu("More for \(who)", facts: [
                member.name.isEmpty ? nil : member.email,
                member.disabled == true ? "\(PeopleRules.label(member.role)), disabled by the identity provider" : nil,
                "Joined \(Format.ago(member.joinedAt))",
                member.managed == true ? "Role given by a group" : nil,
            ]) {
                if manages {
                    Picker("Role", selection: Binding(get: { member.role }, set: { role in if role != member.role { Task { await give(role, to: member) } } })) {
                        ForEach(PeopleRules.roles(for: mine).reversed(), id: \.role) { Text($0.label).tag($0.role) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    Divider()
                }
                Button("Copy Email") { Clipboard.copy(member.email) }
                if isMe {
                    Divider()
                    KeptButton("Leave Workspace…", why: member.role == "owner" && onlyOwner ? "You are its only owner" : nil) { asking = .leave }
                } else if manages {
                    Divider()
                    Button("Remove…", role: .destructive) { asking = .remove(member) }
                }
            }
        }
    }

    private func row(_ invite: SetInvite) -> some View {
        let mailed = invite.notMailed != true
        return NamedRow(invite.email, value: renewing == invite.id ? "Inviting again…" : mailed ? "Invited" : "Not mailed", valueTone: mailed || renewing == invite.id ? nil : .warning) {
            RowLead(width: 32) { Icon(.mail, size: 20) }
        } trail: {
            FactsMenu("More for \(invite.email)", facts: [
                PeopleRules.label(invite.role),
                "Invited \(Format.ago(invite.createdAt))\(invite.invitedBy.map { $0.isEmpty ? "" : " by \($0)" } ?? "")",
                "Works until \(Format.shortDate(invite.expiresAt))",
            ]) {
                Button("New Link") { Task { await again(invite) } }.disabled(session.isPrivate || renewing != nil)
                Divider()
                Button("Withdraw", role: .destructive) { Task { await withdraw(invite) } }
            }
        }
        .fresh(fresh == invite.id)
    }

    @ViewBuilder
    private func dialog(_ asked: Asked) -> some View {
        switch asked {
        case .invite:
            InviteDialog(workspace: workspace, link: nil) { sent in
                fresh = sent.invite.id
                Task { await load() }
            }
        case .link(let sent): InviteDialog(workspace: workspace, link: sent) { _ in }
        case .remove(let member):
            QuestionFrame("Remove \(member.who)?", text: "They lose access to \(workspace.name) at once. Their account stays, and they can be invited again.", action: "Remove") {
                try await session.client.delete("\(path)/members/\(member.id.uuidString)")
                asking = nil
                await load()
            }
        case .leave:
            QuestionFrame("Leave \(workspace.name)?", text: "Its projects leave your list. An owner or an admin can invite you back.", action: "Leave") {
                guard let me = session.user?.id else { return }
                try await session.client.delete("\(path)/members/\(me.uuidString)")
                asking = nil
                await session.goElsewhere(from: workspace, model: model, route: route)
                toasts.show("You left \(workspace.name)")
            }
        }
    }

    private func load() async {
        do {
            let people: SetMembers = try await session.client.get("\(path)/members")
            withAnimation(found == nil ? nil : .panel) { found = people }
            failure = nil
        } catch { if found == nil, !Task.isCancelled { failure = Unread.why(error) } }
    }

    private func give(_ role: String, to member: SetMember) async {
        do { try await session.client.send("PATCH", "\(path)/members/\(member.id.uuidString)", body: ["role": role]) } catch { toasts.fail(error) }
        await load()
    }

    private func withdraw(_ invite: SetInvite) async {
        do { try await session.client.delete("\(path)/invites/\(invite.id.uuidString)") } catch { toasts.fail(error) }
        await load()
    }

    /// Inviting the same address again replaces its link.
    private func again(_ invite: SetInvite) async {
        renewing = invite.id
        defer { renewing = nil }
        do {
            let sent: SetCreatedInvite = try await session.client.post("\(path)/invites", body: ["email": invite.email, "role": invite.role])
            fresh = sent.invite.id
            asking = .link(sent)
        } catch { toasts.fail(error) }
        await load()
    }
}

/// The rest of People: the workspace itself, how people sign in and what they did. Each row is there
/// for who may use it.
private struct WorkspaceRows: View {
    let workspace: Session.Workspace
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @State private var open: Opened?

    private enum Opened: String, Identifiable {
        case edit, templates, delete
        var id: Self { self }
    }

    var body: some View {
        Pane {
            // Workspaces run on the installation's servers: its administrator makes them. Owners delete theirs.
            NamedRow("Workspace", value: workspace.name, isLabel: true, action: session.isWorkspaceAdmin ? { open = .edit } : nil) {} trail: {
                if session.isAdmin || workspace.role == "owner" {
                    RowMenu("More for the workspace") {
                        if session.isWorkspaceAdmin { Button("Name and Picture…") { open = .edit } }
                        if session.isAdmin { Button("New Workspace…") { route.dialog = .newWorkspace } }
                        if workspace.role == "owner" {
                            Divider()
                            KeptButton("Delete Workspace…", why: kept) { open = .delete }
                        }
                    }
                }
            }
            if session.isWorkspaceAdmin, !templates.isEmpty { Row("Templates", value: Format.count(templates.count)) { open = .templates } }
            if session.isAdmin, session.knowsAdministrators == true { Row("Administrators") { route.open(settings: .administrators) } }
            if session.isAdmin { Row("Sign-In") { route.open(settings: .signIn) } }
            if session.isWorkspaceAdmin { Row("Activity Log") { route.open(settings: .activity) } }
        }
        .task {
            if session.isWorkspaceAdmin { await shelf.readSaved(workspace.id) }
            #if DEBUG
            if UserDefaults.standard.string(forKey: "show") == "templates" { open = .templates }
            #endif
        }
        .dialog(item: $open) { which in
            switch which {
            case .templates: TemplatesDialog(workspace: workspace.id, shelf: shelf)
            case .edit: NamePictureDialog("Name and Picture", name: workspace.name, address: workspace.logo, longest: 60, save: save)
            case .delete:
                QuestionFrame("Delete \(workspace.name)?", text: "Everyone in it loses it. It cannot be put back.", action: "Delete", typing: workspace.name) {
                    try await session.client.delete("/workspaces/\(workspace.id.uuidString)")
                    open = nil
                    await session.goElsewhere(from: workspace, model: model, route: route)
                    toasts.show("\(workspace.name) deleted")
                }
            }
        }
    }

    private var shelf: AddShelf { .of(model.installation) }
    private var templates: [SavedTemplate] { shelf.saved[workspace.id]?.data ?? [] }

    /// What the server would refuse is said before anybody asks.
    private var kept: String? {
        if session.workspaces.count < 2 { return "It is your only one" }
        let projects = (model.projects ?? []).count { $0.workspaceId == workspace.id }
        return projects > 0 ? "It has \(Format.plural(projects, "project"))" : nil
    }

    private func save(name: String?, picture: NamePictureDialog.Picture) async throws {
        let path = "/workspaces/\(workspace.id.uuidString)"
        switch picture {
        case .kept: break
        case .gone: try await session.client.delete("\(path)/logo")
        case .new(let data): try await session.client.upload("PUT", "\(path)/logo", data: data, type: "image/png")
        }
        if let name { try await session.client.patch(path, body: ["name": name]) }
        await session.load()
    }
}

extension Session {
    /// Goes to another workspace once this one is left or gone.
    fileprivate func goElsewhere(from workspace: Workspace, model: InstallationModel, route: Route) async {
        if let next = workspaces.first(where: { $0.id != workspace.id }) { workspaceID = next.id }
        await load()
        await model.load()
        route.go { $0 = Place() }
    }
}
