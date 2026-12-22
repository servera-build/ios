import Foundation

/// One row of Agents and Tokens: a token, or every sign-in of the CLI from one computer.
struct AccountKey: Identifiable {
    enum State { case live, soon, expired }

    let id: UUID
    let name: String
    /// `servera login` made it, not a person.
    let isSignIn: Bool
    /// The agent it is named after.
    let agent: String?
    /// More than one only for sign-ins: each `servera login` makes its own.
    let tokens: [SetToken]
    let lastUsed: Date?
    /// When the last of its tokens stops working; nil: never.
    let expiresAt: Date?
    let state: State

    /// One that was not used yet stands where it was made: a new one is at the top.
    private var seen: Date { ([lastUsed] + tokens.map(\.createdAt)).compactMap { $0 }.max() ?? .distantPast }

    /// Agents and tokens as rows, by when each was last used; those that ended come last.
    static func all(_ tokens: [SetToken], now: Date = .now) -> [AccountKey] {
        Dictionary(grouping: tokens) { isSignIn($0) ? $0.name : $0.id.uuidString }.values.map { same in
            let newest = same.max { $0.createdAt < $1.createdAt }!
            let expiresAt = same.contains { $0.expiresAt == nil } ? nil : same.compactMap(\.expiresAt).max()
            let left = expiresAt?.timeIntervalSince(now) ?? .infinity
            return AccountKey(id: newest.id, name: newest.name, isSignIn: isSignIn(newest), agent: Agent.named(newest.name)?.id, tokens: same,
                       lastUsed: same.compactMap(\.lastUsedAt).max(), expiresAt: expiresAt, state: left <= 0 ? .expired : left < 7 * 86400 ? .soon : .live)
        }
        .sorted { ($0.state == .expired ? 0 : 1, $0.seen) > ($1.state == .expired ? 0 : 1, $1.seen) }
    }

    /// `servera login` names what it makes after the computer it runs on, and after the agent that ran it.
    static func isSignIn(_ token: SetToken) -> Bool {
        token.role == nil && token.projects == nil && (["CLI"] + Agent.all.map(\.name)).contains { token.name.hasPrefix("\($0) on ") }
    }

    static let access: [(role: String, label: String, hint: String)] = [
        ("", "Same as yours", "Whatever your role allows in each project"),
        ("admin", "Full", "Deploys, changes settings and invites, never beyond your own role"),
        ("member", "Deploy", "Deploys, and changes services, variables and domains"),
        ("viewer", "Read only", "Sees projects, logs and usage; changes nothing"),
    ]

    /// What tells one from the next, a line each: what it may do and where, since when, until when.
    func facts(project: (UUID) -> String?) -> [String] {
        let token = tokens[0]
        let first = tokens.map(\.createdAt).min()!
        let until = expiresAt.map { "\(state == .expired ? "Expired" : "Expires") \(Format.date($0))" }
        if isSignIn {
            return [tokens.count > 1 ? "\(tokens.count) sign-ins, the first \(Format.ago(first))" : "Signed in \(Format.ago(first))", until ?? ""]
        }
        let access = Self.access.first { $0.role == token.role ?? "" }?.label ?? token.role ?? ""
        let projects = token.projects.map { $0.map { project($0) ?? "a deleted project" }.joined(separator: ", ") } ?? "all projects"
        return ["\(token.prefix)…", "\(access) · \(projects)", "Created \(Format.ago(first))", until ?? "Never expires"]
    }
}
