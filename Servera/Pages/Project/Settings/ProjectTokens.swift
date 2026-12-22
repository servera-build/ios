import SwiftUI

/// Your tokens that reach this project and no other: for CI, scripts and agents.
struct ProjectTokens: View {
    let project: ProjectModel
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @State private var tokens: [SetToken]?
    @State private var failure: String?
    @State private var fresh = FreshRow()
    @State private var all = false
    @State private var creating = false
    @State private var locked = false
    @State private var revoking: SetToken?
    @State private var stopping: AskFirst?

    var body: some View {
        Group {
            if let tokens { list(tokens) } else { GroupWaits(title: "Tokens", failure: failure, retry: load) }
        }
        .task(id: project.id) { await load() }
        .whenBack(load)
        .dialog(isPresented: $creating, locked: locked) {
            TokenDialog(project: project, locked: $locked) { id in
                Task {
                    await load()
                    fresh.mark(id)
                }
            }
        }
        .onChange(of: creating) { if !creating { locked = false } }
        .dialog(item: $revoking, size: .small) { token in
            QuestionFrame("Revoke \(token.name)?", text: "Whatever uses it loses access at once.", action: "Revoke") {
                try await revoke(token)
                revoking = nil
            }
        }
        .asksToStop($stopping, reload: load)
    }

    private func list(_ tokens: [SetToken]) -> some View {
        let live = tokens.filter { $0.state() != .expired }
        let first = live.firstOnes(all: all), shown = all ? tokens[...] : first
        return Pane("Tokens") {
            ForEach(shown) { token in
                let state = token.state()
                Row(token.name, note: TokenRules.note(state, ends: token.expiresAt, doesNotAsk: token.doesNotAsk), tone: state == .soon ? .warning : nil,
                    value: TokenRules.used(state, token.lastUsedAt, wide: wide)) {
                    RowMenu("More for \(token.name)") {
                        MenuFacts(token.facts)
                        if state == .expired {
                            Button("Remove") { Task { do { try await revoke(token) } catch { toasts.fail(error) } } }
                        } else {
                            AskFirstButton(of: AskFirst(name: token.name, tokens: [token]), stopping: $stopping, reload: load)
                            Button("Revoke…", role: .destructive) { revoking = token }
                        }
                    }
                }
                .fresh(fresh.id == token.id)
            }
            MoreRow(hidden: tokens.count - shown.count, what: first.count == live.count ? "Expired" : "More", all: $all)
            ActionRow("Create Token", icon: .plus) { creating = true }
        }
    }

    private func load() async {
        do {
            let read: [SetToken] = try await project.client.get("/tokens")
            withAnimation(tokens == nil ? nil : .panel) { tokens = read.of(project.id) }
            failure = nil
        } catch { if !Task.isCancelled, tokens == nil { failure = Unread.why(error) } }
    }

    private func revoke(_ token: SetToken) async throws {
        try await project.client.delete("/tokens/\(token.id.uuidString)")
        withAnimation(.panel) { tokens?.removeAll { $0.id == token.id } }
    }
}
