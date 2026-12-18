import SwiftUI

/// The service panel's Terminal (TerminalTab.tsx): a shell in the service's running container, on
/// the exec WebSocket `servera ssh` uses. A database also offers its own client (psql, mysql,
/// valkey-cli, mongosh), which the server allows admins only, as `servera connect` does. The panel
/// holds a glance at the session; the terminal itself opens full screen, where it has room to type.
struct TerminalTab: View {
    let context: ServiceContext
    @Environment(TermSessions.self) private var sessions
    #if os(macOS)
    @Environment(\.colorScheme) private var colorScheme
    #endif

    var body: some View {
        if let deployment = context.item.deployment, deployment.status == .active {
            let choice = TermChoice(context: context, sessions: sessions)
            let session = choice.session(deploymentID: deployment.id)
            #if os(macOS)
            // The Mac has room and a keyboard: the terminal itself, in the panel, as the dashboard's.
            // TerminalTab.tsx: the choices, what the session is doing and Restart on one line;
            // the terminal under it in a box on bg-subtle with a hairline inside.
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    if choice.isDatabase || choice.count > 1 { choice.pickers.fixedSize() }
                    TermStatus(session: session, mode: choice.mode)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    DSButton(session.state.isOver ? "Reconnect" : "Restart", variant: session.state.isOver ? .secondary : .ghost,
                             size: .sm, icon: .refreshCw) { session.restart() }
                    DSIconButton(.expand, label: "Expand", size: .sm, iconSize: 14) { sessions.expanded = context.service.id }
                }
                .frame(minHeight: 36)
                TermHost(session: session)
                    .padding(12)
                    .background(TermPalette.background(dark: colorScheme == .dark), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
                    .frame(maxHeight: .infinity)
            }
            .padding(.horizontal, 28)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxHeight: .infinity)
            .sheet(isPresented: Binding(get: { sessions.expanded == context.service.id },
                                        set: { if !$0 { sessions.expanded = nil } })) {
                TermFullScreen(context: context, deploymentID: deployment.id)
                    .environment(sessions)
                    .frame(minWidth: 900, idealWidth: 1100, minHeight: 600, idealHeight: 720)
            }
            #else
            VStack(alignment: .leading, spacing: 12) {
                if choice.isDatabase || choice.count > 1 { choice.pickers }
                Button { sessions.expanded = context.service.id } label: { glance(session) }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("terminal-glance")
                HStack(spacing: 12) {
                    TermStatus(session: session, mode: choice.mode)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if session.state.isOver {
                        SmallButton(title: "Reconnect", systemImage: "arrow.clockwise") { session.restart() }
                    }
                    SmallButton(title: "Open", systemImage: "arrow.up.left.and.arrow.down.right", primary: true) {
                        sessions.expanded = context.service.id
                    }
                    .accessibilityIdentifier("terminal-open")
                }
                .frame(minHeight: 36)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 12)
            .fullScreenCover(isPresented: Binding(get: { sessions.expanded == context.service.id },
                                                  set: { if !$0 { sessions.expanded = nil } })) {
                TermFullScreen(context: context, deploymentID: deployment.id)
                    .environment(sessions)
            }
            #endif
        } else {
            ScreenMessage(title: "Nothing is running", detail: "A terminal opens in the service's running container. Deploy it first.")
        }
    }

    /// The last lines of the session, or a prompt where none has started.
    private func glance(_ session: TermSession) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if session.preview.isEmpty {
                Text("$ _").foregroundStyle(Theme.fgSubtle)
            } else {
                ForEach(Array(session.preview.enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line).lineLimit(1)
                }
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .foregroundStyle(Theme.fg)
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .bottomLeading)
        .padding(12)
        .background(Theme.bgSubtle, in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.ui.footnote.weight(.semibold))
                .foregroundStyle(Theme.fgMuted)
                .padding(12)
        }
        .contentShape(.rect)
    }
}

/// The terminal with the whole screen: a slim bar (the service, where the session is, its choices),
/// the rest the terminal down to the keyboard.
struct TermFullScreen: View {
    let context: ServiceContext
    let deploymentID: UUID
    @Environment(TermSessions.self) private var sessions
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    #if os(macOS)
    /// The Mac's expanded terminal: the service and where its session is, the program and replica,
    /// Restart and Close at the top; the terminal under it with room on every side. ⌘W closes
    /// it, and Esc when the terminal isn't the one typed into.
    private var macBody: some View {
        let choice = TermChoice(context: context, sessions: sessions)
        let session = choice.session(deploymentID: deploymentID)
        let dark = colorScheme == .dark
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(context.service.name).ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg).lineLimit(1)
                TermStatus(session: session, mode: choice.mode)
                Spacer(minLength: 8)
                if choice.isDatabase || choice.count > 1 { choice.pickers.fixedSize() }
                DSButton(session.state.isOver ? "Reconnect" : "Restart", variant: session.state.isOver ? .secondary : .ghost,
                         size: .sm, icon: .refreshCw) { session.restart() }
                // Esc belongs to the shell (vim, less, a prompt): ⌘W closes, as it closes a window.
                DSIconButton(.x, label: "Close (⌘W)", size: .sm, iconSize: 18) { sessions.expanded = nil }
                    .keyboardShortcut("w", modifiers: .command)
            }
            .padding(.horizontal, 20)
            .frame(height: 56)
            .dsHairline(.bottom)
            TermHost(session: session)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(TermPalette.background(dark: dark))
        }
        .background(DS.surface)
        .onExitCommand { sessions.expanded = nil }
    }
    #endif

    private var iosBody: some View {
        let choice = TermChoice(context: context, sessions: sessions)
        let session = choice.session(deploymentID: deploymentID)
        return NavigationStack {
            TermHost(session: session)
                .background(TermPalette.background(dark: colorScheme == .dark).ignoresSafeArea())
                .overlay { if session.state != .open { banner(session) } }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(TermPalette.background(dark: colorScheme == .dark), for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close", systemImage: "xmark") { sessions.expanded = nil }
                    }
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            Text(context.service.name)
                                .font(.ui.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)
                            TermStatus(session: session, mode: choice.mode, font: .caption2)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) { menu(choice, session: session) }
                }
        }
        .sensoryFeedback(trigger: session.state) { _, new in
            switch new {
            case .open: .success
            case .failed: .error
            default: nil
            }
        }
    }

    /// Where the session is, over the terminal while it is not open: on its way, or over.
    @ViewBuilder
    private func banner(_ session: TermSession) -> some View {
        switch session.state {
        case .idle, .connecting:
            ProgressView().controlSize(.large)
        case .open:
            EmptyView()
        case .ended, .failed:
            VStack {
                Spacer()
                Button("Reconnect", systemImage: "arrow.clockwise") { session.restart() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(Theme.fg)
                    .foregroundStyle(Theme.bg)
                    .padding(.bottom, 24)
                    .accessibilityIdentifier("terminal-reconnect")
            }
        }
    }

    private func menu(_ choice: TermChoice, session: TermSession) -> some View {
        Menu {
            if choice.isDatabase {
                Picker("Program", selection: choice.modeBinding) {
                    Label("Database client", systemImage: "cylinder").tag(TermMode.db)
                    Label("Shell", systemImage: "terminal").tag(TermMode.shell)
                }
            }
            if choice.count > 1 {
                Picker("Replica", selection: choice.replicaBinding) {
                    ForEach(0..<choice.count, id: \.self) { i in Text("Replica \(i + 1)").tag(i) }
                }
            }
            Section {
                Button(session.state.isOver ? "Reconnect" : "Restart", systemImage: "arrow.clockwise") { session.restart() }
            }
            Section("Text size") {
                Button("Larger", systemImage: "textformat.size.larger") { session.setFontSize(session.view.font.pointSize + 1) }
                Button("Smaller", systemImage: "textformat.size.smaller") { session.setFontSize(session.view.font.pointSize - 1) }
                Button("Default size", systemImage: "textformat.size") { session.setFontSize(TermSession.defaultFontSize) }
            }
        } label: {
            Label("Terminal options", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("terminal-menu")
    }
}

/// Which program and replica a service's terminal runs, kept with the project's sessions so the
/// panel and the full screen agree.
@MainActor
struct TermChoice {
    let context: ServiceContext
    let sessions: TermSessions

    var isDatabase: Bool { context.service.kind == "database" }
    var count: Int { max(context.item.replicas?.count ?? 0, 1) }
    var mode: TermMode { sessions.modes[context.service.id] ?? (isDatabase ? .db : .shell) }
    /// A replica that went away when the service scaled down: back to the first one.
    var replica: Int {
        let picked = sessions.replicas[context.service.id] ?? 0
        return picked < count ? picked : 0
    }

    func session(deploymentID: UUID) -> TermSession {
        sessions.session(client: context.client, serviceID: context.service.id, environmentID: context.environmentID,
                         mode: mode, replica: replica, deploymentID: deploymentID)
    }

    var modeBinding: Binding<TermMode> {
        Binding(get: { mode }, set: { sessions.modes[context.service.id] = $0 })
    }

    var replicaBinding: Binding<Int> {
        Binding(get: { replica }, set: { sessions.replicas[context.service.id] = $0 })
    }

    /// The database's client or a shell, and which replica: each choice is a new session.
    var pickers: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { modePicker; replicaPicker }
            VStack(alignment: .leading, spacing: 10) { modePicker; replicaPicker }
        }
    }

    @ViewBuilder
    private var modePicker: some View {
        if isDatabase {
            Picker("Terminal kind", selection: modeBinding) {
                Text("Database client").tag(TermMode.db)
                Text("Shell").tag(TermMode.shell)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    @ViewBuilder
    private var replicaPicker: some View {
        if count > 1 {
            Picker("Replica", selection: replicaBinding) {
                ForEach(0..<count, id: \.self) { i in Text("Replica \(i + 1)").tag(i) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// Where a session is, in a line.
struct TermStatus: View {
    let session: TermSession
    let mode: TermMode
    var font: Font = .subheadline

    var body: some View {
        Text(text)
            #if os(macOS)
            .ds(DS.Text.body)
            .foregroundStyle(failed ? DS.danger : DS.fgMuted)
            .lineLimit(1)
            .truncationMode(.tail)
            #else
            .font(font)
            .foregroundStyle(failed ? Theme.danger : Theme.fgMuted)
            .lineLimit(2)
            #endif
            .accessibilityIdentifier("terminal-status")
    }

    private var failed: Bool {
        if case .failed = session.state { true } else { false }
    }

    private var text: String {
        switch session.state {
        case .idle: "Not open yet."
        case .connecting: "Connecting…"
        case .open: mode == .db ? "Connected to the database client." : "Connected to the container."
        case .ended(_, true): "This image has no shell."
        case .ended(let code?, false): "Session ended (exit code \(code))."
        case .ended(nil, false): "Session ended."
        case .failed(let message): message
        }
    }
}
