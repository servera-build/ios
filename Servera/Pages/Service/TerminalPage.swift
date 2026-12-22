import SwiftUI

/// A shell in the service's running container, or a database's own client: only the terminal, as large
/// as the window.
struct TerminalPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @Environment(Session.self) private var account
    @Environment(TermSessions.self) private var sessions
    @Environment(\.isWide) private var wide
    @Environment(\.isTight) private var tight

    /// A database's own client, by the name it is typed with.
    private var client: String? {
        guard item.service.kind == "database" else { return nil }
        let names = ["postgres": "psql", "mysql": "mysql", "mariadb": "mariadb", "valkey": "valkey-cli", "redis": "redis-cli", "mongo": "mongosh"]
        return names[item.service.template ?? ""] ?? "Client"
    }

    private var running: Deployment? { ["online", "down", "unknown"].contains(item.condition.is) ? item.deployment : nil }
    private var mode: TermMode { sessions.modes[item.id] ?? (client == nil ? .shell : .db) }
    private var count: Int { item.replicas?.count ?? 0 }
    /// A replica that went away when the service scaled down: back to the first one.
    private var replica: Int { sessions.replicas[item.id].flatMap { $0 < max(count, 1) ? $0 : nil } ?? 0 }

    /// There is a session, or can be one.
    private var opens: Bool { account.canDeploy && (running != nil || sessions.opened(item.id) != nil) }

    var body: some View {
        VStack(spacing: 0) {
            if wide {
                HStack(spacing: 6) {
                    // In a small window the bar has the way back.
                    if !tight { IconButton(.chevronLeft, "Back") { route.farther() } }
                    Text("Terminal").type(.subtitle, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    if opens { choices }
                }
                .frame(height: Size.button)
                .padding(.leading, tight ? 60 : 14)
                .padding(.trailing, 24)
                .padding(.vertical, 12)
            } else if opens, client != nil || count > 1 {
                HStack(spacing: 12) {
                    choices
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            screen.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.bg)
        .preference(key: OwnFoot.self, value: true)
    }

    @ViewBuilder
    private var choices: some View {
        if let client {
            Segmented("What to open", selection: Binding(get: { mode }, set: { sessions.modes[item.id] = $0 }), options: [(.db, client), (.shell, "Shell")]).fixedSize()
        }
        if count > 1 { TerminalReplicas(item: item, client: project.client, chosen: Binding(get: { replica }, set: { sessions.replicas[item.id] = $0 })) }
    }

    @ViewBuilder
    private var screen: some View {
        if !account.canDeploy {
            EmptyState("Viewers cannot open this").frame(maxHeight: .infinity)
        } else if let environment = project.environmentID, let deployment = running?.id ?? sessions.opened(item.id)?.deployment {
            let session = sessions.session(client: project.client, key: .init(serviceID: item.id, environmentID: environment, mode: mode, replica: replica), deployment: deployment)
            TerminalStage(session: session, name: item.service.name, running: running?.id)
        } else {
            TerminalOff(project: project, item: item)
        }
    }
}

/// A page with a pill of its own at the foot: what waits for a deploy makes room for it.
struct OwnFoot: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct TerminalStage: View {
    let session: TermSession
    let name: String
    /// The deployment that runs now.
    let running: UUID?
    @Environment(\.isWide) private var wide

    var body: some View {
        TermHost(session: session)
            .padding(.leading, wide ? 60 : 16)
            .padding(.trailing, wide ? 12 : 8)
            .padding(.bottom, session.end == nil ? 12 : 72)
            .overlay(alignment: .topLeading) {
                if !session.printed, session.end == nil {
                    Text("Connecting…").type(.caption, mono: true).foregroundStyle(.fgMuted)
                        // Over the cursor, which waits in the same corner.
                        .padding(.bottom, 6).background(.bg)
                        .padding(.leading, wide ? 60 : 16).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) { if let end = session.end { foot(end) } }
            .animation(.panel, value: session.end)
            .onAppear { session.again = again }
            .onChange(of: running) { session.again = again }
            .sensoryFeedback(.error, trigger: session.end) { _, now in now != nil }
    }

    private func again() { if let running, let end = session.state.end, !end.isFinal { session.restart(in: running) } }

    /// Why it is over, and the way to start again. With nothing on the screen it stands in the middle.
    @ViewBuilder
    private func foot(_ end: TermEnd) -> some View {
        let line = end.line(name, running: running != nil, replaced: running != nil && running != session.deployment)
        let starts = running != nil && !end.isFinal
        if !session.printed || end.isFinal {
            EmptyState(line) { if starts { reconnect(.regular) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.bg)
        } else {
            HStack(spacing: 12) {
                Text(line).type(.body, .medium).foregroundStyle(.fg).lineLimit(2).padding(.vertical, 6)
                if starts { reconnect(.small) }
            }
            .padding(.leading, 20)
            .padding(.trailing, starts ? 6 : 20)
            .padding(.vertical, 6)
            .glass()
            .padding(.horizontal, 16)
            .padding(.bottom, wide ? 24 : 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("terminal-over")
        }
    }

    private func reconnect(_ scale: PillStyle.Scale) -> some View {
        Button(action: again) {
            HStack(spacing: 8) {
                if session.state == .connecting { Spinner(size: 14) }
                Text("Reconnect")
            }
        }
        .buttonStyle(.pill(.primary, scale))
        .accessibilityIdentifier("terminal-reconnect")
    }
}

/// Which replica, with its server where they are on several.
private struct TerminalReplicas: View {
    let item: CanvasService
    let client: APIClient
    @Binding var chosen: Int
    @State private var nodes: [NodeSummary] = []

    var body: some View {
        let spread = Set(item.deployment?.replicaNodes ?? []).count > 1
        Menu {
            Picker("Replica", selection: $chosen) {
                ForEach(0..<(item.replicas?.count ?? 0), id: \.self) { i in
                    Text("Replica \(i + 1)" + (spread ? server(i).map { " on \($0)" } ?? "" : "")).tag(i)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text("Replica \(chosen + 1)")
                Icon(.chevronDown, size: 14).foregroundStyle(.fgMuted)
            }
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(.pill())
        .fixedSize()
        .task { if spread { nodes = (try? await client.get("/nodes")) ?? [] } }
    }

    private func server(_ index: Int) -> String? {
        let spread = item.deployment?.replicaNodes ?? []
        return spread.indices.contains(index) ? nodes.first { $0.id == spread[index] }?.name : nil
    }
}

/// No container runs: why, and the way to start one. The terminal opens once it runs.
private struct TerminalOff: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @Environment(Session.self) private var account
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let name = item.service.name, busy = item.next != nil || item.deployment?.inProgress == true
        Group {
            switch item.condition.is {
            case "idle": EmptyState("\(name) is idle", text: "A request starts it.")
            case "scheduled": EmptyState("\(name) runs only at its times")
            default:
                EmptyState(item.condition.is == "asleep" ? "\(name) is asleep" : "\(name) is not running\(busy ? " yet" : "")") {
                    if let start = ServiceAction.of(item, admin: account.isWorkspaceAdmin).first(where: { [.wake, .deploy, .redeploy, .start].contains($0) }) {
                        WorkButton(start.label(item), .primary) { try await project.perform(start, on: item, route: route, toasts: toasts) }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}
