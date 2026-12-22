import SwiftUI

/// Settings → Git providers (GitHubSection.tsx, GitServersSection.tsx): the GitHub App and where it
/// is installed, GitLab, Gitea and Forgejo servers, and which workspaces may use which account.
struct SetGitPane: View {
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var status: Loadable<SetGitHubStatus> = .loading
    @State private var connections: [SetGitConnection]?
    @State private var connectionsError: String?
    @State private var disconnecting = false
    @State private var removing: SetGitConnection?
    @State private var adding = false
    @State private var busy: String?
    @State private var dashboard: SetDashboardOnly?
    @State private var toast: Toast?

    var body: some View {
        SetPaneBody(pane: .github) {
            github
            servers
            if let st = status.value { access(st) }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $adding) {
            SetAddGitServerSheet { c in
                toast = Toast(text: "\(c.name) connected")
                await load()
            }
        }
        .dashboardOnly($dashboard)
        .toast($toast)
    }

    // MARK: GitHub

    private var github: some View {
        SetSection(title: "GitHub",
                   info: "A private GitHub App that you own gives Servera read access to the repositories you choose, deploys on every push, and shows each deployment's result next to its commit. Public repositories build without it.") {
            if let st = status.value, st.configured, let app = st.app {
                if app.public == false {
                    // GitHub installs a private app only on its owner's account: it is made public there first.
                    // The Mac uses the dashboard's external-link mark; the iPhone keeps its arrow.
                    SmallButton(title: "Allow Other Accounts", systemImage: KitInset.centered ? "arrow.up.right.square" : "arrow.up.right") {
                        open(app.advancedUrl)
                    }
                } else {
                    SmallButton(title: "Install on Another Account", busy: busy == "install") { Task { await install() } }
                }
            }
        } content: {
            LoadableView(state: status, skeletonRows: 2, retry: load) { st in
                if st.configured { configured(st) } else { setUp(st) }
            }
        }
    }

    private func setUp(_ st: SetGitHubStatus) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                SetDot(tone: Theme.fgSubtle)
                Text("\(Text("No GitHub App yet").fontWeight(.medium).foregroundStyle(Theme.fg)) · public repositories only")
                    .font(.ui.body).foregroundStyle(Theme.fgMuted)
            }
            Button {
                dashboard = SetDashboardOnly(title: "Create GitHub App", pane: "github",
                                             message: "GitHub makes the app from a form your browser sends it. Continue in the dashboard.")
            } label: {
                Label { Text("Create GitHub App") } icon: { SetMark(name: "logo-github", size: 18, tone: Theme.accentFg) }
            }
            .buttonStyle(PrimaryButtonStyle())
            if !st.webhooks {
                Label("\(st.publicUrl) is not reachable from the internet, so the app is made without webhooks: new commits are picked up within 30 seconds instead. Webhooks turn on when Servera runs on a public HTTPS domain.",
                      systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.ui.caption).foregroundStyle(Theme.fgMuted)
            }
        }
    }

    private func configured(_ st: SetGitHubStatus) -> some View {
        let installations = st.installations ?? []
        return VStack(alignment: .leading, spacing: 16) {
            if let app = st.app {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        SetMark(name: "logo-github", size: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(app.name).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                            HStack(spacing: 5) {
                                Text("Owned by").foregroundStyle(Theme.fgMuted)
                                SetGitHubAvatar(login: app.owner, size: 16)
                                Text(app.owner).foregroundStyle(Theme.fg)
                            }
                            .font(.ui.caption)
                        }
                        Spacer(minLength: 8)
                        Group {
                            #if os(macOS)
                            // GitHubSection.tsx: the state, App settings and Disconnect on the app's line.
                            HStack(spacing: 14) {
                                SetStateLabel(text: st.webhooks ? "Deploys on push" : "Checks every 30 s",
                                              tone: st.error == nil ? Theme.success : Theme.danger)
                                Button { open(app.htmlUrl) } label: {
                                    HStack(spacing: 4) {
                                        Text("App settings")
                                        DSIcon(.externalLink, size: 12)
                                    }
                                    .ds(DS.Text.caption, .medium, leading: .none)
                                    .foregroundStyle(DS.fgMuted)
                                }
                                .buttonStyle(.plain)
                                DSButton("Disconnect", variant: .ghost, size: .sm) { disconnecting = true }
                            }
                            #else
                            SetMoreMenu(label: "More for the GitHub App") {
                                Button("App Settings on GitHub", systemImage: "arrow.up.right") { open(app.htmlUrl) }
                                Divider()
                                Button("Disconnect…", systemImage: "xmark.circle", role: .destructive) { disconnecting = true }
                            }
                            #endif
                        }
                        .confirmationDialog("Disconnect the GitHub App?", isPresented: $disconnecting, titleVisibility: .visible) {
                            Button("Disconnect", role: .destructive) { Task { await disconnect() } }
                        } message: {
                            Text("Servera forgets the app's credentials. Private repositories can no longer be built until you connect an app again. The app itself stays on GitHub; delete it there if you no longer need it.")
                        }
                    }
                    #if os(iOS)
                    SetStateLabel(text: st.webhooks ? "Deploys on push" : "Checks every 30 s", tone: st.error == nil ? Theme.success : Theme.danger)
                    .padding(.leading, 40)
                    #endif
                }
            }
            if let error = st.error { Text(error).font(.ui.caption).foregroundStyle(Theme.danger) }
            if installations.contains(where: { !($0.missingPermissions ?? []).isEmpty }), let app = st.app {
                // An app made by an older release lacks Checks and Deployments (ADR 0064).
                #if os(macOS)
                HStack(spacing: 12) {
                    Text("\(Text("GitHub can show more of each deployment.").fontWeight(.medium).foregroundStyle(DS.fg)) Allow Checks and Deployments on the app, then accept them for each account.")
                        .ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    DSButton("Update Permissions", size: .sm, icon: .externalLink) { open(app.permissionsUrl) }.fixedSize()
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(DS.warningSoft, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                #else
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(Text("GitHub can show more of each deployment.").fontWeight(.medium).foregroundStyle(Theme.fg)) Allow Checks and Deployments on the app, then accept them for each account.")
                        .font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    SmallButton(title: "Update Permissions", systemImage: "arrow.up.right") { open(app.permissionsUrl) }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.warning.opacity(0.12), in: .rect(cornerRadius: Theme.control))
                #endif
            }
            if installations.isEmpty {
                Text("Not installed on any account yet: install it to give Servera access to repositories.")
                    .font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Installed on").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                    CardList {
                        ForEach(installations) { installationRow($0) }
                    }
                }
            }
        }
    }

    #if os(macOS)
    /// GitHubSection.tsx's installation: what still waits in the warning colour, and Configure and
    /// the account on GitHub as two icon buttons.
    private func installationRow(_ i: SetGitHubStatus.Installation) -> some View {
        let org = i.accountType == "Organization"
        let base = "\(org ? "Organization" : "Personal account") · \(i.repositorySelection == "all" ? "all repositories" : "selected repositories")"
        let waiting = (!(i.missingPermissions ?? []).isEmpty ? " · permissions to accept" : "") + (i.approved ? "" : " · installed by itself")
        return HStack(spacing: 14) {
            SetGitHubAvatar(login: i.account, organization: org, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(i.account).ds(DS.Text.body, .medium).foregroundStyle(DS.fg).lineLimit(1)
                Text("\(base)\(Text(waiting).foregroundStyle(DS.warning))").ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
            }
            Spacer(minLength: 8)
            if !i.approved {
                DSButton("Approve", size: .sm) { Task { await approve(i.account) } }.disabled(busy == i.account)
            }
            DSIconButton(.settings2, label: "Configure \(i.account)'s installation on GitHub", size: .sm, iconSize: 16) { open(i.htmlUrl) }
            DSIconButton(.externalLink, label: "\(i.account) on GitHub", size: .sm, iconSize: 16) { open("https://github.com/\(i.account)") }
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, 12)
    }
    #else
    private func installationRow(_ i: SetGitHubStatus.Installation) -> some View {
        let org = i.accountType == "Organization"
        var detail = "\(org ? "Organization" : "Personal account") · \(i.repositorySelection == "all" ? "all repositories" : "selected repositories")"
        if !(i.missingPermissions ?? []).isEmpty { detail += " · permissions to accept" }
        if !i.approved { detail += " · installed by itself" }
        return SetItemRow(title: i.account, detail: detail) {
            SetGitHubAvatar(login: i.account, organization: org, size: 32)
        } trailing: {
            if !i.approved {
                SmallButton(title: "Approve", busy: busy == i.account) { Task { await approve(i.account) } }
            }
            SetMoreMenu(label: "More for \(i.account)") {
                Button("Choose Repositories on GitHub", systemImage: "slider.horizontal.3") { open(i.htmlUrl) }
                Button("\(i.account) on GitHub", systemImage: "arrow.up.right") { open("https://github.com/\(i.account)") }
            }
        }
    }
    #endif

    // MARK: Other Git servers

    private var servers: some View {
        let list = connections ?? []
        return SetSection(title: "Other Git servers", count: list.isEmpty ? nil : list.count,
                          info: "GitLab, Gitea and Forgejo, reached with an access token: private repositories, deploys on every push and commit statuses, as with GitHub.") {
            SmallButton(title: "Add Git Server") { adding = true }
        } content: {
            if let connectionsError {
                LoadableView(state: Loadable<Int>.failed(connectionsError), retry: load) { _ in EmptyView() }
            } else if connections == nil {
                OldSkeletonRows(rows: 1)
            } else {
                CardList {
                    if list.isEmpty { OldEmptyRow(text: "None yet.") }
                    ForEach(list) { c in
                        SetItemRow(title: c.name, detail: "\(SetGit.providerName(c.flavor ?? c.kind)) · as \(c.account)\(c.insecure ? " · plain HTTP, on your network" : "")") {
                            SetMark(name: SetGit.mark(c.flavor ?? c.kind), size: 22)
                        } trailing: {
                            SetStateLabel(text: c.hookError == nil ? "Deploys on push" : "Checks every 30 s",
                                          tone: c.hookError == nil ? Theme.success : Theme.warning)
                            SetMoreMenu(label: "More for \(c.name)") {
                                if let hook = c.hookError {
                                    Text("No webhook: \(hook). Give the token write access to deploy at once on every push.")
                                }
                                Button("Remove", systemImage: "trash", role: .destructive) { removing = c }
                            }
                        }
                        .setConfirm($removing, id: c.id, title: "Remove \(c.name)?", action: "Remove",
                                    message: "Servera removes the webhooks it made there. Services building its private repositories cannot build again until a connection reaches them; what runs keeps running.") {
                            Task { await remove(c) }
                        }
                    }
                }
            }
        }
    }

    // MARK: Workspaces × accounts

    @ViewBuilder
    private func access(_ st: SetGitHubStatus) -> some View {
        let accounts = SetGit.accounts(st, connections ?? [])
        if !accounts.isEmpty, let workspaces = st.workspaces, !workspaces.isEmpty {
            SetSection("Workspaces",
                       info: "Whose private repositories each workspace's members can list, build and deploy on every push. Public repositories work in every workspace. A \(setPress) saves.") {
                #if os(macOS)
                macAccessGrid(workspaces, accounts)
                #else
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(workspaces) { w in
                        VStack(alignment: .leading, spacing: 6) {
                            if workspaces.count > 1 {
                                Text(w.name).font(.ui.footnote.weight(.semibold)).foregroundStyle(Theme.fgMuted).padding(.horizontal, 4)
                            }
                            CardList {
                                ForEach(accounts) { a in
                                    Toggle(isOn: Binding(get: { w.accounts.contains("*") || w.accounts.contains(a.id) },
                                                         set: { _ in Task { await toggle(w, a.id, accounts) } })) {
                                        HStack(spacing: 12) {
                                            SetGitAccountMark(account: a)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(a.label).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                                                Text(a.detail).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                                            }
                                        }
                                    }
                                    .tint(Theme.success)
                                    .disabled(busy == w.id.uuidString)
                                    .padding(.horizontal, KitInset.row)
                                    .padding(.vertical, 10)
                                    .accessibilityLabel("\(w.name) may use \(a.label)")
                                }
                            }
                        }
                    }
                }
                #endif
            }
        }
    }

    #if os(macOS)
    /// GitHubSection.tsx's table: a workspace per row, an account per column, a checkbox where they
    /// meet; a click saves.
    private func macAccessGrid(_ workspaces: [SetGitHubStatus.Workspace], _ accounts: [SetGit.Account]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                Text("Workspace").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
                    .padding(.horizontal, 12).padding(.bottom, 4)
                    .frame(width: 300, alignment: .leading)
                ForEach(accounts) { a in
                    HStack(spacing: 8) {
                        SetGitAccountMark(account: a)
                        Text(a.label).lineLimit(1)
                    }
                    .ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                    .padding(.horizontal, 12).padding(.bottom, 4)
                }
            }
            ForEach(workspaces) { w in
                GridRow {
                    Text(w.name).ds(DS.Text.body, .medium).foregroundStyle(DS.fg).lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 4)
                    ForEach(accounts) { a in
                        let on = w.accounts.contains("*") || w.accounts.contains(a.id)
                        Button { Task { await toggle(w, a.id, accounts) } } label: {
                            DSCheckboxMark(checked: on).frame(width: 36, height: 36).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(busy == w.id.uuidString)
                        .padding(.horizontal, 3).padding(.vertical, 4)
                        .accessibilityLabel("\(w.name) may use \(a.label)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
        .padding(.horizontal, -12)
    }
    #endif

    // MARK: Loading and actions

    private func open(_ address: String) {
        if let url = URL(string: address) { openURL(url) }
    }

    private func load() async {
        let client = session.client
        async let s: Result<SetGitHubStatus, Error> = setFetch(client, "/github")
        async let c: Result<[SetGitConnection], Error> = setFetch(client, "/git/connections")
        status = setApply(await s, to: status)
        switch await c {
        case .success(let list): connections = list; connectionsError = nil
        case .failure(let error): if connections == nil { connectionsError = error.localizedDescription }
        }
    }

    private func install() async {
        busy = "install"
        defer { busy = nil }
        do {
            struct Link: Decodable, Sendable { let url: String }
            let link: Link = try await session.client.call("POST", "/github/install", body: Empty())
            open(link.url)
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func approve(_ account: String) async {
        busy = account
        defer { busy = nil }
        do {
            struct Body: Encodable, Sendable { let account: String }
            try await session.client.send("POST", "/github/approve", body: Body(account: account))
            toast = Toast(text: "\(account) can be used by workspaces with every account")
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func disconnect() async {
        do {
            try await session.client.delete("/github")
            toast = Toast(text: "GitHub App disconnected from Servera")
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func remove(_ c: SetGitConnection) async {
        do {
            try await session.client.delete("/git/connections/\(c.id.uuidString)")
            toast = Toast(text: "\(c.name) removed")
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func toggle(_ w: SetGitHubStatus.Workspace, _ id: String, _ accounts: [SetGit.Account]) async {
        let current = w.accounts.contains("*") ? accounts.map(\.id) : w.accounts
        let list = current.contains(id) ? current.filter { $0 != id } : current + [id]
        busy = w.id.uuidString
        defer { busy = nil }
        do {
            struct Body: Encodable, Sendable { let accounts: [String] }
            try await session.client.send("PUT", "/workspaces/\(w.id.uuidString)/github", body: Body(accounts: list))
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// The accounts a workspace may use (lib/githubAccounts.ts): GitHub App installations, the static
/// token, and GitLab, Gitea or Forgejo connections.
enum SetGit {
    struct Account: Identifiable {
        let id: String
        let label: String
        let detail: String
        let org: Bool
        let provider: String?
    }

    static func accounts(_ st: SetGitHubStatus, _ connections: [SetGitConnection]) -> [Account] {
        (st.installations ?? []).map { i in
            let org = i.accountType == "Organization"
            return Account(id: i.account.lowercased(), label: i.account,
                           detail: "\(org ? "Organization" : "Personal account") · \(i.repositorySelection == "all" ? "all repositories" : "selected repositories")",
                           org: org, provider: nil)
        }
        + (st.staticToken == true ? [Account(id: "@token", label: "Access token", detail: "SERVERA_GITHUB_TOKEN on the server", org: false, provider: nil)] : [])
        + connections.map { c in
            Account(id: "\(c.kind):\(c.id.uuidString.lowercased())", label: c.name,
                    detail: "\(providerName(c.flavor ?? c.kind)) · as \(c.account)", org: false, provider: c.flavor ?? c.kind)
        }
    }

    static func providerName(_ provider: String) -> String {
        ["github": "GitHub", "gitlab": "GitLab", "gitea": "Gitea", "forgejo": "Forgejo"][provider] ?? "Git"
    }

    static func mark(_ provider: String) -> String {
        ["gitlab": "set-gitlab", "gitea": "set-gitea", "forgejo": "set-forgejo"][provider] ?? "logo-github"
    }
}

/// An account's mark: its GitHub avatar, a key for the static token, a server's own mark.
private struct SetGitAccountMark: View {
    let account: SetGit.Account

    var body: some View {
        if let provider = account.provider {
            SetMark(name: SetGit.mark(provider), size: 15)
                .frame(width: 28, height: 28)
                .background(Theme.surface3, in: .rect(cornerRadius: 8))
        } else if account.id == "@token" {
            SetMark(name: "key", size: 13, tone: Theme.fgMuted)
                .frame(width: 28, height: 28)
                .background(Theme.surface3, in: .circle)
        } else {
            SetGitHubAvatar(login: account.label, organization: account.org, size: 28)
        }
    }
}

/// Adding a GitLab, Gitea or Forgejo server: its address, an access token, and the workspaces that
/// may use it (all of them by default).
private struct SetAddGitServerSheet: View {
    let onDone: (SetGitConnection) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "gitlab"
    @State private var baseUrl = "https://gitlab.com"
    @State private var token = ""
    @State private var off: Set<UUID> = []
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        SetSheet(title: "Add Git Server", action: "Connect",
                 actionEnabled: !baseUrl.trimmingCharacters(in: .whitespaces).isEmpty && !token.trimmingCharacters(in: .whitespaces).isEmpty,
                 busy: busy, run: { Task { await connect() } }) {
            Text("Private repositories, deploys on every push and commit statuses, as with GitHub.")
                .font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            SetChoiceList(selection: Binding(get: { kind }, set: choose), options: [
                (value: "gitlab", title: "GitLab", detail: "gitlab.com, or your own GitLab."),
                (value: "gitea", title: "Gitea or Forgejo", detail: "Your own server, Codeberg included."),
            ])
            SetField(label: "Address", text: $baseUrl, placeholder: kind == "gitlab" ? "https://gitlab.com" : "https://git.example.com",
                     hint: baseUrl.lowercased().hasPrefix("http://") ? "Plain http:// works for a server on your own network only; the token travels unencrypted there." : nil,
                     keyboard: .URL)
            VStack(alignment: .leading, spacing: 6) {
                SetField(label: "Access token", text: $token, secure: true)
                Text(help.text).font(.ui.caption).foregroundStyle(Theme.fgSubtle).fixedSize(horizontal: false, vertical: true)
                if let url = help.url {
                    Link(destination: url) { Label("Create one", systemImage: "arrow.up.right").font(.ui.caption.weight(.medium)) }
                        .foregroundStyle(Theme.fg)
                }
            }
            if session.workspaces.count > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Workspaces that may use it").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                    CardList {
                        ForEach(session.workspaces) { w in
                            ToggleRow(label: w.name, isOn: Binding(get: { !off.contains(w.id) },
                                                                    set: { on in if on { off.remove(w.id) } else { off.insert(w.id) } }))
                        }
                    }
                }
            }
            if let failure { SetProblemNote(summary: failure) }
        }
        .presentationDetents([.large])
    }

    /// Where to make a token, and what it needs, on each kind of server.
    private var help: (url: URL?, text: String) {
        let base = baseUrl.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"/+$"#, with: "", options: .regularExpression)
        let valid = base.range(of: #"^https?://[^/\s]+"#, options: .regularExpression) != nil
        if kind == "gitlab" {
            return (valid ? URL(string: "\(base)/-/user_settings/personal_access_tokens?name=Servera&scopes=api,read_repository") : nil,
                    "A personal, group or project access token with the api and read_repository scopes.")
        }
        return (valid ? URL(string: "\(base)/user/settings/applications") : nil,
                "An access token with repository read and write, and user read. Write lets Servera add webhooks and commit statuses.")
    }

    private func choose(_ k: String) {
        kind = k
        // A known address follows the kind; one typed by hand stays.
        if k == "gitea", baseUrl == "https://gitlab.com" { baseUrl = "" }
        if k == "gitlab", baseUrl.isEmpty { baseUrl = "https://gitlab.com" }
    }

    private func connect() async {
        busy = true
        failure = nil
        defer { busy = false }
        do {
            struct Body: Encodable, Sendable { let kind: String; let baseUrl: String; let token: String; let workspaces: [UUID] }
            let made: SetGitConnection = try await session.client.call("POST", "/git/connections", body: Body(
                kind: kind, baseUrl: baseUrl.trimmingCharacters(in: .whitespaces), token: token.trimmingCharacters(in: .whitespaces),
                workspaces: session.workspaces.map(\.id).filter { !off.contains($0) }))
            await onDone(made)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
