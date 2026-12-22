import SwiftUI

/// One way to add where code or images come from: which it is, then only what that one needs. GitHub
/// is asked on GitHub's own pages, in the browser.
struct AddSourceDialog: View {
    /// What GitHub is to this installation; without it (not an administrator) only registries are asked.
    let github: SetGitHubStatus?
    /// Whose registries: they belong to a workspace. Without it, none can be added.
    let workspace: Session.Workspace?
    let registries: [SetRegistry]
    let manyWorkspaces: Bool
    /// Leaves for GitHub, to choose another account for the app there is.
    let install: () async throws -> Void
    let open: (String) -> Void
    let added: (String) async -> Void
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.pick
    @State private var leaving = false

    private enum Step: Equatable { case pick, github, server(String, String), registry(String, String) }

    private static let gits = [("gitlab", "GitLab"), ("gitea", "Gitea"), ("forgejo", "Forgejo")]
    private static let hosts = [("docker.io", "Docker Hub"), ("ghcr.io", "GitHub Container Registry"), ("registry.gitlab.com", "GitLab Container Registry"),
                                ("", "Another Registry")]

    var body: some View {
        Group {
            switch step {
            case .pick: pick
            case .github: gitHub
            case .server(let kind, let title):
                GitServerForm(kind: kind, title: title, back: back) { id in await added("git-\(id)") }
            case .registry(let host, let title):
                RegistryForm(host: host, title: title, registries: registries, text: manyWorkspaces ? "For the services of \(workspace?.name ?? "")." : nil, back: back) { id in
                    await added("registry-\(id)")
                }
            }
        }
        .transition(.opacity)
        .animation(.surface, value: step)
        .takesOnePress(step)
    }

    private func back() { step = .pick }

    private var pick: some View {
        DialogFrame(github == nil ? "Add Registry" : "Add Source") {
            VStack(alignment: .leading, spacing: 16) {
                if let github {
                    PickList(workspace == nil ? nil : "Repositories") {
                        PickLine(github.configured ? "Another GitHub Account" : "GitHub", working: leaving) {
                            if github.configured, !github.isPrivate { leave() } else { step = .github }
                        } mark: { BrandLogo("github") }
                        ForEach(Self.gits, id: \.0) { kind, title in
                            PickLine(title) { step = .server(kind, title) } mark: { BrandLogo(kind) }
                        }
                    }
                }
                if workspace != nil {
                    PickList(github == nil ? nil : "Container images") {
                        ForEach(Self.hosts, id: \.0) { host, title in
                            PickLine(title) { step = .registry(host, title) } mark: { BrandLogo(CodeSource.logo(registry: host)) }
                        }
                    }
                }
            }
            .padding(.bottom, -8)
        }
    }

    private func leave() {
        leaving = true
        Task {
            do { try await install() } catch { toasts.fail(error) }
            leaving = false
        }
    }

    // MARK: GitHub

    @ViewBuilder private var gitHub: some View {
        if let github, github.configured {
            let locked = github.isPrivate
            DialogFrame(locked ? "Let Other Accounts Use the App" : "Add GitHub Account",
                        text: locked ? "GitHub installs \(github.app?.name ?? "the app") on \(github.app?.owner ?? "its owner") only, while it is private. Choose Make public there, then come back."
                            : "The app is public now. GitHub asks which account, and which of its repositories Servera may read.") {
            } footer: {
                Button("Back", action: back).dialogButton()
                if locked {
                    Button("Open GitHub") { open(github.app?.advancedUrl ?? "https://github.com/settings/apps") }.modifier(MainDialogButton())
                } else {
                    WorkButton("Continue on GitHub", .primary, action: install)
                }
            }
        } else {
            // GitHub takes the new app as a form from a browser and sends that browser back to the
            // installation, which has to know who is there: the dashboard, not this app.
            DialogFrame("Connect GitHub", text: "GitHub makes an app of your own for Servera, then asks which repositories it may read. Your browser goes there from the dashboard: choose Add Source, then GitHub.") {
            } footer: {
                Button("Back", action: back).dialogButton()
                Button("Open Dashboard") {
                    dismiss()
                    open(session.installation.dashboardURL.appending(path: "/settings/sources").absoluteString)
                }
                .modifier(MainDialogButton())
            }
        }
    }
}

/// A GitLab, Gitea or Forgejo server, reached with an access token.
private struct GitServerForm: View {
    let kind: String
    let title: String
    let back: () -> Void
    let added: (String) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var address: String
    @State private var token = ""
    /// Every workspace by default, so someone alone never has a step to take.
    @State private var off: Set<UUID> = []
    @State private var failure: String?

    init(kind: String, title: String, back: @escaping () -> Void, added: @escaping (String) async -> Void) {
        self.kind = kind
        self.title = title
        self.back = back
        self.added = added
        _address = State(initialValue: kind == "gitlab" ? "https://gitlab.com" : "")
    }

    private var base: String { CodeSource.typed(server: address) }

    var body: some View {
        DialogFrame("Connect \(title)") {
            VStack(alignment: .leading, spacing: 20) {
                HintField("Address", hint: base.hasPrefix("http://") ? "Without HTTPS the token travels unprotected: only for a server on your own network." : nil, wants: base.isEmpty ? "Enter its address" : nil) {
                    Field("Address", text: $address, prompt: kind == "forgejo" ? "https://codeberg.org" : kind == "gitea" ? "https://git.example.com" : "https://gitlab.com",
                          focusesFirst: kind != "gitlab").addressWords()
                }
                HintField("Access token", hint: CodeSource.tokenHint(kind, at: base), wants: token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Paste the token" : nil) { Field("Access token", text: $token, secure: true, focusesFirst: kind == "gitlab") }
                if session.workspaces.count > 1 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Workspaces that may use it").type(.body, .medium).foregroundStyle(.fg)
                        PickList {
                            ForEach(session.workspaces) { w in TickLine(w.name, on: !off.contains(w.id)) { off.formSymmetricDifference([w.id]) } }
                        }
                    }
                }
                RedLine(failure)
            }
        } footer: {
            Button("Back", action: back).dialogButton()
            WorkButton("Connect", .primary) { await connect() }
                .keyboardShortcut(.defaultAction)
        }
    }

    private struct Request: Encodable, Sendable { let kind: String; let baseUrl: String; let token: String; let workspaces: [UUID] }

    private func connect() async {
        failure = nil
        do {
            let c: SetGitConnection = try await session.client.post("/git/connections", body: Request(
                kind: kind == "gitlab" ? "gitlab" : "gitea", baseUrl: base, token: token.trimmingCharacters(in: .whitespacesAndNewlines),
                workspaces: session.workspaces.map(\.id).filter { !off.contains($0) }))
            dismiss()
            await added(c.id)
        } catch { failure = error.localizedDescription }
    }
}

/// A new token for a server that is connected, since they expire: its webhooks and workspaces stay.
struct ReplaceToken: View {
    let server: SetGitConnection
    let saved: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var failure: String?

    private var typed: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DialogFrame("Replace Token for \(CodeSource.address(server.baseUrl).breaking)") {
            VStack(alignment: .leading, spacing: 20) {
                HintField("Access token", hint: CodeSource.tokenHint(server.flavor ?? server.kind, at: server.baseUrl.replacing(/\/+$/, with: "")), wants: typed.isEmpty ? "Paste the token" : nil) {
                    Field("Access token", text: $token, secure: true, focusesFirst: true)
                }
                RedLine(failure)
            }
            .onChange(of: token) { failure = nil }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Replace", .primary) { await replace() }.keyboardShortcut(.defaultAction)
        }
    }

    private func replace() async {
        failure = nil
        do {
            try await session.client.patch("/git/connections/\(server.id)", body: ["token": typed])
            dismiss()
            await saved()
        } catch let error as APIError where [404, 405].contains(error.status) {
            // An installation from before this could be done.
            failure = "This Servera cannot replace a token yet. Update it, or remove the server and add it again."
        } catch { failure = error.localizedDescription }
    }
}

/// The credentials for a registry's private images, new or changed. Saving signs in there first, so a
/// wrong token is found here and not on a deploy; Save Anyway keeps it for a registry that this
/// server cannot reach.
struct RegistryForm: View {
    /// The registry that was chosen; empty for one that is typed.
    let host: String
    var title = ""
    /// The credentials being changed.
    var registry: SetRegistry?
    let registries: [SetRegistry]
    let text: String?
    let back: (() -> Void)?
    let saved: (String) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var typed: String
    @State private var username: String
    @State private var password = ""
    @State private var problem: SetSavedRegistry?

    init(host: String, title: String = "", registry: SetRegistry? = nil, registries: [SetRegistry], text: String?, back: (() -> Void)?,
         saved: @escaping (String) async -> Void) {
        self.host = host
        self.title = title
        self.registry = registry
        self.registries = registries
        self.text = text
        self.back = back
        self.saved = saved
        // A second account there asks for its owner.
        let second = registry == nil && registries.contains { $0.registry == host }
        _typed = State(initialValue: second ? "\(host)/" : host)
        _username = State(initialValue: registry?.username ?? "")
    }

    /// A second account on a registry is for one owner's images: that owner has to be named.
    private var other: SetRegistry? { registry == nil ? registries.first { $0.registry == host } : nil }

    /// As it is typed or pasted: "https://Ghcr.io/Acme/" is ghcr.io/acme.
    private var name: String {
        if let registry { return registry.registry }
        let plain = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacing(/^https?:\/\//, with: "").replacing(/\/+$/, with: "")
        // Just the owner, typed over the registry that stood there.
        return other == nil || plain.isEmpty || plain == host || plain.hasPrefix("\(host)/") ? plain : "\(host)/\(plain)"
    }

    /// Where a registry's sign-in comes from, for the ones whose way is known.
    private var signIn: (user: String, token: String, hint: String?) {
        switch name.split(separator: "/").first ?? "" {
        case "ghcr.io": ("GitHub username", "Access token", "[Create a classic one](https://github.com/settings/tokens/new?scopes=read:packages&description=Servera) with read:packages.")
        case "docker.io": ("Docker Hub username", "Access token", "[Create one](https://app.docker.com/settings/personal-access-tokens) with read-only access.")
        case "registry.gitlab.com":
            ("Username", "Deploy token", "[Create one](https://docs.gitlab.com/user/project/deploy_tokens/) with read_registry. GitLab shows its username beside it.")
        default: ("Username", "Password or token", nil)
        }
    }

    private var user: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DialogFrame(registry.map { "Change Credentials for \(CodeSource.name(registry: $0.registry))" } ?? "Connect \(host.isEmpty ? "Registry" : title)", text: text) {
            VStack(alignment: .leading, spacing: 20) {
                if registry == nil, host.isEmpty || other != nil {
                    HintField("Registry", hint: registryHint, wants: name.isEmpty ? "Enter a registry" : other != nil && name == host ? "Add the owner after the slash" : nil) {
                        Field("Registry", text: $typed, prompt: "registry.example.com", focusesFirst: true).addressWords()
                    }
                }
                FormField(signIn.user, wants: user.isEmpty ? "Enter the username" : nil) { Field(signIn.user, text: $username, focusesFirst: registry != nil || (!host.isEmpty && other == nil)).plainWords() }
                HintField(signIn.token, hint: signIn.hint, wants: registry == nil && password.isEmpty ? "Paste the token" : nil) {
                    Field(signIn.token, text: $password, prompt: registry == nil ? "" : "Unchanged", secure: true)
                }
                if let problem { TroubleNote(problem.problem, error: problem.error ?? "The sign-in failed") }
            }
        } footer: {
            Button(back == nil ? "Cancel" : "Back") { if let back { back() } else { dismiss() } }.dialogButton(leaves: back == nil)
            if problem?.problem != nil { WorkButton("Save Anyway") { await save(skipCheck: true) } }
            WorkButton(registry == nil ? "Connect" : "Save", .primary) { await save(skipCheck: false) }.keyboardShortcut(.defaultAction)
        }
        .onChange(of: [typed, username, password]) { problem = nil }
    }

    private var registryHint: String {
        if let other { return "\(other.username) signs in there already. Add the owner this account is for, as in \(host)/acme." }
        return name.contains("/") ? "Used for images under \(name) only." : "Add an owner, as in registry.example.com/acme, for its images only."
    }

    private struct Request: Encodable, Sendable { let registry: String?; let username: String; let password: String; let skipCheck: Bool }

    private func save(skipCheck: Bool) async {
        // Nothing changed: nothing to sign in with again.
        if let registry, user == registry.username, password.isEmpty { return dismiss() }
        problem = nil
        let base = "/workspaces/\(session.workspace?.id.uuidString ?? "")/registries"
        do {
            let answer: SetSavedRegistry = if let registry {
                try await session.client.call("PATCH", "\(base)/\(registry.id)", body: Request(registry: nil, username: user, password: password, skipCheck: skipCheck))
            } else {
                try await session.client.post(base, body: Request(registry: name, username: user, password: password, skipCheck: skipCheck))
            }
            guard let new = answer.registry else { return withAnimation(.surface) { problem = answer } }
            dismiss()
            await saved(new.id)
        } catch { withAnimation(.surface) { problem = SetSavedRegistry(registry: nil, error: error.localizedDescription, problem: nil) } }
    }
}
