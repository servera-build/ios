import SwiftUI

/// The service panel's Terminal (TerminalTab.tsx): a shell in the service's running container, on
/// the exec WebSocket `servera ssh` uses. A database also offers its own client (psql, mysql,
/// valkey-cli, mongosh), which the server allows admins only, as `servera connect` does.
struct TerminalTab: View {
    let context: ServiceContext
    @State private var mode: TermMode
    @State private var replica = 0
    @State private var session = 0
    @State private var state: TermState = .connecting

    init(context: ServiceContext) {
        self.context = context
        _mode = State(initialValue: context.service.kind == "database" ? .db : .shell)
    }

    private var isDatabase: Bool { context.service.kind == "database" }
    private var count: Int { max(context.item.replicas?.count ?? 0, 1) }
    /// A replica that went away when the service scaled down: back to the first one.
    private var shown: Int { replica < count ? replica : 0 }

    var body: some View {
        if let deployment = context.item.deployment, deployment.status == .active {
            VStack(alignment: .leading, spacing: 12) {
                if isDatabase || count > 1 { pickers }
                statusRow
                TermScreen(client: context.client, serviceID: context.service.id, environmentID: context.environmentID,
                           mode: mode, replica: shown, onState: { state = $0 })
                    .id("\(mode.rawValue)-\(shown)-\(session)-\(deployment.id)")
                    .padding(10)
                    .background(Theme.bgSubtle, in: .rect(cornerRadius: Theme.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 12)
            .sensoryFeedback(trigger: state) { _, new in
                switch new {
                case .open: .success
                case .failed: .error
                default: nil
                }
            }
        } else {
            ScreenMessage(title: "Nothing is running", detail: "A terminal opens in the service's running container. Deploy it first.")
        }
    }

    /// The database's client or a shell, and which replica: each choice is a new session.
    private var pickers: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { modePicker; replicaPicker }
            VStack(alignment: .leading, spacing: 10) { modePicker; replicaPicker }
        }
    }

    @ViewBuilder
    private var modePicker: some View {
        if isDatabase {
            Picker("Terminal kind", selection: Binding(get: { mode }, set: { mode = $0; reconnect() })) {
                Text("Database client").tag(TermMode.db)
                Text("Shell").tag(TermMode.shell)
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
    }

    @ViewBuilder
    private var replicaPicker: some View {
        if count > 1 {
            Picker("Replica", selection: Binding(get: { shown }, set: { replica = $0; reconnect() })) {
                ForEach(0..<count, id: \.self) { i in Text("Replica \(i + 1)").tag(i) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
    }

    private var statusRow: some View {
        HStack(spacing: 12) {
            Text(statusText)
                .font(.subheadline)
                .foregroundStyle(failed ? Theme.danger : Theme.fgMuted)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("terminal-status")
            SmallButton(title: state.isOver ? "Reconnect" : "Restart", systemImage: "arrow.clockwise", action: reconnect)
        }
        .frame(minHeight: 36)
    }

    private var failed: Bool {
        if case .failed = state { true } else { false }
    }

    private var statusText: String {
        switch state {
        case .connecting: "Connecting…"
        case .open: mode == .db ? "Connected to the database client." : "Connected to the container."
        case .ended(_, true): "This image has no shell."
        case .ended(let code?, false): "Session ended (exit code \(code))."
        case .ended(nil, false): "Session ended."
        case .failed(let message): message
        }
    }

    private func reconnect() {
        state = .connecting
        session += 1
    }
}
