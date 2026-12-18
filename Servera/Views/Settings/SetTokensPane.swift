import SwiftUI

/// Settings → API Tokens (ApiTokensSection.tsx): the tokens made on purpose, then the command line's
/// sign-ins by machine.
struct SetTokensPane: View {
    @Environment(Session.self) private var session
    @State private var state: Loadable<[SetToken]> = .loading
    @State private var projects: [SetProject] = []
    @State private var creating = false
    @State private var revoking: SetToken?
    @State private var revokingHost: SetHostRevoke?
    @State private var showExpired = false
    @State private var now = Date.now
    @State private var toast: Toast?

    var body: some View {
        SetPaneBody(pane: .tokens) {
            LoadableView(state: state, skeletonRows: 3, retry: load) { tokens in
                VStack(alignment: .leading, spacing: 28) {
                    made(tokens)
                    hosts(tokens)
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $creating) {
            SetCreateTokenSheet(given: projects) { await load() }
        }
        .toast($toast)
    }

    private func expired(_ t: SetToken) -> Bool { t.expiresAt.map { $0 <= now } ?? false }

    // MARK: Tokens made on purpose

    private func made(_ tokens: [SetToken]) -> some View {
        // Live tokens first, the busiest at the top; expired ones last, where they wait to be revoked.
        let made = tokens.filter { $0.loginHost == nil }.sorted {
            expired($0) != expired($1) ? !expired($0) : ($0.lastUsedAt ?? .distantPast) > ($1.lastUsedAt ?? .distantPast)
        }
        let live = made.filter { !expired($0) }
        return SetSection(title: "Tokens", count: made.count,
                          info: "For CI, scripts and AI agents, as SERVERA_TOKEN. A token acts as you: give it only the projects and the access it needs, and a date to expire.") {
            SmallButton(title: "Create Token", primary: true) { creating = true }
        } content: {
            CardList {
                if made.isEmpty { EmptyRow(text: "No tokens yet.") }
                ForEach(showExpired ? made : live) { tokenRow($0) }
                if made.count > live.count {
                    Button(showExpired ? "Hide expired" : "Show \(made.count - live.count) expired") { withAnimation { showExpired.toggle() } }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.fgMuted)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    private func tokenRow(_ t: SetToken) -> some View {
        let left = t.expiresAt.map { $0.timeIntervalSince(now) }
        let (state, tone): (String, Color) = left.map { $0 <= 0 } == true ? ("Expired", Theme.danger)
            : left.map { $0 < 7 * 86_400 } == true ? ("Expires \(setRelative(t.expiresAt))", Theme.warning)
            : (t.lastUsedAt.map { "Used \(setRelative($0))" } ?? "Never used", t.lastUsedAt == nil ? Theme.fgSubtle : Theme.success)
        let reach = t.projects.map { ids in ids.map { id in projects.first { $0.id == id }?.name ?? "a deleted project" }.joined(separator: ", ") } ?? "every project"
        var detail = "\(t.prefix)… · \(SetTokenAccess.label(t.role)) · \(reach)"
        if let expires = t.expiresAt, let left, left > 7 * 86_400 { detail += " · expires \(setRelative(expires))" }
        return SetItemRow(title: t.name, detail: detail, dimmed: left.map { $0 <= 0 } == true) {
            SetMark(name: "key", size: 16, tone: Theme.fgSubtle)
        } trailing: {
            SetStateLabel(text: state, tone: tone)
            SetMoreMenu(label: "More for \(t.name)") {
                Button("Revoke…", systemImage: "trash", role: .destructive) { revoking = t }
            }
        }
        .contextMenu { Button("Revoke…", systemImage: "trash", role: .destructive) { revoking = t } }
        .setConfirm($revoking, id: t.id, title: "Revoke \(t.name)?", action: "Revoke Token",
                    message: "Anything using it (CI, a script, an AI agent) stops working at once.") {
            Task { await revoke([t.id]) }
        }
        .accessibilityIdentifier("token-\(t.name)")
    }

    // MARK: Command-line sign-ins

    @ViewBuilder
    private func hosts(_ tokens: [SetToken]) -> some View {
        let grouped = Dictionary(grouping: tokens.filter { $0.loginHost != nil }, by: { $0.loginHost ?? "" })
        let order = tokens.compactMap(\.loginHost).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !grouped.isEmpty {
            SetSection("Command-line sign-ins", count: grouped.count,
                       info: "Each servera login signs a machine in with a token of its own, with your access to every project. Revoke a machine's when you no longer use the CLI there.") {
                CardList {
                    ForEach(order, id: \.self) { host in
                        let ts = grouped[host] ?? []
                        let last = ts.compactMap(\.lastUsedAt).max()
                        let first = ts.map(\.createdAt).min()
                        SetItemRow(title: host, detail: "\(setCount(ts.count, "sign-in", "sign-ins")) · first \(setRelative(first))") {
                            SetMark(name: "apple.terminal", size: 16, tone: Theme.fgSubtle)
                        } trailing: {
                            Text(last.map { "Used \(setRelative($0))" } ?? "Never used").font(.caption).foregroundStyle(Theme.fgMuted)
                            SetMoreMenu(label: "More for \(host)") {
                                Button("Revoke All…", systemImage: "trash", role: .destructive) { revokingHost = SetHostRevoke(host: host, ids: ts.map(\.id)) }
                            }
                        }
                        .setConfirm($revokingHost, id: host, title: "Sign the CLI out on \(host)?", action: "Revoke All",
                                    message: "Its \(ts.count) \(ts.count == 1 ? "token stops" : "tokens stop") working; servera login signs it in again.") {
                            Task { await revoke(ts.map(\.id), signIns: true) }
                        }
                    }
                }
            }
        }
    }

    // MARK: Loading and actions

    private func load() async {
        let client = session.client
        async let t: Result<[SetToken], Error> = setFetch(client, "/tokens")
        async let p: Result<[SetProject], Error> = setFetch(client, "/projects")
        now = .now
        state = setApply(await t, to: state)
        if case .success(let list) = await p { projects = list }
    }

    private func revoke(_ ids: [UUID], signIns: Bool = false) async {
        var done = 0
        do {
            for id in ids {
                try await session.client.delete("/tokens/\(id.uuidString)")
                done += 1
            }
            if signIns { toast = Toast(text: "\(done) \(done == 1 ? "sign-in" : "sign-ins") revoked") }
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
        // Those revoked before a failure are gone from the list.
        await load()
    }
}

/// A machine whose command-line sign-ins are about to be revoked.
struct SetHostRevoke: Identifiable {
    let host: String
    let ids: [UUID]
    var id: String { host }
}

/// What a token may do (ApiTokensSection.tsx, ACCESS).
enum SetTokenAccess {
    static let all: [(role: String, label: String, hint: String)] = [
        ("", "Same as yours", "Whatever your role allows in each project"),
        ("admin", "Full", "Deploys, changes settings, invites; never more than your role"),
        ("member", "Deploy", "Deploys, and changes services, variables and domains"),
        ("viewer", "Read only", "Sees projects, logs and metrics; changes nothing"),
    ]

    static func label(_ role: String?) -> String { all.first { $0.role == (role ?? "") }?.label ?? role ?? "" }
}

/// Making a token: its name, access, expiry and projects; then the token, shown once.
private struct SetCreateTokenSheet: View {
    /// The pane's list; read here again when the sheet opened before it arrived.
    let given: [SetProject]
    @State private var fetched: [SetProject]?
    let onCreated: () async -> Void
    @Environment(Session.self) private var session
    @State private var name = ""
    @State private var days = 90
    @State private var role = ""
    @State private var onlySome = false
    @State private var scope: [UUID] = []
    @State private var query = ""
    @State private var busy = false
    @State private var failure: String?
    @State private var token: String?

    private var projects: [SetProject] { fetched ?? given }

    var body: some View {
        content.task {
            guard given.isEmpty else { return }
            fetched = try? await session.client.get("/projects")
        }
    }

    private var content: some View {
        Group {
            if let token {
                SetSheet(title: "Token created", cancel: "Done") {
                    Text("Shown only now. Copy it into your CI secrets or the agent’s settings.").font(.subheadline).foregroundStyle(Theme.fgMuted)
                    SetCopyField(value: token, label: "Copy token")
                }
                .interactiveDismissDisabled()
            } else {
                SetSheet(title: "Create a token", action: "Create Token",
                         actionEnabled: !name.trimmingCharacters(in: .whitespaces).isEmpty && !(onlySome && scope.isEmpty),
                         busy: busy, run: { Task { await create() } }) {
                    SetField(label: "Name", text: $name, placeholder: "GitHub Actions")
                    CardList {
                        PickerRow(label: "Expires", selection: $days, options: [(30, "In 30 days"), (90, "In 90 days"), (365, "In a year"), (0, "Never")])
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Access").font(.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                        SetChoiceList(selection: $role, options: SetTokenAccess.all.map { (value: $0.role, title: $0.label, detail: $0.hint) })
                    }
                    projectAccess
                    if let failure { SetProblemNote(summary: failure) }
                }
            }
        }
        .presentationDetents([.large])
    }

    /// Which projects the token reaches: every project, including later ones, or only some, then a
    /// searchable list (ProjectAccess.tsx).
    private var projectAccess: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Project access").font(.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            SetChoiceList(selection: Binding(get: { onlySome }, set: { onlySome = $0; if !$0 { scope = [] } }), options: [
                (value: false, title: "All projects", detail: "Including projects created later"),
                (value: true, title: "Only selected", detail: "Choose the projects it can reach"),
            ])
            if onlySome {
                let q = query.trimmingCharacters(in: .whitespaces).lowercased()
                // Chosen ones lead, then the rest by name; the search narrows both.
                let rows = projects.filter { q.isEmpty || $0.name.lowercased().contains(q) }.sorted {
                    scope.contains($0.id) != scope.contains($1.id) ? scope.contains($0.id) : $0.name.localizedCompare($1.name) == .orderedAscending
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgSubtle)
                    TextField("Search \(projects.count) projects", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .font(.subheadline)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                CardList {
                    if rows.isEmpty { EmptyRow(text: "No project matches “\(query)”.") }
                    ForEach(rows) { p in
                        let on = scope.contains(p.id)
                        Button {
                            if on { scope.removeAll { $0 == p.id } } else { scope.append(p.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.body)
                                    .foregroundStyle(on ? Theme.fg : Theme.fgSubtle)
                                ProjectLogo(address: p.logo, installation: session.installation, size: 22)
                                Text(p.name).font(.subheadline).foregroundStyle(Theme.fg).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(setCount((p.preview ?? []).count, "service", "services")).font(.caption2).foregroundStyle(Theme.fgSubtle)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .sensoryFeedback(.selection, trigger: scope)
            }
        }
    }

    private func create() async {
        busy = true
        failure = nil
        defer { busy = false }
        do {
            struct Body: Encodable, Sendable { let name: String; let role: String; let projects: [String]; let expiresInDays: Int }
            let made: SetCreatedToken = try await session.client.call("POST", "/tokens", body: Body(
                name: name.trimmingCharacters(in: .whitespaces), role: role,
                projects: onlySome ? scope.map { $0.uuidString.lowercased() } : [], expiresInDays: days))
            token = made.token
            await onCreated()
        } catch {
            failure = error.localizedDescription
        }
    }
}
