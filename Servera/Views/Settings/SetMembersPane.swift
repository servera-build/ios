import SwiftUI

/// Settings → Workspace → Members (MembersSection.tsx): who is in the workspace with what role, and
/// the invitations waiting. Owners and admins invite and change roles; everyone can leave.
struct SetMembersPane: View {
    let workspace: Session.Workspace
    @Environment(Session.self) private var session
    @State private var state: Loadable<SetMembers> = .loading
    @State private var busy: UUID?
    @State private var inviting = false
    @State private var removing: SetMember?
    @State private var toast: Toast?

    private var canManage: Bool { workspace.role == "owner" || workspace.role == "admin" }
    private var isOwner: Bool { workspace.role == "owner" }
    private var path: String { "/workspaces/\(workspace.id.uuidString)" }

    var body: some View {
        SetPaneBody(pane: .members) {
            LoadableView(state: state, skeletonRows: 3, retry: load) { data in
                VStack(alignment: .leading, spacing: 28) {
                    membersSection(data)
                    if canManage, let invites = data.invites, !invites.isEmpty { invitesSection(invites) }
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $inviting) {
            SetInviteSheet(workspace: workspace, isOwner: isOwner) { await load() }
        }
        .toast($toast)
    }

    private func membersSection(_ data: SetMembers) -> some View {
        let owners = data.members.filter { $0.role == "owner" }.count
        return SetSection(title: "Members", count: data.members.count,
                          info: SetRole.all.map { "\($0.label): \($0.hint)" }.joined(separator: "\n")) {
            if canManage {
                SmallButton(title: "Invite People", primary: true) { inviting = true }
            }
        } content: {
            CardList {
                ForEach(data.members) { m in
                    let me = m.userId == session.user?.id
                    // Owners manage everyone; admins everyone but owners, and never make one.
                    let canChange = canManage && !me && (isOwner || m.role != "owner")
                    // The last owner stays: no Leave for them, as the server would refuse it.
                    let canLeave = !(m.role == "owner" && owners == 1)
                    memberRow(m, me: me, canChange: canChange, canLeave: canLeave)
                }
            }
        }
    }

    private func memberRow(_ m: SetMember, me: Bool, canChange: Bool, canLeave: Bool) -> some View {
        let who = m.name.isEmpty ? m.email : m.name
        let line = (m.name.isEmpty ? "" : "\(m.email) · ")
            + (m.disabled == true ? "disabled by the identity provider" : "joined \(setRelative(m.joinedAt))")
            + (m.managed == true ? " · from a group" : "")
        return HStack(spacing: 12) {
            SetInitials(name: who, avatar: m.avatar)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(who).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                    if me { Text("you").font(.ui.caption).foregroundStyle(Theme.fgSubtle) }
                }
                Text(line).font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(2)
            }
            Spacer(minLength: 8)
            if busy == m.userId { ProgressView().controlSize(.small) }
            if canChange {
                Menu {
                    Picker("Role of \(who)", selection: Binding(get: { m.role }, set: { role in Task { await setRole(m, role) } })) {
                        ForEach(SetRole.all.filter { isOwner || $0.role != "owner" }, id: \.role) { Text($0.label).tag($0.role) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(SetRole.label(m.role))
                        Image(systemName: "chevron.up.chevron.down").font(.ui.caption2)
                    }
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fgMuted)
                }
                .disabled(busy != nil)
                .accessibilityLabel("Role of \(who)")
            } else {
                Text(SetRole.label(m.role)).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            }
            if me ? canLeave : canChange {
                SetMoreMenu(label: "More for \(who)") {
                    if me {
                        Button("Leave Workspace…", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { removing = m }
                    } else {
                        Button("Remove from Workspace…", systemImage: "person.badge.minus", role: .destructive) { removing = m }
                    }
                }
            } else {
                Color.clear.frame(width: 32, height: 32)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .opacity(busy == m.userId ? 0.6 : 1)
        .setConfirm($removing, id: m.id, title: me ? "Leave \(workspace.name)?" : "Remove \(who) from \(workspace.name)?",
                    action: me ? "Leave" : "Remove",
                    message: me ? "Its projects disappear from your list. An owner or admin can invite you back."
                        : "They lose access to its projects at once. Their account stays, and they can be invited again.") {
            Task { await remove(m) }
        }
    }

    private func invitesSection(_ invites: [SetInvite]) -> some View {
        SetSection("Invitations", count: invites.count, info: "Waiting to be accepted. Each link works for 7 days, and only for its email address.") {
            CardList {
                ForEach(invites) { i in
                    HStack(spacing: 12) {
                        SetInitials(name: i.email, outlined: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i.email).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                            Text("Invited \(setRelative(i.createdAt))\(i.invitedBy.map { " by \($0)" } ?? "") · \(SetRole.label(i.role))")
                                .font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
                            HStack(spacing: 6) {
                                Text("Expires \(setRelative(i.expiresAt))").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                                SetDot(tone: Theme.change)
                            }
                        }
                        Spacer(minLength: 8)
                        Button("Revoke") { Task { await revoke(i) } }
                            .font(.ui.subheadline.weight(.medium))
                            .foregroundStyle(Theme.fg)
                            .disabled(busy == i.id)
                    }
                    .padding(.horizontal, KitInset.row)
                    .padding(.vertical, 10)
                    .opacity(busy == i.id ? 0.6 : 1)
                }
            }
        }
    }

    private func load() async {
        do {
            state = .loaded(try await session.client.get("\(path)/members"))
        } catch is CancellationError {
        } catch {
            if state.value == nil { state = .failed(error.localizedDescription) }
        }
    }

    private func setRole(_ m: SetMember, _ role: String) async {
        guard role != m.role else { return }
        busy = m.userId
        defer { busy = nil }
        do {
            struct Body: Encodable { let role: String }
            try await session.client.patch("\(path)/members/\(m.userId.uuidString)", body: Body(role: role))
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func remove(_ m: SetMember) async {
        busy = m.userId
        defer { busy = nil }
        do {
            try await session.client.delete("\(path)/members/\(m.userId.uuidString)")
            if m.userId == session.user?.id {
                if let next = session.workspaces.first(where: { $0.id != workspace.id }) { session.workspaceID = next.id }
                await session.load()
                return
            }
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func revoke(_ i: SetInvite) async {
        busy = i.id
        defer { busy = nil }
        do {
            try await session.client.delete("\(path)/invites/\(i.id.uuidString)")
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// Inviting someone: their email address and a role, then the link (and whether it was emailed).
private struct SetInviteSheet: View {
    let workspace: Session.Workspace
    let isOwner: Bool
    let onInvited: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var role = "member"
    @State private var busy = false
    @State private var failure: String?
    @State private var sent: SetCreatedInvite?

    var body: some View {
        Group {
            if let sent {
                SetSheet(title: sent.emailed ? "Invitation sent" : "Send the invitation link", cancel: "Done") {
                    Text(sent.emailed
                         ? "Emailed to \(sent.invite.email). The link below is the same, if they need it again."
                         : "Send this link to \(sent.invite.email) however you like. It works for 7 days, and only for that address.")
                        .font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    if let error = sent.emailError {
                        Text("The email could not be sent: \(error)").font(.ui.caption).foregroundStyle(Theme.warning)
                    }
                    SetCopyField(value: link(sent), label: "Copy invitation link")
                    if let url = URL(string: link(sent)) {
                        ShareLink(item: url) { Label("Share Link", systemImage: "square.and.arrow.up") }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    Button("Invite Someone Else") {
                        email = ""
                        self.sent = nil
                    }
                    .font(.ui.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fgMuted)
                    .frame(maxWidth: .infinity)
                }
            } else {
                SetSheet(title: "Invite people to \(workspace.name)", action: "Invite",
                         actionEnabled: !email.trimmingCharacters(in: .whitespaces).isEmpty, busy: busy, run: { Task { await invite() } }) {
                    SetField(label: "Email address", text: $email, placeholder: "name@example.com", keyboard: .emailAddress)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Role").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                        SetChoiceList(selection: $role, options: SetRole.all.filter { isOwner || $0.role != "owner" }
                            .map { (value: $0.role, title: $0.label, detail: $0.hint) })
                    }
                    if let failure { SetProblemNote(summary: failure) }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func link(_ sent: SetCreatedInvite) -> String {
        session.installation.server.appending(path: "invite/\(sent.token)").absoluteString
    }

    private func invite() async {
        busy = true
        failure = nil
        defer { busy = false }
        do {
            struct Body: Encodable, Sendable { let email: String; let role: String }
            sent = try await session.client.call("POST", "/workspaces/\(workspace.id.uuidString)/invites",
                                                 body: Body(email: email.trimmingCharacters(in: .whitespaces), role: role))
            await onInvited()
        } catch {
            failure = error.localizedDescription
        }
    }
}
