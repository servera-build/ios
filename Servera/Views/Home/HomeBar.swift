import SwiftUI

// The Projects tab's bar, as the dashboard's HomeBar: the workspace (with the installation it is on)
// on the left; the status of everything, a new project and the account on the right.

/// The workspace in the bar, as a menu (WorkspaceSwitcher.tsx): open invitations to join or decline,
/// the workspaces to switch between, a new one for the installation's administrator, the current
/// one's settings; below them the installations this device is paired with.
struct HomeWorkspaceMenu: View {
    let installation: Installation
    /// How many projects each workspace has, once the projects are known.
    let counts: [UUID: Int]?
    let onConnectAnother: () -> Void
    let onNewWorkspace: () -> Void
    let onWorkspaceSettings: () -> Void
    let onToast: (Toast) -> Void
    @Environment(AppModel.self) private var model
    @Environment(Session.self) private var session

    var body: some View {
        Menu {
            if !session.invitations.isEmpty {
                Section("Invitations") {
                    ForEach(session.invitations) { invitation in
                        Menu {
                            Button("Join", systemImage: "checkmark") { Task { await join(invitation) } }
                            Button("Decline", systemImage: "xmark", role: .destructive) { Task { await decline(invitation) } }
                        } label: {
                            Text(invitation.workspace ?? "Workspace")
                            Text(["As \(invitation.role ?? "member")", invitation.invitedBy.map { "from \($0)" }].compactMap { $0 }.joined(separator: ", "))
                        }
                    }
                }
            }
            if !session.workspaces.isEmpty {
                Section("Workspaces") {
                    ForEach(session.workspaces) { workspace in
                        Button {
                            session.workspaceID = workspace.id
                        } label: {
                            if workspace.id == session.workspace?.id { Image(systemName: "checkmark") }
                            Text(workspace.name)
                            Text(projectCount(workspace))
                        }
                        .accessibilityAddTraits(workspace.id == session.workspace?.id ? .isSelected : [])
                    }
                }
            }
            Section {
                // Workspaces run on the installation's servers: its administrator makes them (ADR 0042).
                if session.isAdmin {
                    Button("New Workspace", systemImage: "plus", action: onNewWorkspace)
                }
                Button("Workspace Settings", systemImage: "slider.horizontal.3", action: onWorkspaceSettings)
            }
            Section("Installation") {
                ForEach(model.installations) { other in
                    Button {
                        model.select(other.id)
                    } label: {
                        if other.id == installation.id {
                            Label(other.title, systemImage: "checkmark")
                        } else {
                            Text(other.title)
                        }
                    }
                }
                Button("Connect Another", systemImage: "qrcode.viewfinder", action: onConnectAnother)
            }
        } label: {
            HStack(spacing: 10) {
                Mark(motion: .still)
                    .frame(width: 22, height: 22)
                    .foregroundStyle(Theme.fg)
                Rectangle().fill(Theme.borderStrong).frame(width: 1, height: 18)
                if let workspace = session.workspace, let logo = workspace.logo, !logo.isEmpty {
                    HomeRemoteImage(address: logo, installation: installation, size: 22)
                }
                Text(session.workspace?.name ?? installation.title)
                    .font(.ui.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                if !session.invitations.isEmpty {
                    Circle().fill(Theme.accent).frame(width: 6, height: 6)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.ui.caption2.weight(.semibold))
                    .foregroundStyle(Theme.fgSubtle)
            }
            .fixedSize()
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier("workspace-switcher")
    }

    private var label: String {
        var text = "Workspace: \(session.workspace?.name ?? "none")"
        let n = session.invitations.count
        if n > 0 { text += ", \(homePlural(n, "invitation"))" }
        return text
    }

    private func projectCount(_ workspace: Session.Workspace) -> String {
        guard let counts else { return " " }
        return homePlural(counts[workspace.id] ?? 0, "project")
    }

    private func join(_ invitation: Session.Invitation) async {
        struct Accepted: Decodable, Sendable { let workspaceId: UUID }
        do {
            let accepted: Accepted = try await session.client.call("POST", "/me/invites/\(invitation.id.uuidString)/accept", body: Empty())
            await session.load()
            session.workspaceID = accepted.workspaceId
            onToast(Toast(text: "You joined \(invitation.workspace ?? "the workspace")"))
        } catch {
            onToast(Toast(text: homeMessage(error), failed: true))
        }
    }

    private func decline(_ invitation: Session.Invitation) async {
        do {
            try await session.client.send("POST", "/me/invites/\(invitation.id.uuidString)/decline")
            await session.load()
            onToast(Toast(text: "Declined the invitation to \(invitation.workspace ?? "the workspace")"))
        } catch {
            onToast(Toast(text: homeMessage(error), failed: true))
        }
    }
}

/// A picture the installation serves (a workspace's logo), in a small rounded square.
struct HomeRemoteImage: View {
    let address: String
    let installation: Installation
    var size: CGFloat = 22
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.surface3
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.border, lineWidth: 1))
        .accessibilityHidden(true)
        .task(id: address) {
            if let data = try? await installation.client().data(at: address) { image = UIImage(data: data) }
        }
    }
}

/// One status for the whole installation, as a status page shows it (HomeBar.tsx, HealthButton): a
/// dot and a word when all is well, the number of issues when not, and the issues themselves, each
/// opening its place, in a popover.
struct HomeStatusButton: View {
    /// Changes made elsewhere wake the loop below (the Mac); without, it polls.
    @Environment(LiveChanges.self) private var live: LiveChanges?
    let installation: Installation
    /// Every project, of every workspace: the status covers them all.
    let projects: [ProjectSummary]?
    let openProject: (ProjectSummary, UUID?) -> Void
    let openNode: (UUID) -> Void
    @Environment(Session.self) private var session
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var nodes: [HomeNodeGlance]?
    @State private var shown = false

    private var failing: [ProjectSummary] { (projects ?? []).filter { $0.failing > 0 } }
    private var offline: [HomeNodeGlance] { (nodes ?? []).filter { $0.online != true } }
    private var issues: Int { failing.count + offline.count }
    private var loading: Bool { projects == nil || nodes == nil }

    var body: some View {
        Button { shown = true } label: {
            HStack(spacing: 7) {
                ZStack {
                    if !loading {
                        Circle().fill((issues > 0 ? Theme.danger : Theme.success).opacity(0.25)).frame(width: 14, height: 14)
                    }
                    Circle().fill(loading ? Theme.fgSubtle : issues > 0 ? Theme.danger : Theme.success).frame(width: 8, height: 8)
                }
                if let word { Text(word).monospacedDigit() }
            }
            .font(.ui.subheadline.weight(.medium))
            .foregroundStyle(Theme.fgMuted)
            .padding(.horizontal, word == nil ? 2 : 4)
            .fixedSize()
        }
        .accessibilityLabel(issues > 0 ? "\(issues) issues" : "Status: operational")
        .accessibilityIdentifier("status-button")
        .popover(isPresented: $shown) {
            popover
                .presentationCompactAdaptation(.popover)
        }
        .task {
            while !Task.isCancelled {
                if let list: [HomeNodeGlance] = try? await session.client.get("/nodes") { nodes = list }
                await LiveChanges.wait(live, seconds: 30)
            }
        }
    }

    /// On a phone the dot says it, with the count beside it when there are issues.
    private var word: String? {
        let wide = sizeClass == .regular
        if loading { return wide ? "Status" : nil }
        if issues > 0 { return wide ? "\(issues) \(issues == 1 ? "issue" : "issues")" : "\(issues)" }
        return wide ? "Operational" : nil
    }

    @ViewBuilder
    private var popover: some View {
        if issues == 0 {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.success)
                Text("All systems operational")
                    .font(.ui.headline)
                    .foregroundStyle(Theme.fg)
                    .padding(.top, 4)
                let n = nodes?.count ?? 0
                Text("\(projects?.count ?? 0) projects · \(n) \(n == 1 ? "server" : "servers") online")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 26)
            .frame(width: 320)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !failing.isEmpty {
                        group("Projects") {
                            ForEach(failing) { project in issue(project) }
                        }
                    }
                    if !offline.isEmpty {
                        group("Servers") {
                            ForEach(offline) { node in
                                Button {
                                    shown = false
                                    openNode(node.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "server.rack").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                                        Text(node.name).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                                        Spacer()
                                        Text("Offline").font(.ui.caption).foregroundStyle(Theme.danger)
                                        if session.isAdmin {
                                            Image(systemName: "chevron.right").font(.ui.caption2.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                                        }
                                    }
                                    .padding(.vertical, 8)
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .disabled(!session.isAdmin)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .frame(width: 340)
            .frame(maxHeight: 420)
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
            content()
        }
    }

    private func issue(_ project: ProjectSummary) -> some View {
        let broken = (project.preview ?? []).filter { $0.status == "failed" || $0.status == "crashed" }
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                shown = false
                openProject(project, nil)
            } label: {
                Text(project.name).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
            }
            .buttonStyle(.plain)
            ForEach(broken) { service in
                Button {
                    shown = false
                    openProject(project, service.id)
                } label: {
                    HStack(spacing: 8) {
                        Circle().fill(Theme.danger).frame(width: 6, height: 6)
                        Text(service.name).foregroundStyle(Theme.fgMuted).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(service.status ?? "").foregroundStyle(Theme.danger)
                        Image(systemName: "arrow.right").font(.ui.caption2).foregroundStyle(Theme.fgMuted)
                    }
                    .font(.ui.caption)
                    .padding(.vertical, 3)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}

/// A new workspace's name, and which of the installation's Git accounts it may use: all of them
/// unless unticked, so someone who works alone does nothing (WorkspaceSwitcher.tsx, NewWorkspaceForm).
struct HomeNewWorkspaceSheet: View {
    let onCreated: (UUID, String) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var accounts: [Account] = []
    @State private var off: Set<String> = []
    @State private var busy = false
    @State private var failure: String?

    struct Account: Identifiable {
        let id: String
        let label: String
        let detail: String
    }

    var body: some View {
        NavigationStack {
            PaneScroll {
                Text("Keep projects apart: work, side projects, a client. Servers and settings stay shared.")
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fgMuted)
                CardList {
                    FieldRow(label: "Name", text: $name, placeholder: "Side projects")
                }
                if !accounts.isEmpty {
                    PaneSection("Git accounts",
                                detail: "Members of this workspace can deploy the private repositories of the ticked accounts. Change it later in Settings → Git.") {
                        CardList {
                            ForEach(accounts) { account in
                                Button {
                                    if off.contains(account.id) { off.remove(account.id) } else { off.insert(account.id) }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: off.contains(account.id) ? "circle" : "checkmark.circle.fill")
                                            .font(.ui.title3)
                                            .foregroundStyle(off.contains(account.id) ? Theme.fgSubtle : Theme.fg)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(account.label).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                                            Text(account.detail).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(off.contains(account.id) ? [] : .isSelected)
                            }
                        }
                    }
                }
                if let failure { HomeErrorLine(text: failure) }
            }
            .navigationTitle("New Workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("Create") { Task { await create() } }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .task { await loadAccounts() }
        }
        .presentationDetents([.medium, .large])
    }

    private func loadAccounts() async {
        struct Status: Decodable, Sendable {
            struct Installation: Decodable, Sendable {
                let account: String
                let accountType: String
                let repositorySelection: String
            }
            let installations: [Installation]?
            let staticToken: Bool?
        }
        struct Connection: Decodable, Sendable {
            let id: UUID
            let kind: String
            let flavor: String?
            let name: String
            let account: String
        }
        let names = ["github": "GitHub", "gitlab": "GitLab", "gitea": "Gitea", "forgejo": "Forgejo"]
        let status: Status? = try? await session.client.get("/github")
        let connections: [Connection] = (try? await session.client.get("/git/connections")) ?? []
        var list = (status?.installations ?? []).map { i in
            Account(id: i.account.lowercased(), label: i.account,
                    detail: "\(i.accountType == "Organization" ? "Organization" : "Personal account") · \(i.repositorySelection == "all" ? "all repositories" : "selected repositories")")
        }
        if status?.staticToken == true {
            list.append(Account(id: "@token", label: "Access token", detail: "SERVERA_GITHUB_TOKEN on the server"))
        }
        list += connections.map { c in
            Account(id: "\(c.kind):\(c.id.uuidString.lowercased())", label: c.name,
                    detail: "\(names[c.flavor ?? c.kind] ?? c.kind) · as \(c.account)")
        }
        accounts = list
    }

    private func create() async {
        struct Body: Encodable, Sendable { let name: String; let github: [String] }
        struct Created: Decodable, Sendable { let id: UUID; let name: String }
        busy = true
        defer { busy = false }
        do {
            let body = Body(name: name.trimmingCharacters(in: .whitespaces), github: accounts.map(\.id).filter { !off.contains($0) })
            let created: Created = try await session.client.post("/workspaces", body: body)
            await session.load()
            session.workspaceID = created.id
            onCreated(created.id, created.name)
            dismiss()
        } catch {
            failure = homeMessage(error)
        }
    }
}
