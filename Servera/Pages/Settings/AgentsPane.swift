import SwiftUI

/// Agents and Tokens: a prompt that sets any agent up, and one list of everything that signs in as
/// you without a browser (an agent is a token with a name).
struct AgentsPane: View {
    @Environment(Session.self) private var session
    @State private var tokens: [SetToken]?
    @State private var failure: String?
    /// The tokens there were when the prompt was copied: the next sign-in is the agent that got it.
    @State private var before: Set<UUID>?

    private var arrived: SetToken? {
        guard let before else { return nil }
        return tokens?.first { !before.contains($0.id) && AccountKey.isSignIn($0) }
    }

    var body: some View {
        Groups {
            SetUpAgent(waiting: before != nil && arrived == nil, arrived: arrived?.name, copied: wait, approved: load)
            Loaded(tokens, failure: failure, retry: load) { KeyList(tokens: $0, arrived: arrived?.id, reload: load) } waiting: { SkeletonRows(3, marks: true) }
        }
        .task { await load() }
        .whenBack(load)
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
            if found != tokens { withAnimation(.panel) { tokens = found } }
            failure = nil
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
}

/// The one thing most people come here for: a prompt that has any agent install the CLI, sign in and
/// deploy. Then it waits with them, and says when the agent has arrived.
private struct SetUpAgent: View {
    let waiting: Bool
    let arrived: String?
    let copied: () -> Void
    let approved: () async -> Void
    @Environment(Session.self) private var session
    @Environment(\.isWide) private var wide
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var open: Opened?
    @State private var popped = Agent.all.count

    private enum Opened: String, Identifiable {
        case byHand, approve
        var id: Self { self }
    }

    private var says: String { arrived.map { "\($0) is signed in" } ?? (waiting ? "Now paste it into your agent" : "Set up any agent in one paste") }

    var body: some View {
        Pane {
            VStack(spacing: 20) {
                HStack(spacing: wide ? 24 : 18) {
                    ForEach(Array(Agent.all.enumerated()), id: \.element.id) { i, agent in
                        AgentMark(id: agent.id, size: 32)
                            .scaleEffect(i < popped ? 1 : 0.8)
                            .opacity(i < popped ? 1 : 0.35)
                            .help(agent.name)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Works with \(Agent.all.map(\.name).joined(separator: ", ")) and others")
                HStack(spacing: 8) {
                    if arrived != nil { DrawnCheck(size: 20).foregroundStyle(.success) }
                    Text(says).type(.title, .semibold).foregroundStyle(.fg).multilineTextAlignment(.center)
                }
                .id(says)
                .transition(.opacity)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits([.isHeader, .updatesFrequently])
                WorkButton("Copy Prompt", icon: .copy, .primary, .tall, done: "Copied") {
                    Clipboard.copy(AgentWords.prompt(session.installation.origin))
                    copied()
                    pop()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 36)
            .padding(.bottom, 32)
            .animation(.panel, value: says)
            .overlay(alignment: .top) { AgentEdge() }
            Row("Set Up by Hand") { open = .byHand }
            Row("Approve a Sign-In") { open = .approve }
        }
        .dialog(isPresented: Binding(get: { open == .byHand }, set: { if !$0 { open = nil } }), size: .large) { ByHandDialog(origin: session.installation.origin) }
        .dialog(isPresented: Binding(get: { open == .approve }, set: { if !$0 { open = nil } }), size: .small) { ApproveSignInDialog(approved: approved) }
    }

    /// The marks light up one after the other: whichever it is, it is meant.
    private func pop() {
        guard !still else { return }
        popped = 0
        for i in Agent.all.indices { withAnimation(.settle.delay(Double(i) * 0.06)) { popped = i + 1 } }
    }
}

/// The thin line of colour on what is handed to an agent.
private struct AgentEdge: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors: [UInt32] = scheme == .dark ? [0x9D8CFF, 0xD99BFF, 0x5FD4E6] : [0x7C5CFF, 0xC86BFA, 0x22B8CF]
        LinearGradient(colors: [.clear] + colors.map { Shade($0).color } + [.clear], startPoint: .leading, endPoint: .trailing)
            .frame(height: 1)
            .padding(.horizontal, 18)
            .accessibilityHidden(true)
    }
}

/// Everything that signs in without a person: agents, computers with the CLI, and tokens.
private struct KeyList: View {
    let tokens: [SetToken]
    let arrived: UUID?
    let reload: () async -> Void
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @State private var all = false
    @State private var creating = false
    @State private var made: UUID?
    @State private var locked = false
    @State private var ending: AccountKey?

    private static let first = 8

    var body: some View {
        let rows = AccountKey.all(tokens)
        let live = rows.filter { $0.state != .expired }
        let first = live.count <= Self.first + 1 ? live : Array(live.prefix(Self.first))
        let shown = all ? rows : first
        Pane {
            ForEach(shown) { row($0) }
            if rows.isEmpty {
                EmptyRow("No agent or token yet") { Button("Create Token") { creating = true }.buttonStyle(.pill(.secondary, .small)) }
            } else {
                if shown.count < rows.count {
                    let hidden = rows.count - shown.count
                    ListAction(first.count == live.count ? "Show \(hidden) Expired" : "Show \(hidden) More", .chevronDown) { withAnimation(.panel) { all = true } }
                }
                ListAction("Create Token", .plus) { creating = true }
            }
        }
        .dialog(isPresented: $creating, locked: locked) {
            CreateTokenDialog(locked: $locked) { id in
                made = id
                Task { await reload() }
            }
        }
        .onChange(of: creating) { if creating { made = nil } else { locked = false } }
        .dialog(item: $ending, size: .small) { key in
            QuestionFrame(key.isSignIn ? "Sign Out \(key.name)?" : "Revoke \(key.name)?",
                          text: key.isSignIn ? "It loses access until it signs in again." : "Whatever uses it loses access at once.",
                          action: key.isSignIn ? "Sign Out" : "Revoke") {
                try await end(key)
                ending = nil
            }
        }
    }

    private func row(_ key: AccountKey) -> some View {
        NamedRow(key.name, note: key.state == .soon ? key.expiresAt.map { "Stops working \(Format.ago($0))" } : nil, tone: .warning,
                 value: key.state == .expired ? "Expired" : key.lastUsed.map { Format.ago($0) } ?? "Not used yet", at: key.lastUsed) {
            RowLead {
                if let agent = key.agent { AgentMark(id: agent) } else { Icon(key.isSignIn ? .squareTerminal : .keyRound, size: 20) }
            }
        } trail: {
            FactsMenu("More for \(key.name)", facts: key.facts { id in model.projects?.first { $0.id == id }?.name }) {
                if key.state == .expired {
                    Button("Remove") { Task { do { try await end(key) } catch { toasts.fail(error) } } }
                } else if key.isSignIn {
                    Button("Sign Out…") { ending = key }
                } else {
                    Button("Revoke…", role: .destructive) { ending = key }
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
