import SwiftUI

extension SetToken {
    enum State { case live, soon, expired }

    /// `servera login` names what it makes after the computer it runs on, and after the agent that ran
    /// it. An agent's may be for one project; a token that a person limits has a role as well, or more
    /// than one.
    var isSignIn: Bool {
        (role ?? "").isEmpty && (projects?.count ?? 1) == 1 && (["CLI", "Agent"] + Agent.all.map(\.name)).contains { name.hasPrefix("\($0) on ") }
    }

    /// Its name, a sign-in's without the ending of a Mac's name on its network.
    var called: String { isSignIn && name.hasSuffix(".local") ? String(name.dropLast(6)) : name }

    /// It does what would lose data or open it to strangers without a yes (ADR 0108). One that only
    /// reads has nothing to ask, and an installation that does not know of it says nothing.
    var doesNotAsk: Bool { asks == false && role != "viewer" }

    func state(_ now: Date = .now) -> State { TokenRules.state(expiresAt, now) }

    /// What tells one of a project's from the next, a line each.
    var facts: [String] {
        let access = TokenRules.access.first { $0.role == role }?.label ?? "Full"
        return ["\(prefix)…", access, "Created \(Format.ago(createdAt))", TokenRules.until(state(), expiresAt) ?? "Never expires"]
    }
}

extension [SetToken] {
    /// Those made for one project alone, the last used first; one that was not used yet stands where it
    /// was made, and those that ended come last.
    func of(_ project: UUID) -> [SetToken] {
        filter { $0.projects == [project] }.sorted { a, b in
            let ended = (a.state() == .expired, b.state() == .expired)
            return ended.0 != ended.1 ? ended.1 : a.lastUsedAt ?? a.createdAt > b.lastUsedAt ?? b.createdAt
        }
    }
}

/// What a token may do, how it is used, and what its row says (features/project/settings/tokens.ts).
enum TokenRules {
    struct Access: Equatable { let role: String; let label: String; let hint: String }

    /// What a token may do at most (ADR 0021's roles).
    static let access = [
        Access(role: "member", label: "Deploy", hint: "Deploys, and changes services, variables and domains"),
        Access(role: "viewer", label: "Read only", hint: "Sees services, logs and usage, but not the variables"),
        Access(role: "admin", label: "Full", hint: "Deletes and changes settings too, never beyond your own role"),
    ]
    /// Not limited at all: only for a token that is not made for one project.
    static let unlimited = Access(role: "", label: "Same as yours", hint: "Everything you can do yourself")

    private static let ranks = ["viewer": 0, "member": 1, "admin": 2, "owner": 3]

    /// What one can give a token: no more than one may do oneself in the best of these roles.
    static func access(for roles: [String], inProject: Bool) -> [Access] {
        // Who is in no workspace yet has nothing to look at either, and can still make one.
        let mine = roles.compactMap { ranks[$0] }.max() ?? 0
        // Who may only look gives the same with "Read only".
        return access.filter { ranks[$0.role]! <= mine } + (inProject || mine == 0 ? [] : [unlimited])
    }

    /// Projects as the server asks for them: it takes a name too, and so compares an id letter by letter.
    static func named(_ projects: [UUID]) -> [String] { projects.map { $0.uuidString.lowercased() } }

    static func state(_ ends: Date?, _ now: Date = .now) -> SetToken.State {
        let left = ends?.timeIntervalSince(now) ?? .infinity
        return left <= 0 ? .expired : left < 7 * 86_400 ? .soon : .live
    }

    static func until(_ state: SetToken.State, _ ends: Date?) -> String? {
        ends.map { "\(state == .expired ? "Expired" : "Expires") \(Format.shortDate($0))" }
    }

    /// What is to be known of one without opening its menu; one that ended has nothing more to say.
    static func note(_ state: SetToken.State, ends: Date?, doesNotAsk: Bool) -> String? {
        guard state != .expired else { return nil }
        let line = [state == .soon ? "Stops working \(Format.ago(ends))" : nil, doesNotAsk ? "Does Not Ask" : nil].compactMap(\.self).joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    /// On a phone the room is for the names.
    static func used(_ state: SetToken.State, _ last: Date?, wide: Bool) -> String {
        state == .expired ? "Expired" : last.map { "\(wide ? "Used " : "")\(Format.ago($0))" } ?? "Not used yet"
    }

    enum Way: CaseIterable { case token, terminal, agent }

    /// A new token as it is, in a shell, or in an agent's settings (its MCP server).
    static func use(_ token: String, at address: String, _ way: Way) -> String {
        switch way {
        case .token: token
        case .terminal: "export SERVERA_URL=\(address)\nexport SERVERA_TOKEN=\(token)\nservera status"
        case .agent: """
            {
              "mcpServers": {
                "servera": {
                  "command": "servera",
                  "args": [
                    "mcp"
                  ],
                  "env": {
                    "SERVERA_URL": "\(address)",
                    "SERVERA_TOKEN": "\(token)"
                  }
                }
              }
            }
            """
        }
    }
}

// MARK: - Ask First

/// Tokens that wait for a yes before they lose data or open it to strangers, or do not (ADR 0108). A
/// row stands for more than one when a computer signed in more than once.
struct AskFirst: Identifiable {
    let name: String
    let tokens: [SetToken]
    var id: UUID { tokens[0].id }

    fileprivate func set(_ asks: Bool, _ client: APIClient) async throws {
        for token in tokens { try await client.patch("/tokens/\(token.id.uuidString)", body: ["asks": asks]) }
    }
}

/// The choice in a row's menu. It is not there where the installation does not know of it, nor for
/// tokens that only read.
struct AskFirstButton: View {
    let of: AskFirst
    @Binding var stopping: AskFirst?
    let reload: () async -> Void
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts

    var body: some View {
        if of.tokens.allSatisfy({ $0.asks != nil }), of.tokens.contains(where: { $0.role != "viewer" }) {
            if of.tokens.allSatisfy({ $0.asks == true }) {
                Button("Stop Asking…") { stopping = of }
            } else {
                Button("Ask First") {
                    Task {
                        do { try await of.set(true, session.client) } catch { toasts.fail(error) }
                        await reload()
                    }
                }
            }
        }
    }
}

private struct StopAsking: ViewModifier {
    @Binding var stopping: AskFirst?
    let reload: () async -> Void
    @Environment(Session.self) private var session

    func body(content: Content) -> some View {
        content.dialog(item: $stopping, size: .small) { asked in
            QuestionFrame("Stop Asking for \(asked.name)?",
                          text: "It can then delete databases and their backups, write over data and open a database to the internet without your yes.",
                          action: "Stop Asking", danger: false) {
                do { try await asked.set(false, session.client) } catch {
                    await reload()
                    throw error
                }
                stopping = nil
                await reload()
            }
        }
    }
}

extension View {
    /// The question before tokens no longer wait for a yes.
    func asksToStop(_ stopping: Binding<AskFirst?>, reload: @escaping () async -> Void) -> some View { modifier(StopAsking(stopping: stopping, reload: reload)) }
}
