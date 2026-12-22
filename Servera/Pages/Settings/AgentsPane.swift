import SwiftUI

/// Agents and Tokens: one list of everything that signs in as you without a browser (an agent is a
/// token with a name), and at its end the ways to one more.
struct AgentsPane: View {
    @Environment(Session.self) private var session
    @State private var tokens: [SetToken]?
    @State private var failure: String?
    /// The tokens there were when the prompt was copied: the next sign-in is the agent that got it.
    @State private var before: Set<UUID>?

    private var arrived: SetToken? {
        guard let before else { return nil }
        return tokens?.first { !before.contains($0.id) && $0.isSignIn }
    }

    var body: some View {
        Group {
            if let tokens {
                KeyList(tokens: tokens, arrived: arrived?.id, reload: load) {
                    NewAgentRow(waiting: before != nil && arrived == nil, arrived: arrived?.called, copied: wait, approved: load)
                }
            } else if let failure {
                Pane { UnreadRow("Agents and tokens", failure, retry: load) }
            } else {
                SkeletonRows(3, marks: true)
            }
        }
        .task { await load() }
        .whenBack(load)
        .readsAgain(load)
        .task(id: before) { await watch() }
    }

    private func wait() {
        Task {
            await load()
            // Without the list, one that was there all along would seem to have arrived.
            before = tokens.map { Set($0.map(\.id)) }
        }
    }

    /// An agent that was handed the prompt is waited for this long.
    private func watch() async {
        guard before != nil else { return }
        let end = Date.now.addingTimeInterval(20 * 60)
        while !Task.isCancelled, arrived == nil {
            try? await Task.sleep(for: .seconds(2.5))
            if Task.isCancelled { return }
            if Date.now > end { before = nil; return }
            await load()
        }
    }

    private func load() async {
        do {
            let found: [SetToken] = try await session.client.get("/tokens")
            if found != tokens { withAnimation(tokens == nil ? nil : .panel) { tokens = found } }
            failure = nil
        } catch { if !Task.isCancelled, tokens == nil { failure = Unread.why(error) } }
    }
}

/// A prompt that has any agent install the CLI, sign in and deploy. Then the row waits with whoever
/// copied it, and says when the agent has arrived.
private struct NewAgentRow: View {
    let waiting: Bool
    let arrived: String?
    let copied: () -> Void
    let approved: () async -> Void
    @Environment(Session.self) private var session
    @State private var open: Opened?

    private enum Opened: String, Identifiable {
        case byHand, approve
        var id: Self { self }
    }

    var body: some View {
        let says = arrived.map { "\($0) is signed in" } ?? (waiting ? "Paste it into your agent" : nil)
        Row("New agent", lead: RowLead { Icon(.bot, size: 20) }, note: says) {
            HStack(spacing: 16) {
                // Whoever has the prompt comes back with a code.
                if waiting {
                    Button("Enter Code") { open = .approve }.buttonStyle(.pill(.secondary, .small))
                } else {
                    WorkButton("Copy Prompt", .secondary, .small, done: "Copied") {
                        Clipboard.copy(AgentWords.prompt(session.installation.origin))
                        copied()
                    }
                }
                RowMenu("More for a new agent") {
                    Button("Set Up by Hand…") { open = .byHand }
                    if waiting {
                        Button("Copy Prompt") { Clipboard.copy(AgentWords.prompt(session.installation.origin)) }
                    } else {
                        Button("Enter Code…") { open = .approve }
                    }
                }
            }
        }
        .animation(.surface, value: says)
        .dialog(isPresented: Binding(get: { open == .byHand }, set: { if !$0 { open = nil } }), size: .large) { ByHandDialog(origin: session.installation.origin) }
        .dialog(isPresented: Binding(get: { open == .approve }, set: { if !$0 { open = nil } }), size: .small) { ApproveSignInDialog(approved: approved) }
    }
}

/// Everything that signs in without a person: agents, computers with the CLI, and tokens. What it is
/// given stands where another is made.
private struct KeyList<Maker: View>: View {
    let tokens: [SetToken]
    let arrived: UUID?
    let reload: () async -> Void
    @ViewBuilder let maker: Maker
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @State private var all = false
    @State private var creating = false
    @State private var made: UUID?
    @State private var locked = false
    @State private var ending: AccountKey?
    @State private var stopping: AskFirst?

    private static var first: Int { 8 }

    var body: some View {
        let rows = AccountKey.all(tokens)
        let live = rows.filter { $0.state != .expired }
        let first = live.count <= Self.first + 1 ? live : Array(live.prefix(Self.first))
        let shown = all ? rows : first
        Pane {
            ForEach(shown) { row($0) }
            if shown.count < rows.count {
                let hidden = rows.count - shown.count
                ListAction(first.count == live.count ? "Show \(hidden) Expired" : "Show \(hidden) More", .chevronDown) { withAnimation(.panel) { all = true } }
            }
            maker
            ListAction("Create Token", .plus) { creating = true }
        }
        .dialog(isPresented: $creating, locked: locked) {
            TokenDialog(locked: $locked) { id in
                made = id
                Task { await reload() }
            }
        }
        .onChange(of: creating) { if creating { made = nil } else { locked = false } }
        .dialog(item: $ending, size: .small) { key in
            QuestionFrame(key.isSignIn ? "Sign Out \(key.name)?" : "Revoke \(key.name)?",
                          text: key.isSignIn ? "It loses access until it signs in again." : "Whatever uses it loses access at once.",
                          action: key.isSignIn ? "Sign Out" : "Revoke", danger: !key.isSignIn) {
                try await end(key)
                ending = nil
            }
        }
        .asksToStop($stopping, reload: reload)
    }

    private func row(_ key: AccountKey) -> some View {
        NamedRow(key.name, note: TokenRules.note(key.state, ends: key.expiresAt, doesNotAsk: key.doesNotAsk), tone: key.state == .soon ? .warning : nil,
                 value: TokenRules.used(key.state, key.lastUsed, wide: wide), at: key.state == .expired ? key.expiresAt : key.lastUsed) {
            RowLead {
                if let agent = key.agent { AgentMark(id: agent) } else { Icon(key.isSignIn ? .squareTerminal : .keyRound, size: 20) }
            }
        } trail: {
            FactsMenu("More for \(key.name)", facts: key.facts { id in model.projects?.first { $0.id == id }?.name }) {
                if key.state == .expired {
                    Button("Remove") { Task { do { try await end(key) } catch { toasts.fail(error) } } }
                } else {
                    AskFirstButton(of: AskFirst(name: key.name, tokens: key.tokens), stopping: $stopping, reload: reload)
                    if key.isSignIn {
                        Button("Sign Out…") { ending = key }
                    } else {
                        Button("Revoke…", role: .destructive) { ending = key }
                    }
                }
            }
        }
        .fresh(key.tokens.contains { $0.id == arrived || $0.id == made })
    }

    private func end(_ key: AccountKey) async throws {
        do {
            for token in key.tokens { try await session.client.delete("/tokens/\(token.id.uuidString)") }
        } catch {
            await reload()
            throw error
        }
        await reload()
    }
}

extension Installation {
    /// Its address as a terminal needs it, without a slash at the end.
    var origin: String {
        let text = dashboardURL.absoluteString
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }
}
