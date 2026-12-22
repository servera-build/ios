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
        .returnPresses()
    }

    private func back() { step = .pick }

    private var pick: some View {
        DialogFrame(github == nil ? "Add a registry" : "Add a source") {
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
            DialogFrame(locked ? "Let other accounts use the app" : "Add a GitHub account",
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
                Button("Open the Dashboard") {
                    dismiss()
                    open(session.installation.dashboardURL.appending(path: "/settings/sources").absoluteString)
                }
                .modifier(MainDialogButton())
            }
        }
    }
}

/// The main button of a dialog that does no work itself, as its width asks.
struct MainDialogButton: ViewModifier {
    @Environment(\.fillsActions) private var fills
    func body(content: Content) -> some View { content.buttonStyle(.pill(.primary, fills ? .tall : .regular, fill: fills)).keyboardShortcut(.defaultAction) }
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

    private var base: String { address.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/\/+$/, with: "") }

    private var tokenHint: String {
        let page = kind == "gitlab" ? "/-/user_settings/personal_access_tokens?name=Servera&scopes=api,read_repository" : "/user/settings/applications"
        let make = base.contains(/^https?:\/\/[^\/\s()]+/) ? "[Create one](\(base)\(page))" : "Create one there"
        return "\(make) \(kind == "gitlab" ? "with the api and read_repository scopes" : "with repository read and write, and user read")."
    }

    var body: some View {
        DialogFrame("Connect \(title)") {
            VStack(alignment: .leading, spacing: 20) {
                HintField("Address", hint: base.lowercased().hasPrefix("http://") ? "Without HTTPS the token travels unprotected: only for a server on your own network." : nil) {
                    Field("Address", text: $address, prompt: kind == "forgejo" ? "https://codeberg.org" : kind == "gitea" ? "https://git.example.com" : "https://gitlab.com",
                          focusesFirst: kind != "gitlab").addressWords()
                }
                HintField("Access Token", hint: tokenHint) { Field("Access Token", text: $token, secure: true, focusesFirst: kind == "gitlab") }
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
                .disabled(base.isEmpty || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
        _typed = State(initialValue: second ? "" : host)
        _username = State(initialValue: registry?.username ?? "")
    }

    /// A second account on a registry is for one owner's images: that owner has to be named.
    private var other: SetRegistry? { registry == nil ? registries.first { $0.registry == host } : nil }

    /// As it is typed or pasted: "https://Ghcr.io/Acme/" is ghcr.io/acme.
    private var name: String {
        if let registry { return registry.registry }
        let plain = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacing(/^https?:\/\//, with: "").replacing(/\/+$/, with: "")
        // Just the owner, where the registry is known.
        return other == nil || plain.isEmpty || plain == host || plain.hasPrefix("\(host)/") ? plain : "\(host)/\(plain)"
    }

    /// Where a registry's sign-in comes from, for the ones whose way is known.
    private var signIn: (user: String, token: String, hint: String?) {
        switch name.split(separator: "/").first ?? "" {
        case "ghcr.io": ("GitHub Username", "Access Token", "[Create a classic one](https://github.com/settings/tokens/new?scopes=read:packages&description=Servera) with read:packages.")
        case "docker.io": ("Docker Hub Username", "Access Token", "[Create one](https://app.docker.com/settings/personal-access-tokens) with read-only access.")
        case "registry.gitlab.com":
            ("Username", "Deploy Token", "[Create one](https://docs.gitlab.com/user/project/deploy_tokens/) with read_registry. GitLab shows its username beside it.")
        default: ("Username", "Password or Token", nil)
        }
    }

    private var user: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool {
        !name.isEmpty && !(other != nil && name == host) && !user.isEmpty && (registry != nil || !password.isEmpty)
    }

    var body: some View {
        DialogFrame(registry.map { "Change the credentials for \(CodeSource.name(registry: $0.registry))" } ?? "Connect \(host.isEmpty ? "a registry" : title)", text: text) {
            VStack(alignment: .leading, spacing: 20) {
                if registry == nil, host.isEmpty || other != nil {
                    HintField("Registry", hint: registryHint) {
                        Field("Registry", text: $typed, prompt: other == nil ? "registry.example.com" : "\(host)/acme", focusesFirst: true).addressWords()
                    }
                }
                FormField(signIn.user) { Field(signIn.user, text: $username, focusesFirst: registry != nil || (!host.isEmpty && other == nil)).plainWords() }
                HintField(signIn.token, hint: registry == nil ? signIn.hint : ["Leave it empty to keep the saved one.", signIn.hint].compactMap(\.self).joined(separator: " ")) {
                    Field(signIn.token, text: $password, prompt: registry == nil ? "" : "Unchanged", secure: true)
                }
                if let problem { TroubleNote(problem.problem, error: problem.error ?? "The sign-in failed") }
            }
        } footer: {
            Button(back == nil ? "Cancel" : "Back") { if let back { back() } else { dismiss() } }.dialogButton()
            if problem?.problem != nil { WorkButton("Save Anyway") { await save(skipCheck: true) } }
            WorkButton(registry == nil ? "Connect" : "Save", .primary) { await save(skipCheck: false) }.disabled(!ready).keyboardShortcut(.defaultAction)
        }
        .onChange(of: [typed, username, password]) { problem = nil }
    }

    private var registryHint: String {
        if let other { return "\(other.username) signs in there already. Name the owner whose images this account is for." }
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
