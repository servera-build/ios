import Foundation

/// One row of Agents and Tokens: a token, or every sign-in of the CLI from one computer.
struct AccountKey: Identifiable {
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
    /// At least one of its tokens loses data or opens it to strangers without a yes.
    let doesNotAsk: Bool
    let state: SetToken.State

    /// One that was not used yet stands where it was made: a new one is at the top.
    private var seen: Date { ([lastUsed] + tokens.map(\.createdAt)).compactMap { $0 }.max() ?? .distantPast }

    /// Agents and tokens as rows, by when each was last used; those that ended come last.
    static func all(_ tokens: [SetToken], now: Date = .now) -> [AccountKey] {
        Dictionary(grouping: tokens) { t in
            t.isSignIn ? ([t.called] + (t.projects ?? []).map(\.uuidString)).joined(separator: " ") : t.id.uuidString
        }.values.map { same in
            let newest = same.max { $0.createdAt < $1.createdAt }!
            let expiresAt = same.contains { $0.expiresAt == nil } ? nil : same.compactMap(\.expiresAt).max()
            return AccountKey(id: newest.id, name: newest.called, isSignIn: newest.isSignIn, agent: Agent.named(newest.name)?.id, tokens: same,
                              lastUsed: same.compactMap(\.lastUsedAt).max(), expiresAt: expiresAt, doesNotAsk: same.contains(where: \.doesNotAsk),
                              state: TokenRules.state(expiresAt, now))
        }
        .sorted { ($0.state == .expired ? 0 : 1, $0.seen) > ($1.state == .expired ? 0 : 1, $1.seen) }
    }

    /// What tells one from the next, a line each: what it may do and where, since when, until when.
    func facts(project: (UUID) -> String?) -> [String] {
        let token = tokens[0]
        let first = tokens.map(\.createdAt).min()!
        let until = TokenRules.until(state, expiresAt)
        let projects = token.projects.map { $0.map { project($0) ?? "a deleted project" }.joined(separator: ", ") }
        if isSignIn {
            return [projects.map { "Only \($0)" }, tokens.count > 1 ? "\(tokens.count) sign-ins, the first \(Format.ago(first))" : "Signed in \(Format.ago(first))", until].compactMap(\.self)
        }
        let role = token.role ?? ""
        let access = (TokenRules.access + [TokenRules.unlimited]).first { $0.role == role }?.label ?? role
        return ["\(token.prefix)…", "\(access) · \(projects ?? "all projects")", "Created \(Format.ago(first))", until ?? "Never expires"]
    }
}
