import SwiftUI

/// The accounts that code and images come from, in one list: GitHub (ADR 0042), other Git servers
/// (ADR 0044) and container registries (ADR 0050). GitHub and the Git servers are the installation's,
/// for its administrators; the registries belong to the workspace in view.
struct SourcesPane: View {
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var github: SetGitHubStatus?
    @State private var servers: [SetGitConnection]?
    @State private var registries: [SetRegistry]?
    @State private var failures: [Part: String] = [:]
    @State private var asked = false

    @State private var adding = false
    @State private var changing: SetRegistry?
    @State private var sharing: CodeSource?
    @State private var renewing: SetGitConnection?
    @State private var removing: CodeSource?
    @State private var disconnecting = false
    @State private var all = false
    @State private var fresh: String?
    /// GitHub's accounts from before the browser was opened there: the one that is new lights up.
    @State private var known: Set<Int64>?

    private enum Part: String, CaseIterable { case github = "GitHub", servers = "Git servers", registries = "Container registries" }
    private static let first = 12
    private struct Reader: Equatable { let workspace: UUID?, admin: Bool }

    private var seesImages: Bool { session.workspace != nil && session.role != "viewer" }
    private var canAdd: Bool { session.isAdmin || session.isWorkspaceAdmin }
    private var sources: [CodeSource] { CodeSource.all(github, servers ?? [], registries ?? []) }

    var body: some View {
        let list = sources
        let shown = all || list.count <= Self.first + 2 ? list : Array(list.prefix(Self.first))
        Group {
            if asked {
                Pane {
                    ForEach(shown) { source in
                        SourceRow(source: source, app: github?.app, manages: session.isWorkspaceAdmin, install: install, approve: approve,
                                  share: mayShare(source) ? { sharing = source } : nil,
                                  change: { changing = $0 }, renew: { renewing = $0 }, remove: { removing = source }, disconnect: { disconnecting = true }, open: open)
                            .background { Rectangle().fill(.surface3).opacity(fresh == source.id ? 1 : 0) }
                    }
                    ForEach(Part.allCases.filter { failures[$0] != nil }, id: \.self) { part in
                        Row(part.rawValue, lead: BrandLogo(part == .github ? "github" : part == .servers ? "git" : "registry"), note: failures[part], tone: .danger) {
                            WorkButton("Try Again", .secondary, .small) { await load() }
                        }
                    }
                    if shown.count < list.count { ActionRow("Show \(list.count - shown.count) More", icon: .chevronDown) { withAnimation(.panel) { all = true } } }
                    if canAdd {
                        ActionRow(session.isAdmin ? "Add Source" : "Add Registry", icon: .plus) { adding = true }
                    } else if list.isEmpty, failures.isEmpty {
                        EmptyRow("Only public images") {}
                    }
                }
            } else if session.user == nil {
                UnknownPerson()
            } else {
                SkeletonRows(3, marks: true)
            }
        }
        .animation(.panel, value: list.map(\.id))
        .task(id: Reader(workspace: session.workspace?.id, admin: session.isAdmin)) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        // Back from GitHub in the browser.
        .onChange(of: phase) { if phase == .active, asked { Task { await load() } } }
        .readsAgain(load)
        .dialog(isPresented: $adding) {
            AddSourceDialog(github: session.isAdmin ? github : nil, workspace: session.isWorkspaceAdmin ? session.workspace : nil, registries: registries ?? [],
                            manyWorkspaces: session.workspaces.count > 1, install: install, open: open) { id in
                await load()
                lightUp(id)
            }
        }
        .dialog(item: $changing) { registry in
            RegistryForm(host: registry.registry, registry: registry, registries: registries ?? [], text: nil, back: nil) { id in
                await load()
                lightUp("registry-\(id)")
            }
        }
        .dialog(item: $renewing) { server in
            ReplaceToken(server: server) {
                await load()
                lightUp("git-\(server.id)")
            }
        }
        .dialog(item: $sharing) { source in
            WorkspacesDialog(source: source, workspaces: github?.workspaces ?? [], every: sources.compactMap(\.account), saved: load)
        }
        .dialog(item: $removing, size: .small) { source in RemoveSource(source: source) { removing = nil; await load() } }
        .dialog(isPresented: $disconnecting, size: .small) { disconnect }
    }

    private var disconnect: some View {
        let names = (github?.installations ?? []).map(\.account)
        let with = names.isEmpty ? "" : ", and \(names.count > 3 ? Format.plural(names.count, "account") : listed(names)) with it"
        return QuestionFrame("Disconnect GitHub?",
                             text: "Servera forgets its app\(with). Private repositories cannot be built until you connect GitHub again; what runs keeps running. The app stays on GitHub: delete it there if you no longer need it.",
                             action: "Disconnect") {
            try await session.client.delete("/github")
            disconnecting = false
            await load()
        }
    }

    // MARK: Reading

    private func load() async {
        // Who is here is not known yet.
        guard session.isAdmin || seesImages else { return }
        async let a: Void = read(.github, if: session.isAdmin) { github = try await session.client.get("/github") }
        async let b: Void = read(.servers, if: session.isAdmin) { servers = try await session.client.get("/git/connections") }
        async let c: Void = read(.registries, if: seesImages) {
            let answer: SetRegistries = try await session.client.get("/workspaces/\(session.workspace?.id.uuidString ?? "")/registries")
            registries = answer.registries
        }
        _ = await (a, b, c)
        guard !Task.isCancelled else { return }
        asked = true
        if let known, let new = github?.installations?.first(where: { !known.contains($0.id) }) {
            self.known = nil
            lightUp("github-\(new.id)")
        }
    }

    private func read(_ part: Part, if may: Bool, _ work: () async throws -> Void) async {
        guard may else { return }
        do {
            try await work()
            failures[part] = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { if !has(part) { failures[part] = Unread.why(error) } }
    }

    /// What was read before stays, without a word about an answer that did not come.
    private func has(_ part: Part) -> Bool {
        switch part {
        case .github: github != nil
        case .servers: servers != nil
        case .registries: registries != nil
        }
    }

    private func lightUp(_ id: String) {
        all = true
        withAnimation(.surface) { fresh = id }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.easeOut(duration: 0.8)) { fresh = nil }
        }
    }

    /// With one workspace there is nothing to choose, unless it may not use the account.
    private func mayShare(_ source: CodeSource) -> Bool {
        let all = github?.workspaces ?? []
        return all.count > 1 || all.contains { w in source.account.map { !CodeSource.mayUse(w.accounts, $0) } ?? false }
    }

    // MARK: On GitHub

    private func open(_ address: String) { if let url = URL(string: address) { openURL(url) } }

    /// Leaves for GitHub, to choose an account and its repositories for the app there is.
    private func install() async throws {
        struct Link: Decodable, Sendable { let url: String }
        // The workspace it is connected from uses it.
        let link: Link = try await session.client.call("POST", "/github/install", body: session.workspace.map { ["workspace": $0.id.uuidString] } ?? [:])
        known = Set((github?.installations ?? []).map(\.id))
        adding = false
        open(link.url)
    }

    private func approve(_ account: String) async throws {
        try await session.client.send("POST", "/github/approve", body: ["account": account])
        await load()
    }
}

/// One account: its logo and name, where it is, and a line only when something is wrong with it.
private struct SourceRow: View {
    let source: CodeSource
    let app: SetGitHubStatus.App?
    let manages: Bool
    let install: () async throws -> Void
    let approve: (String) async throws -> Void
    /// Set when there is more than one workspace to tell apart.
    let share: (() -> Void)?
    let change: (SetRegistry) -> Void
    let renew: (SetGitConnection) -> Void
    let remove: () -> Void
    let disconnect: () -> Void
    let open: (String) -> Void
    @Environment(\.isWide) private var wide

    var body: some View {
        HStack(spacing: 16) {
            BrandLogo(source.logo)
            VStack(alignment: .leading, spacing: 2) {
                NameLine(source.name) { if action == nil { Text(source.place.breaking) } }
                if let trouble = source.trouble { Text(trouble.text).type(.caption).foregroundStyle(trouble.tone.ink) }
                if !wide, let action { action.padding(.top, 4) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if wide, let action { action }
            if hasMenu { RowMenu("More for \(source.name)") { menu } }
        }
        .padding(.leading, 20)
        .padding(.trailing, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
    }

    /// The one thing it waits for.
    private var action: AnyView? {
        switch source.of {
        case .app where source.trouble?.tone != .danger: AnyView(WorkButton("Install", .secondary, .small, action: install))
        case .installation(let i) where !i.approved: AnyView(WorkButton("Approve", .secondary, .small) { try await approve(i.account) })
        case .installation(let i) where i.missingPermissions?.isEmpty == false:
            AnyView(Button("Allow on GitHub") { if let app { open(app.permissionsUrl) } }.buttonStyle(.pill(.secondary, .small)))
        default: nil
        }
    }

    private var hasMenu: Bool {
        switch source.of {
        case .registry: manages
        case .token: share != nil
        default: true
        }
    }

    @ViewBuilder private var menu: some View {
        switch source.of {
        case .installation(let i):
            Button("Choose Repositories") { open(i.htmlUrl) }
            shareButton
            Button("Open on GitHub") { open("https://github.com/\(i.account)") }
            Divider()
            appMenu
        case .app: appMenu
        case .token: shareButton
        case .server(let c):
            Button("Replace Token…") { renew(c) }
            shareButton
            let host = CodeSource.address(c.baseUrl).replacing(/^http:\/\//, with: "")
            Button("Open \(host)") { open(c.baseUrl) }
            Divider()
            Button("Remove…", role: .destructive, action: remove)
        case .registry(let r):
            Button("Change Credentials…") { change(r) }
            Divider()
            Button("Remove…", role: .destructive, action: remove)
        }
    }

    @ViewBuilder private var shareButton: some View { if let share { Button("Workspaces…", action: share) } }

    /// The app stands behind each of its accounts.
    @ViewBuilder private var appMenu: some View {
        if let app { Button("App Settings on GitHub") { open(app.htmlUrl) } }
        Button("Disconnect GitHub…", role: .destructive, action: disconnect)
    }
}

/// The question before a Git server or a registry goes.
private struct RemoveSource: View {
    let source: CodeSource
    let removed: () async -> Void
    @Environment(Session.self) private var session

    var body: some View {
        switch source.of {
        case .server(let c):
            QuestionFrame("Remove \(c.account) on \(CodeSource.address(c.baseUrl))?",
                          text: "Servera deletes its webhooks there. Services from its private repositories cannot be built until you add it again; what runs keeps running.",
                          action: "Remove") {
                try await session.client.delete("/git/connections/\(c.id)")
                await removed()
            }
        case .registry(let r):
            QuestionFrame("Remove \(r.username) on \(CodeSource.name(registry: r.registry))?",
                          text: r.usedBy == 0 ? "No service uses it now."
                              : "\(Format.plural(r.usedBy, "service pulls its image", "services pull their images")) with it. \(r.usedBy == 1 ? "It keeps" : "They keep") running, but a deploy or a move to another server fails.",
                          action: "Remove") {
                try await session.client.delete("/workspaces/\(session.workspace?.id.uuidString ?? "")/registries/\(r.id)")
                await removed()
            }
        default: EmptyView()
        }
    }
}

/// Which workspaces may use an account's private repositories.
private struct WorkspacesDialog: View {
    let source: CodeSource
    let workspaces: [SetGitHubStatus.Workspace]
    /// Every account there is: a workspace that may use all of them keeps the others.
    let every: [String]
    let saved: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var on: Set<UUID>
    @State private var failure: String?

    init(source: CodeSource, workspaces: [SetGitHubStatus.Workspace], every: [String], saved: @escaping () async -> Void) {
        self.source = source
        self.workspaces = workspaces
        self.every = every
        self.saved = saved
        _on = State(initialValue: Set(workspaces.filter { CodeSource.mayUse($0.accounts, source.account ?? "") }.map(\.id)))
    }

    private var name: String { if case .server = source.of { source.place } else { source.name } }

    var body: some View {
        DialogFrame("Workspaces for \(name)", text: "Its private repositories can be deployed in the workspaces you choose.") {
            VStack(alignment: .leading, spacing: 16) {
                PickList {
                    ForEach(workspaces) { w in TickLine(w.name, on: on.contains(w.id)) { on.formSymmetricDifference([w.id]) } }
                }
                RedLine(failure)
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Save", .primary) { await save() }.keyboardShortcut(.defaultAction)
        }
    }

    private func save() async {
        failure = nil
        let account = source.account ?? ""
        let changed = workspaces.filter { on.contains($0.id) != CodeSource.mayUse($0.accounts, account) }
        guard !changed.isEmpty else { return dismiss() }
        do {
            for w in changed {
                try await session.client.send("PUT", "/workspaces/\(w.id.uuidString)/github",
                                              body: ["accounts": CodeSource.accounts(w.accounts, of: every, account, on: on.contains(w.id))])
            }
            dismiss()
        } catch { failure = error.said }
        await saved()
    }
}
