import SwiftUI

/// The keys that open this project alone: for CI, scripts and agents.
struct AccessPane: View {
    let project: ProjectModel
    @Environment(Toasts.self) private var toasts
    @State private var tokens: [ProjectToken]?
    @State private var failure: String?
    @State private var fresh = FreshRow()
    @State private var all = false
    @State private var creating = false
    @State private var revoking: ProjectToken?

    var body: some View {
        Loaded(tokens, failure: failure, rows: 3, retry: load) { tokens in
            Pane {
                if tokens.isEmpty {
                    EmptyRow("No token for this project yet") { Button("Create Token") { creating = true }.buttonStyle(.pill(.primary, .small)) }
                } else {
                    rows(tokens)
                    ActionRow("Create Token", icon: .plus) { creating = true }
                }
            }
        }
        .task(id: project.id) { await load() }
        .dialog(isPresented: $creating) {
            TokenDialog(project: project) { id in
                await load()
                fresh.mark(id)
            }
        }
        .dialog(item: $revoking, size: .small) { token in
            QuestionFrame("Revoke \(token.name)?", text: "Whatever uses it loses access at once.", action: "Revoke") {
                try await revoke(token)
                revoking = nil
            }
        }
    }

    @ViewBuilder
    private func rows(_ tokens: [ProjectToken]) -> some View {
        let live = tokens.filter { !$0.expired }
        let first = live.firstOnes(all: all), shown = all ? tokens[...] : first
        ForEach(shown) { token in
            Row(token.name, lead: Icon(.keyRound, size: 20).foregroundStyle(.fgMuted), note: token.soon ? "Stops working \(Format.ago(token.expiresAt))" : nil, tone: .warning,
                value: token.expired ? "Expired" : token.lastUsedAt.map { Format.ago($0) } ?? "Not used yet") {
                RowMenu("More for \(token.name)") {
                    MenuFacts(token.facts)
                    if token.expired {
                        Button("Remove") { Task { do { try await revoke(token) } catch { toasts.fail(error) } } }
                    } else {
                        Button("Revoke…", role: .destructive) { revoking = token }
                    }
                }
            }
            .fresh(fresh.id == token.id)
        }
        MoreRow(hidden: tokens.count - shown.count, what: first.count == live.count ? "Expired" : "More", all: $all)
    }

    private func load() async {
        do {
            let read: [ProjectToken] = try await project.client.get("/tokens")
            withAnimation(tokens == nil ? nil : .panel) { tokens = read.of(project.id) }
            failure = nil
        } catch is CancellationError {
        } catch { if tokens == nil { failure = error.localizedDescription } }
    }

    private func revoke(_ token: ProjectToken) async throws {
        try await project.client.delete("/tokens/\(token.id.uuidString)")
        withAnimation(.panel) { tokens?.removeAll { $0.id == token.id } }
    }
}

/// One of the person's tokens, as a project's settings show it.
struct ProjectToken: Decodable, Sendable, Identifiable {
    let id: UUID
    let name: String
    let prefix: String
    let role: String?
    let projects: [UUID]?
    let createdAt: Date?
    let lastUsedAt: Date?
    let expiresAt: Date?

    var expired: Bool { expiresAt.map { $0 <= .now } ?? false }
    /// It ends within a week.
    var soon: Bool { !expired && expiresAt.map { $0 < .now.addingTimeInterval(7 * 86_400) } ?? false }

    /// What tells one from the next, a line each.
    var facts: [String] {
        ["\(prefix)…", TokenAccess(rawValue: role ?? "admin")?.label ?? "Full", createdAt.map { "Created \(Format.ago($0))" },
         expiresAt.map { "\(expired ? "Expired" : "Expires") \(Format.shortDate($0))" } ?? "Never expires"].compactMap(\.self)
    }
}

extension [ProjectToken] {
    /// Those made for one project alone, the last used first; one that was not used yet stands where it
    /// was made, and those that ended come last.
    func of(_ project: UUID) -> [ProjectToken] {
        filter { $0.projects == [project] }.sorted { a, b in
            if a.expired != b.expired { return b.expired }
            return a.lastUsedAt ?? a.createdAt ?? .distantPast > b.lastUsedAt ?? b.createdAt ?? .distantPast
        }
    }
}

/// What a token may do at most (ADR 0021's roles).
enum TokenAccess: String, CaseIterable {
    case member, viewer, admin

    var label: String {
        switch self {
        case .member: "Deploy"
        case .viewer: "Read only"
        case .admin: "Full"
        }
    }

    var text: String {
        switch self {
        case .member: "Deploys, and changes services, variables and domains."
        case .viewer: "Sees services, logs and usage; changes nothing."
        case .admin: "Changes the settings too, never beyond your own role."
        }
    }
}

/// Making a token for this project: its name, what it may do and until when; then the token itself, once.
private struct TokenDialog: View {
    let project: ProjectModel
    let made: (UUID) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var access = TokenAccess.member
    @State private var days = 90
    @State private var token: Created?
    @State private var way = Way.token
    @State private var problem: String?

    private struct Created: Decodable, Sendable {
        let id: UUID
        let token: String
        let expiresAt: Date?
    }

    private enum Way: CaseIterable { case token, terminal, agent }

    var body: some View {
        if let token {
            DialogFrame("Copy Your Token", text: "It is not shown again.") {
                VStack(alignment: .leading, spacing: 12) {
                    Segmented("How it is used", selection: $way, options: [(.token, "Token"), (.terminal, "Terminal"), (.agent, "Agent")])
                    CodeBlock(use(token.token))
                    if let end = token.expiresAt { Text("Works until \(Format.shortDate(end))").type(.caption).foregroundStyle(.fgMuted) }
                }
            } footer: {
                WorkButton("Done", .primary) { dismiss() }
            }
            .interactiveDismissDisabled()
        } else {
            DialogFrame("Create Token") {
                VStack(alignment: .leading, spacing: 20) {
                    FormField("Name", error: problem) {
                        Field("Name", text: $name, prompt: "GitHub Actions", wrong: problem != nil, focusesFirst: true) { if !trimmed.isEmpty { Task { await create() } } }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 12) {
                            FormField("Access") { PickerButton("Access", selection: $access, options: TokenAccess.allCases.map { ($0, $0.label) }, asField: true) }
                            FormField("Expires") {
                                PickerButton("Expires", selection: $days, options: [(30, "In 30 days"), (90, "In 90 days"), (365, "In a year"), (0, "Never")], asField: true)
                            }
                        }
                        Text(access.text).type(.caption).foregroundStyle(.fgSubtle).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .onChange(of: name) { problem = nil }
            } footer: {
                Button("Cancel") { dismiss() }.dialogButton()
                WorkButton("Create", .primary) { await create() }.disabled(trimmed.isEmpty)
            }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private func create() async {
        struct Wanted: Encodable, Sendable { let name: String; let role: String; let projects: [UUID]; let expiresInDays: Int }
        do {
            let created: Created = try await project.client.post("/tokens", body: Wanted(name: String(trimmed.prefix(100)), role: access.rawValue, projects: [project.id], expiresInDays: days))
            withAnimation(.panel) { token = created }
            await made(created.id)
        } catch { withAnimation(.surface) { problem = error.localizedDescription } }
    }

    /// As it is, in a shell, or in an agent's settings (its MCP server).
    private func use(_ token: String) -> String {
        let server = project.installation.server.absoluteString
        return switch way {
        case .token: token
        case .terminal: "export SERVERA_URL=\(server)\nexport SERVERA_TOKEN=\(token)\nservera status"
        case .agent: """
            {
              "mcpServers": {
                "servera": {
                  "command": "servera",
                  "args": ["mcp"],
                  "env": {
                    "SERVERA_URL": "\(server)",
                    "SERVERA_TOKEN": "\(token)"
                  }
                }
              }
            }
            """
        }
    }
}
