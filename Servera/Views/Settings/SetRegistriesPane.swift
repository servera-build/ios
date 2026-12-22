import SwiftUI

/// Settings → Workspace → Registries (RegistriesSection.tsx): credentials for private container
/// images. Members see what is set up; owners and admins change it.
struct SetRegistriesPane: View {
    let workspace: Session.Workspace
    @Environment(Session.self) private var session
    @State private var state: Loadable<[SetRegistry]> = .loading
    @State private var editing: SetRegistryEdit?
    @State private var removing: SetRegistry?
    @State private var fresh: UUID?
    @State private var toast: Toast?

    private var canManage: Bool { workspace.role == "owner" || workspace.role == "admin" }
    private var path: String { "/workspaces/\(workspace.id.uuidString)/registries" }

    var body: some View {
        SetPaneBody(pane: .registries) {
            LoadableView(state: state, skeletonRows: 2, retry: load) { registries in
                SetSection(title: "Credentials", count: registries.isEmpty ? nil : registries.count,
                           info: "An image is pulled with the credentials whose registry its name starts with; the longest match wins, so ghcr.io/acme comes before ghcr.io. Public images need none. Tokens are stored encrypted and never shown again.") {
                    if canManage { SmallButton(title: "Add Registry", primary: true) { editing = SetRegistryEdit(registry: nil) } }
                } content: {
                    CardList {
                        if registries.isEmpty {
                            OldEmptyRow(text: "No private registries. Images from public ones pull as they are.")
                        }
                        ForEach(registries) { r in row(r) }
                    }
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $editing) { edit in
            SetRegistrySheet(workspace: workspace, registry: edit.registry) { saved in
                fresh = saved.id
                await load()
            }
        }
        .toast($toast)
    }

    private func row(_ r: SetRegistry) -> some View {
        let use = r.usedBy == 0 ? "no service uses it yet" : r.usedBy == 1 ? "pulls 1 service’s image" : "pulls \(r.usedBy) services’ images"
        return SetItemRow(title: r.registry, detail: "as \(r.username) · \(use)", mono: true) {
            SetRegistryMark(registry: r.registry)
        } trailing: {
            if canManage {
                SetMoreMenu(label: "More for \(r.registry)") { menu(r) }
            }
        }
        .background(fresh == r.id ? Theme.success.opacity(0.08) : .clear)
        .contextMenu { if canManage { menu(r) } }
        .setConfirm($removing, id: r.id, title: "Remove the credentials for \(r.registry)?", action: "Remove",
                    message: r.usedBy > 0
                        ? "\(r.usedBy == 1 ? "The service" : "The \(r.usedBy) services") that use them keep running, but cannot pull their image again: on the next deploy, or a move to another server."
                        : "No service uses them now.") {
            Task { await remove(r) }
        }
        .task(id: fresh) {
            guard fresh == r.id else { return }
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation { fresh = nil }
        }
    }

    @ViewBuilder
    private func menu(_ r: SetRegistry) -> some View {
        Button("Change Credentials", systemImage: "pencil") { editing = SetRegistryEdit(registry: r) }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) { removing = r }
    }

    private func load() async {
        do {
            let page: SetRegistries = try await session.client.get(path)
            state = .loaded(page.registries)
        } catch is CancellationError {
        } catch {
            if state.value == nil { state = .failed(error.localizedDescription) }
        }
    }

    private func remove(_ r: SetRegistry) async {
        do {
            try await session.client.delete("\(path)/\(r.id.uuidString)")
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// The sheet's subject: a new set (nil) or one to change.
struct SetRegistryEdit: Identifiable {
    let id = UUID()
    let registry: SetRegistry?
}

/// A registry's mark: GitHub, Docker Hub and GitLab by their own; a package for the rest.
struct SetRegistryMark: View {
    let registry: String

    var body: some View {
        switch registry.split(separator: "/").first.map(String.init) ?? "" {
        case "ghcr.io": SetMark(name: "logo-github")
        case "registry.gitlab.com": SetMark(name: "set-gitlab")
        case "docker.io": Image("logo-docker").resizable().scaledToFit().frame(width: 20, height: 20).accessibilityHidden(true)
        default: SetMark(name: "shippingbox", tone: Theme.fgMuted)
        }
    }
}

/// Numbered steps with links in them, as the dashboard's Steps: where a token or URL comes from.
struct SetSteps: View {
    let steps: [String]

    var body: some View {
        #if os(macOS)
        // The dashboard's <ol>: "1." markers, body text in the muted colour, what to click in the
        // text colour (not bold), links underlined.
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(index + 1).").monospacedDigit()
                    Text(Self.styled(step)).fixedSize(horizontal: false, vertical: true)
                }
                .ds(DS.Text.body)
                .foregroundStyle(DS.fgMuted)
                .tint(DS.fg)
            }
        }
        #else
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle).monospacedDigit()
                    Text(LocalizedStringKey(step)).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).tint(Theme.fg)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        #endif
    }

    #if os(macOS)
    private static func styled(_ step: String) -> AttributedString {
        var text = (try? AttributedString(markdown: step)) ?? AttributedString(step)
        for run in text.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.stronglyEmphasized) {
                text[run.range].inlinePresentationIntent = nil
                text[run.range].foregroundColor = DS.fg
            }
            if run.link != nil {
                text[run.range].underlineStyle = .single
                text[run.range].foregroundColor = DS.fg
            }
        }
        return text
    }
    #endif
}

/// Adding or changing a set of credentials. Saving signs in to the registry first, so a wrong token
/// is caught here; Save Anyway keeps it regardless (a registry the control plane may not reach).
private struct SetRegistrySheet: View {
    let workspace: Session.Workspace
    let registry: SetRegistry?
    let onSaved: (SetRegistry) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Kind?
    @State private var host: String
    @State private var username: String
    @State private var password = ""
    @State private var problem: (summary: String, fix: String?, raw: String)?
    @State private var busy = false

    enum Kind: String, CaseIterable, Identifiable {
        case ghcr, dockerhub, gitlab, other
        var id: String { rawValue }
        var label: String { ["GitHub", "Docker Hub", "GitLab", "Other"][Self.allCases.firstIndex(of: self)!] }
        var host: String { ["ghcr.io", "docker.io", "registry.gitlab.com", ""][Self.allCases.firstIndex(of: self)!] }
        var note: String { self == .other ? "Any other registry" : host }
    }

    init(workspace: Session.Workspace, registry: SetRegistry?, onSaved: @escaping (SetRegistry) async -> Void) {
        self.workspace = workspace
        self.registry = registry
        self.onSaved = onSaved
        _kind = State(initialValue: registry == nil ? nil : .other)
        _host = State(initialValue: registry?.registry ?? "")
        _username = State(initialValue: registry?.username ?? "")
    }

    /// What the typed registry covers: a whole host, or a namespace in it.
    private var typed: String {
        host.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"/+$"#, with: "", options: .regularExpression)
    }
    private var base: String { typed.split(separator: "/").first.map(String.init) ?? "" }

    var body: some View {
        Group {
            if let kind {
                SetSheet(title: registry?.registry ?? kind.label, cancel: registry == nil ? "Back" : "Cancel",
                         onCancel: registry == nil ? { self.kind = nil; problem = nil } : nil,
                         action: registry == nil ? "Add Registry" : "Save", busy: busy, run: { submit() }) {
                    form(kind)
                }
            } else {
                SetSheet(title: "Add a registry") {
                    CardList {
                        ForEach(Kind.allCases) { k in
                            Button {
                                kind = k
                                host = k.host
                            } label: {
                                SetItemRow(title: k.label, detail: k.note) {
                                    SetRegistryMark(registry: k.host)
                                } trailing: {
                                    Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private func form(_ kind: Kind) -> some View {
        if registry == nil {
            steps
            SetField(label: "Registry", text: Binding(get: { host }, set: { host = $0; problem = nil }), placeholder: "registry.example.com",
                     hint: base.isEmpty ? "Its host, such as registry.example.com, and optionally a namespace in it."
                        : typed.contains("/") ? "Only images under \(typed) use these."
                        : "\(base) covers every image there; add an owner (\(base)/acme) to use these only for its images.",
                     mono: true, keyboard: .URL)
        }
        SetField(label: "Username", text: Binding(get: { username }, set: { username = $0; problem = nil }))
        SetField(label: base == "docker.io" || base == "ghcr.io" ? "Access token" : "Password or token",
                 text: Binding(get: { password }, set: { password = $0; problem = nil }),
                 placeholder: registry == nil ? "" : "Unchanged", hint: registry == nil ? nil : "Leave empty to keep it", secure: true)
        if let problem {
            SetProblemNote(summary: problem.summary, fix: problem.fix, raw: problem.raw)
            if !problem.raw.isEmpty {
                Button("Save Anyway") { Task { await save(skipCheck: true) } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(busy)
            }
        }
    }

    @ViewBuilder
    private var steps: some View {
        switch base {
        case "ghcr.io":
            SetSteps(steps: ["On GitHub, make a [personal access token (classic)](https://github.com/settings/tokens/new?scopes=read:packages&description=Servera) with read:packages",
                             "Use your GitHub username with it"])
        case "docker.io":
            SetSteps(steps: ["On Docker Hub, make a [personal access token](https://app.docker.com/settings/personal-access-tokens) with read-only access",
                             "Use your Docker Hub username with it"])
        case "registry.gitlab.com":
            SetSteps(steps: ["In the project or group, make a [deploy token](https://docs.gitlab.com/user/project/deploy_tokens/) with read_registry",
                             "Use the username GitLab gives the token"])
        default:
            EmptyView()
        }
    }

    private func submit() {
        // Nothing changed: nothing to sign in with again.
        if let registry, username.trimmingCharacters(in: .whitespaces) == registry.username, password.isEmpty {
            dismiss()
            return
        }
        Task { await save(skipCheck: false) }
    }

    private func save(skipCheck: Bool) async {
        busy = true
        defer { busy = false }
        do {
            let result: SetSavedRegistry
            let base = "/workspaces/\(workspace.id.uuidString)/registries"
            if let registry {
                struct Body: Encodable, Sendable { let username: String; let password: String; let skipCheck: Bool }
                result = try await session.client.call("PATCH", "\(base)/\(registry.id.uuidString)",
                                                       body: Body(username: username, password: password, skipCheck: skipCheck))
            } else {
                struct Body: Encodable, Sendable { let registry: String; let username: String; let password: String; let skipCheck: Bool }
                result = try await session.client.call("POST", base, body: Body(registry: host, username: username, password: password, skipCheck: skipCheck))
            }
            if let saved = result.registry {
                await onSaved(saved)
                dismiss()
            } else if let error = result.error {
                problem = (result.problem?.summary ?? error, result.problem?.fix, error)
            }
        } catch {
            problem = (error.localizedDescription, nil, "")
        }
    }
}
