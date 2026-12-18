import SwiftUI

/// Tokens for this project only (TokensSection.tsx): for CI, scripts and AI agents. A token never
/// reaches another project, and its access is capped by the role chosen here.
struct ProjTokensSection: View {
    let context: ProjectContext
    @State private var tokens: Loadable<[ProjToken]> = .loading
    @State private var name = ""
    @State private var role = "member"
    @State private var days = 90
    @State private var creating = false
    @State private var created: Created?
    @State private var revoking: ProjToken?
    @State private var failure: String?

    struct Created {
        let name: String
        let token: String
        let role: String
        let days: Int
    }

    static let access = [
        ("viewer", "Read only", "See services, logs and metrics (not variables)"),
        ("member", "Deploy", "Also deploy, change variables and settings"),
        ("admin", "Full", "Also manage domains, webhooks and delete services"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ProjSectionHeader(title: "Tokens",
                              info: "Tokens that act on this project only, for CI, scripts and AI agents. Use one as SERVERA_TOKEN with the servera CLI or its MCP server. The token is shown once.")
            VStack(alignment: .leading, spacing: 12) {
                CardList {
                    FieldRow(label: "Name", text: $name, placeholder: "GitHub Actions, Claude…")
                    PickerRow(label: "Access", detail: Self.access.first { $0.0 == role }?.2, selection: $role,
                              options: Self.access.map { ($0.0, $0.1) })
                    PickerRow(label: "Expires", selection: $days, options: [(30, "In 30 days"), (90, "In 90 days"), (365, "In a year"), (0, "Never")])
                }
                if let failure { Text(failure).font(.ui.footnote).foregroundStyle(Theme.danger) }
                Button(action: create) {
                    HStack(spacing: 8) {
                        if creating { ProgressView().tint(Theme.accentFg) }
                        Text("Create")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || creating)
            }
            if let created { ProjTokenCreated(created: created, server: context.installation.server) { self.created = nil } }
            PaneSection("This project’s tokens") {
                LoadableView(state: tokens, skeletonRows: 2, retry: load) { all in
                    let mine = all.filter { $0.projects?.count == 1 && $0.projects?.first == context.project.id }
                    CardList {
                        if mine.isEmpty {
                            ProjEmpty(text: "No tokens yet", systemImage: "key")
                        }
                        ForEach(mine) { t in row(t) }
                    }
                }
            }
        }
        .task { await load() }
        .confirmationDialog("Revoke \(revoking?.name ?? "")?", isPresented: Binding(present: $revoking), titleVisibility: .visible, presenting: revoking) { t in
            Button("Revoke Token", role: .destructive) { Task { await revoke(t) } }
        } message: { _ in
            Text("Anything using it stops working at once.")
        }
    }

    private func row(_ t: ProjToken) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(t.name).font(.ui.body.weight(.medium)).foregroundStyle(Theme.fg)
                Text("\(t.prefix)…").font(.ui.caption.monospaced()).foregroundStyle(Theme.fgSubtle)
                Text([Self.access.first { $0.0 == t.role }?.1 ?? "Full",
                      t.lastUsedAt.map { "Used \(projRelative($0))" } ?? "Never used",
                      t.expiresAt.map { "Expires \(projRelative($0))" } ?? "No expiry"].joined(separator: " · "))
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
            }
            Spacer(minLength: 8)
            Button { revoking = t } label: { Image(systemName: "trash").foregroundStyle(Theme.fgMuted).frame(width: 32, height: 32) }
                .buttonStyle(.plain)
                .accessibilityLabel("Revoke \(t.name)")
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, 12)
        .contextMenu {
            Button("Revoke…", systemImage: "trash", role: .destructive) { revoking = t }
        }
    }

    private func load() async {
        do {
            tokens = .loaded(try await context.client.get("/tokens"))
        } catch {
            if tokens.value == nil { tokens = .failed(error.localizedDescription) }
        }
    }

    private struct Payload: Encodable, Sendable {
        let name: String
        let role: String
        /// Project ids as the API writes them: it matches them as text, in lower case.
        let projects: [String]
        let expiresInDays: Int
    }

    private struct Answer: Decodable, Sendable { let token: String }

    private func create() {
        let trimmed = String(name.trimmingCharacters(in: .whitespaces).prefix(100))
        guard !trimmed.isEmpty else { return }
        Task {
            creating = true
            defer { creating = false }
            do {
                let answer: Answer = try await context.client.call("POST", "/tokens",
                                                                   body: Payload(name: trimmed, role: role, projects: [context.project.id.uuidString.lowercased()], expiresInDays: days))
                created = Created(name: trimmed, token: answer.token, role: role, days: days)
                name = ""
                failure = nil
                await load()
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func revoke(_ t: ProjToken) async {
        do {
            try await context.client.delete("/tokens/\(t.id.uuidString)")
            await load()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// The one moment a token is visible (TokenCreated): copy it, then see how to use it from a shell or
/// an agent.
struct ProjTokenCreated: View {
    let created: ProjTokensSection.Created
    let server: URL
    let close: () -> Void
    @State private var tab = "shell"
    @State private var copied = false

    private var url: String { server.absoluteString.hasSuffix("/") ? String(server.absoluteString.dropLast()) : server.absoluteString }

    private var snippet: String {
        if tab == "shell" { return "export SERVERA_URL=\(url)\nexport SERVERA_TOKEN=\(created.token)\nservera status" }
        return """
        {
          "mcpServers": {
            "servera": {
              "command": "servera",
              "args": ["mcp"],
              "env": {
                "SERVERA_URL": "\(url)",
                "SERVERA_TOKEN": "\(created.token)"
              }
            }
          }
        }
        """
    }

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    #if os(macOS)
    /// The dashboard's TokenCreated: the check that pops with confetti beside what was made, the
    /// token in a copy field said to be shown once, and how to use it as a code block whose tabs
    /// sit in its title bar; all on a soft panel that rises in.
    private var macBody: some View {
        let access = ProjTokensSection.access.first { $0.0 == created.role }?.1 ?? "Full"
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                DSSuccessBurst()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Token created").ds(DS.Text.subtitle, .semibold, tracking: -0.01).foregroundStyle(DS.fg)
                    Text("\(created.name) · \(access) access · \(created.days > 0 ? "expires in \(created.days) days" : "never expires")")
                        .ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                }
                .padding(.top, 2)
                Spacer(minLength: 8)
                DSIconButton(.x, label: "Done", size: .sm, iconSize: 16, action: close)
            }
            DSCopyField(created.token, label: "Copy token").padding(.top, 20)
            Text("Shown only now. Store it in your CI secrets or password manager.")
                .ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
                .padding(.horizontal, 4).padding(.top, 8)
            DSCodeBlock(title: tab == "shell" ? "Shell" : "MCP config", code: snippet,
                        tabs: AnyView(DSCodeTabs(tabs: [("shell", "Use with the CLI"), ("mcp", "Use with an AI agent")], selection: $tab)))
                .padding(.top, 24)
        }
        .padding(24)
        .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Token created")
    }
    #endif

    private var iosBody: some View {
        let access = ProjTokensSection.access.first { $0.0 == created.role }?.1 ?? "Full"
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checkmark.circle.fill").font(.ui.title).foregroundStyle(Theme.success).symbolEffect(.bounce, value: created.token)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Token created").font(.ui.headline).foregroundStyle(Theme.fg)
                    Text("\(created.name) · \(access) access · \(created.days > 0 ? "expires in \(created.days) days" : "never expires")")
                        .font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark").foregroundStyle(Theme.fgMuted) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Done")
            }
            SecretOnceView(title: "Token", secret: created.token)
            Picker("Use", selection: $tab) {
                Text("Use with the CLI").tag("shell")
                Text("Use with an AI agent").tag("mcp")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(tab == "shell" ? "Shell" : "MCP config").font(.ui.caption.weight(.medium)).foregroundStyle(Theme.fgMuted)
                    Spacer()
                    Button(copied ? "Copied" : "Copy") {
                        UIPasteboard.general.string = snippet
                        copied = true
                    }
                    .font(.ui.caption.weight(.medium))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(snippet).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled)
                }
            }
            .padding(12)
            .background(Theme.bgSubtle, in: .rect(cornerRadius: Theme.control))
        }
        .sensoryFeedback(.success, trigger: created.token)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
        .task(id: tab) { copied = false }
    }
}
