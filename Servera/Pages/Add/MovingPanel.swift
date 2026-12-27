import SwiftUI

/// "Moving from Railway", or from Dokploy (docs/design.md, "The map"): a pill over the top left of the map that says how
/// far the environment in view is, and opens to the steps; on a phone they are a sheet. It is there
/// until the move is finished.
struct MovingPanel: View {
    let project: ProjectModel
    @State private var follow: MoveFollow
    @Environment(LiveChanges.self) private var live: LiveChanges?
    @Environment(\.isWide) private var wide

    init(project: ProjectModel) {
        self.project = project
        _follow = State(initialValue: MoveFollow.of(project))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let migration = follow.migration, let move = follow.move {
                Group {
                    if wide { MovingCard(follow: follow, migration: migration, move: move) } else { MovingPill(follow: follow, migration: migration, move: move) }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
            }
        }
        .animation(.panel, value: follow.migration?.finishedAt == nil)
        .task { await follow.run(live) }
    }
}

/// The move of one project, read again while a window shows its map.
@MainActor
@Observable
final class MoveFollow {
    let project: ProjectModel
    private(set) var migration: Migration?
    /// Whether the installation copies what comes from Dokploy; one from before leaves that to the person.
    private(set) var copiesDokploy: Bool?
    /// Whether it can switch from Dokploy; one from before leaves the domains to the person too.
    private(set) var switchesDokploy: Bool?
    /// The command of each environment whose switch waits, for as long as it does. It holds a token that works once,
    /// which the installation does not keep: what was not made here can only be made anew.
    private var switchCommands: [UUID: SwitchCommand] = [:]
    /// When the switch began that was cancelled here: it notices a moment later.
    private(set) var cancelled: Date?
    /// The services of each environment of the move, when it has several.
    private var elsewhere: [UUID: [CanvasService]] = [:]
    /// A reading that began before a change was made says how things were.
    @ObservationIgnored private var turn = 0
    /// Whether the steps are open; kept for the next time.
    var open: Bool { didSet { UserDefaults.standard.set(open, forKey: key) } }
    private var key: String { "move-open-\(project.id.uuidString)" }

    /// The projects seen lately: coming back to a map shows its pill at once.
    private static var seen: [UUID: MoveFollow] = [:]

    static func of(_ project: ProjectModel) -> MoveFollow {
        if let found = seen[project.id], found.project === project { return found }
        let new = MoveFollow(project)
        seen[project.id] = new
        return new
    }

    private init(_ project: ProjectModel) {
        self.project = project
        open = UserDefaults.standard.bool(forKey: "move-open-\(project.id.uuidString)")
    }

    private var path: String { "/projects/\(project.id.uuidString.lowercased())/migration" }

    /// The steps of the environment in view, until the move is finished.
    var move: Move? {
        guard let migration, migration.finishedAt == nil, let env = migration.environments.first(where: { $0.environmentId == project.environmentID }),
              let services = project.services else { return nil }
        guard let move = read(env, services) else { return nil }
        return move.current.id == .finish && !knowsOthers ? nil : move.with(others)
    }

    /// Every environment of the move was read: before that nobody knows whether it is over.
    private var knowsOthers: Bool {
        guard let all = migration?.environments, all.count > 1 else { return migration != nil }
        let here = project.environments.filter { e in all.contains { $0.environmentId == e.id } }
        return !here.isEmpty && here.allSatisfy { $0.id == project.environmentID || elsewhere[$0.id] != nil }
    }

    private func read(_ env: MoveEnvironment, _ services: [CanvasService]) -> Move? {
        Move(env, services, from: migration?.from ?? .railway, switches: switchesDokploy == true)
    }

    /// The other environments of the move, each read with its own services. One that was deleted here is left out.
    private var others: [Move.Other] {
        (migration?.environments ?? []).compactMap { env in
            guard env.environmentId != project.environmentID, let here = project.environments.first(where: { $0.id == env.environmentId }),
                  let services = elsewhere[here.id], let move = read(env, services) else { return nil }
            return Move.Other(id: here.id, name: here.name, move: move)
        }
    }

    private func readOthers() async {
        guard let migration, migration.finishedAt == nil, migration.environments.count > 1 else { return }
        // The one in view too: another may come into view.
        for env in migration.environments where project.environments.contains(where: { $0.id == env.environmentId }) {
            let canvas: Canvas? = try? await project.client.get("/projects/\(project.id.uuidString)/canvas", query: ["environment": env.environmentId.uuidString])
            if let canvas { elsewhere[env.environmentId] = canvas.services }
        }
    }

    private func read() async {
        let turn = turn
        do {
            let read: Migration = try await project.client.get(path)
            // What was imported since says so itself; an import from before it does on no installation.
            if read.from == .dokploy, read.finishedAt == nil, copiesDokploy != true {
                let says = read.environments.contains { $0.services.contains { $0.container != nil } }
                copiesDokploy = says ? true : await project.client.knows("\(path)/command") ?? copiesDokploy
            }
            if read.from == .dokploy, read.finishedAt == nil, switchesDokploy != true {
                // An installation that cannot switch has no switch to tell of, nor one that copies nothing.
                let says = read.environments.contains { $0.cutover != nil }
                switchesDokploy = says ? true : copiesDokploy == false ? false : await project.client.switchesDokploy() ?? switchesDokploy
            }
            if turn == self.turn { take(read) }
        } catch let error as APIError where error.status == 404 { if turn == self.turn { take(nil) } } catch {}
    }

    private func take(_ new: Migration?) {
        migration = new
        switchCommands = switchCommands.filter { of, _ in new?.environments.contains { $0.environmentId == of && $0.cutover?.waitsForCommand == true } == true }
    }

    func run(_ live: LiveChanges?) async {
        while !Task.isCancelled {
            await read()
            await readOthers()
            let busy = migration.map { $0.finishedAt == nil && ($0.environments.contains(where: \.isBusy) || !knowsOthers) } == true
            if busy { try? await Task.sleep(for: .seconds(2)) } else { await LiveChanges.wait(live, seconds: 15, project: project.id) }
        }
    }

    // MARK: Changing. Each answer is the whole move.

    private struct Token: Encodable, Sendable { var serviceId: UUID?; var token: String? }

    private func change(_ what: String, of environment: UUID? = nil, _ body: some Encodable & Sendable) async throws {
        let query = environment.map { ["environment": $0.uuidString] } ?? project.query
        let answer: Migration = try await project.client.call("POST", "\(path)/\(what)", query: query, body: body)
        turn += 1
        withAnimation(.panel) { take(answer) }
    }

    /// All databases, or only some.
    func copy(only: [UUID] = [], token: String? = nil) async throws {
        if only.isEmpty { return try await change("copy", Token(token: token)) }
        for id in only { try await change("copy", Token(serviceId: id, token: token)) }
    }

    /// A command as the installation gives it, once. It holds a token: that of a copy is in its dialog and nowhere else.
    struct Command: Decodable, Sendable { let command: String; let expiresAt: Date }

    /// The command that sends the data of these services here, run on Dokploy's server. It takes the place of the one before it.
    func command(for services: [UUID]) async throws -> Command {
        struct Body: Encodable, Sendable { let serviceIds: [UUID] }
        return try await command(Body(serviceIds: services))
    }

    private func command(_ body: some Encodable & Sendable) async throws -> Command {
        let made: Command = try await project.client.call("POST", "\(path)/command", query: project.query, body: body)
        turn += 1
        // The steps wait for it from now on.
        Task { await read() }
        return made
    }

    struct SwitchCommand {
        /// One was out already when this was asked for.
        let again: Bool
        /// Neither of the two while it is made.
        var made: Command?
        var failure: String?
    }

    /// That of the environment in view.
    var switchCommand: SwitchCommand? { project.environmentID.flatMap { switchCommands[$0] } }
    /// The command that was made here is not the last one.
    var hasNewerCommand: Bool { switchCommand?.made.map { move?.env.replaces($0.expiresAt) == true } == true }
    /// The one that is out was made elsewhere, so it can only be made anew.
    var makesNewCommand: Bool { move?.env.command != nil && (switchCommand?.made == nil || hasNewerCommand) }

    /// The one that was made here, or another where there is none to show.
    func showSwitchCommand() {
        if let shown = switchCommand, shown.failure == nil, !hasNewerCommand { return }
        Task { await makeSwitchCommand() }
    }

    /// It sends everything, so it names no services.
    func makeSwitchCommand() async {
        struct Everything: Encodable, Sendable {}
        guard let env = move?.env else { return }
        // Another environment may be in view by the time it is made.
        let id = env.environmentId
        switchCommands[id] = SwitchCommand(again: env.command != nil)
        do {
            let made = try await command(Everything())
            withAnimation(.panel) { switchCommands[id]?.made = made }
        } catch { withAnimation(.panel) { switchCommands[id]?.failure = error.localizedDescription } }
    }

    func moveBack(token: String?) async throws { try await change("move-back", Token(token: token)) }
    /// Ends a switch from Dokploy that waits or copies; it then puts back what it did.
    func cancelSwitch() async throws {
        let began = move?.env.cutover?.startedAt
        try await change("move-back", Token())
        cancelled = began
    }
    func finish() async throws { try await change("finish", Token()) }

    func plan(of environment: UUID) async throws -> SwitchPlan { try await project.client.get("\(path)/cutover", query: ["environment": environment.uuidString]) }

    /// Without `copy` what was written on Dokploy since the last one stays there.
    func begin(_ plan: SwitchPlan, of environment: UUID? = nil, pause: Bool, copy: Bool = true, token: String?) async throws {
        struct Body: Encodable, Sendable { let pause: Bool; let skipCopy: Bool?; let hashes: [String: String]; let token: String? }
        if let id = environment ?? project.environmentID { switchCommands[id] = nil }
        try await change("cutover", of: environment, Body(pause: pause && !plan.apps.isEmpty, skipCopy: copy ? nil : true, hashes: plan.reviewed, token: token))
    }
}

extension APIClient {
    /// Whether this installation can switch from Dokploy (ADR 0125 in the main repository); nil when it did not say.
    /// The command of a switch asks there whether it may read: without its token the answer is that the switch is gone,
    /// and an installation from before it knows no such address. It says so to everyone, where the plan of a switch
    /// is for an administrator only.
    func switchesDokploy() async -> Bool? {
        do { _ = try await data(at: "/api/move/switch") } catch let error as APIError {
            switch error.status {
            case 410: return true
            case 404: return false
            default: break
            }
        } catch {}
        return nil
    }
}

// MARK: - The pill and what it opens to

private struct MovingTitle: View {
    let from: MoveSource
    let move: Move
    /// Closed, it wears the mark of the step it is at.
    let marked: Bool

    var body: some View {
        HStack(spacing: 10) {
            if marked, let tone = move.tone { StepMark(state: .now, tone: tone).transition(.scale.combined(with: .opacity)) }
            Text("Moving from \(from.name)").type(.body, .semibold).foregroundStyle(.fg)
            Text("\(move.done) of \(move.steps.count)").type(.body).monospacedDigit().foregroundStyle(.fgMuted).contentTransition(.numericText())
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

private struct MovingCard: View {
    @Bindable var follow: MoveFollow
    let migration: Migration
    let move: Move
    @State private var asks = MoveAsks()
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Corner.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button { fold(!follow.open) } label: {
                    HStack(spacing: 8) {
                        MovingTitle(from: migration.from, move: move, marked: !follow.open)
                        if follow.open { Spacer(minLength: 0) }
                    }
                    .padding(.leading, 16)
                    .frame(height: 40)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(follow.open ? "Open" : "Closed")
                .accessibilityIdentifier("moving")
                if follow.open {
                    MoveMenu(follow: follow, migration: migration, move: move, asks: asks).transition(.opacity)
                }
                Button { fold(!follow.open) } label: {
                    Icon(.chevronDown, size: 16).foregroundStyle(.fgMuted).rotationEffect(.degrees(follow.open ? 180 : 0))
                        .padding(.leading, 8).padding(.trailing, 14).frame(height: 40).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
            if follow.open {
                ViewThatFits(in: .vertical) {
                    steps
                    ScrollView { steps }.scrollBounceBehavior(.basedOnSize)
                }
                .environment(\.ground, .pane)
                .transition(.opacity)
            }
        }
        .frame(width: follow.open ? 340 : nil, alignment: .topLeading)
        .fixedSize(horizontal: true, vertical: false)
        .clipShape(shape)
        .background { shape.fill(.surface2).opacity(hovered && !follow.open ? 0.7 : 0) }
        .glass(in: shape)
        .contentShape(shape)
        .onHover { hovered = $0 }
        .animation(.press, value: hovered)
        #if os(macOS)
        .onExitCommand { if follow.open { fold(false) } }
        #endif
        .modifier(MoveQuestions(follow: follow, migration: migration, move: move, asks: asks))
        #if DEBUG
        .onAppear { if MoveAsks.shown != nil { follow.open = true } }
        #endif
        // Below what fades out under the bar, and clear of the pill of changes at the foot of the map.
        .padding(.top, 8)
        .padding(.bottom, 96)
    }

    private var steps: some View {
        MoveSteps(follow: follow, migration: migration, move: move, asks: asks).padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 14)
    }

    private func fold(_ open: Bool) { withAnimation(.panel) { follow.open = open } }
}

/// On a phone the steps are a sheet of their own.
private struct MovingPill: View {
    let follow: MoveFollow
    let migration: Migration
    let move: Move
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            HStack(spacing: 8) {
                MovingTitle(from: migration.from, move: move, marked: true)
                Icon(.chevronRight, size: 16).foregroundStyle(.fgMuted)
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .frame(height: Size.target)
            .glass()
            .contentShape(.capsule)
        }
        .buttonStyle(PillPress())
        // It floats, as the system's bars do, and grows as little as they do.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityIdentifier("moving")
        .dialog(isPresented: $shown) { StepsSheet(follow: follow) }
        #if DEBUG
        .onAppear { if MoveAsks.shown != nil { shown = true } }
        #endif
    }

    private struct PillPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.press, value: configuration.isPressed)
        }
    }
}

/// Reads the move itself: a sheet keeps what it was opened with.
private struct StepsSheet: View {
    let follow: MoveFollow
    @State private var asks = MoveAsks()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let migration = follow.migration, let move = follow.move {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Moving from \(migration.from.name)").type(.title, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                        Text("\(move.done) of \(move.steps.count)").type(.body).monospacedDigit().foregroundStyle(.fgMuted).contentTransition(.numericText())
                    }
                    Spacer(minLength: 0)
                    MoveMenu(follow: follow, migration: migration, move: move, asks: asks)
                    IconButton(.x, "Close", size: 20) { dismiss() }
                }
                .padding(.trailing, -8)
                MoveSteps(follow: follow, migration: migration, move: move, asks: asks)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(MoveQuestions(follow: follow, migration: migration, move: move, asks: asks))
        } else {
            Color.clear.frame(height: 1).onAppear { dismiss() }
        }
    }
}

// MARK: - What can be done with it

@MainActor
@Observable
final class MoveAsks {
    enum Question: String, Identifiable { case copy, back, finish; var id: Self { self } }
    /// What a command for Dokploy's server is to send: what is missing here, or all of it.
    enum Command: String, Identifiable { case missing, all; var id: Self { self } }
    var switching = false
    /// Of the other environments alone: the one in view is here.
    var rest = false
    /// The command that a switch waits for.
    var running = false
    var question: Question?
    var command: Command?

    #if DEBUG
    /// `-show moving` opens the steps, `-show move-switch` also the switch, `-show move-command` the command for Dokploy's server.
    static var shown: String? { UserDefaults.standard.string(forKey: "show").flatMap { ["moving", "move-switch", "move-command"].contains($0) ? $0 : nil } }
    #endif
}

/// Who may do what: a switch also changes DNS through the installation's Cloudflare account.
@MainActor
private struct MoveRights {
    let switches: Bool
    let manages: Bool
    init(_ session: Session) { switches = session.isAdmin; manages = session.isAdmin || session.isWorkspaceAdmin }
}

/// What else can be done with the move, whichever step it is at.
private struct MoveMenu: View {
    let follow: MoveFollow
    let migration: Migration
    let move: Move
    let asks: MoveAsks
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL

    var body: some View {
        let rights = MoveRights(session), acting = move.env.cutover?.acts == true, now = move.current.id
        let last = move.steps.first { $0.id == .switch }, dokploy = move.from == .dokploy
        // The step waits on for records that are changed by hand.
        let switched = move.env.cutover?.state == "switched" || last?.state == .done
        // The step has no button while something runs, though its command may have been broken off.
        let broken = rights.manages && dokploy && !acting && move.data.contains { $0.state == "running" }
        let again = rights.manages && !acting && !switched && !move.data.isEmpty && (now != .data || (dokploy && move.data.contains { $0.state == "done" }))
        if now != .finish || again {
            Menu {
                // Past a service that will not run, or data that will not copy. One that did not end well is moved back first.
                if rights.switches, move.env.canSwitch, !move.domains.isEmpty, move.startedEmpty.isEmpty, last?.state == .later { Button("Switch Now…") { asks.switching = true } }
                if broken { Button("New Command…") { asks.command = .missing } }
                if again { Button(move.data.contains { $0.state != "none" } ? "Copy the Data Again…" : "Copy the Data First…") { if dokploy { asks.command = .all } else { asks.question = .copy } } }
                if now != .finish { Button("Open on \(migration.from.name)") { if let there = migration.address { openURL(there) } } }
                if rights.manages, !acting, now != .finish {
                    Divider()
                    Button("Finish…") { asks.question = .finish }
                }
            } label: {
                Icon(.ellipsis, size: 18).foregroundStyle(.fgMuted).frame(width: Size.smallButton, height: Size.smallButton).contentShape(.circle)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(QuietRound())
            .fixedSize()
            .accessibilityLabel("More")
        }
    }
}

private struct MoveQuestions: ViewModifier {
    let follow: MoveFollow
    let migration: Migration
    let move: Move
    @Bindable var asks: MoveAsks

    func body(content: Content) -> some View {
        content
            #if DEBUG
            .task {
                guard MoveAsks.shown != "moving", MoveAsks.shown != nil, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                if MoveAsks.shown == "move-switch" { asks.switching = true } else if move.env.cutover?.waitsForCommand == true { asks.running = true } else { asks.command = .missing }
            }
            #endif
            .dialog(isPresented: $asks.switching, size: .large) {
                SwitchDialog(follow: follow, several: migration.environments.count > 1, rest: false)
            }
            .dialog(isPresented: $asks.rest, size: .large) { SwitchDialog(follow: follow, several: true, rest: true) }
            .dialog(isPresented: $asks.running, size: .large) { SwitchCommandDialog(follow: follow) }
            .dialog(item: $asks.command, size: .large) { MoveCommandDialog(follow: follow, what: $0) }
            .dialog(item: $asks.question, size: .small) { question in
                switch question {
                case .copy: CopyQuestion(follow: follow, hasToken: migration.hasToken, move: move)
                case .back: MoveBackQuestion(follow: follow, hasToken: migration.hasToken, move: move)
                case .finish: FinishQuestion(follow: follow, name: migration.name, from: migration.from, move: move)
                }
            }
    }
}

private struct CopyQuestion: View {
    let follow: MoveFollow
    let hasToken: Bool
    let move: Move
    @State private var token = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let again = move.data.contains { $0.state != "none" }
        TokenQuestionFrame(title: again ? "Copy the Data Again?" : "Copy the Data?",
                           text: "Replaces what is in \(ImportWords.names(move.data.map(\.name), max: 5)) here. A backup is taken first.",
                           action: "Copy", from: move.from, asks: !hasToken, token: $token) {
            try await follow.copy(token: token.said)
            dismiss()
        }
    }
}

private struct MoveBackQuestion: View {
    let follow: MoveFollow
    let hasToken: Bool
    let move: Move
    @State private var token = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let co = move.env.cutover, paused = !(co?.stopped ?? []).isEmpty, from = move.from.name
        let there = (co?.domains ?? []).filter(\.switched).compactMap(\.hostname), hand = (co?.domains ?? []).filter { $0.mode == "manual" }.compactMap(\.hostname)
        let first = there.isEmpty ? "Starts the apps on \(from) again." : "Points \(ImportWords.names(there)) back to \(from)\(paused ? " and starts the apps there again" : "")."
        let last = hand.isEmpty ? "" : " The \(hand.count > 1 ? "records" : "record") of \(ImportWords.names(hand)) \(hand.count > 1 ? "are" : "is") yours to change back."
        let saved = paused && move.from == .dokploy ? " Apps with several replicas or Swarm settings start with the settings saved there, also those never deployed." : ""
        TokenQuestionFrame(title: "Move Back to \(from)?", text: "\(first)\(saved) What was written here since the switch stays here.\(last)",
                           action: "Move Back", from: move.from, asks: paused && !hasToken, token: $token) {
            try await follow.moveBack(token: token.said)
            dismiss()
        }
    }
}

private struct FinishQuestion: View {
    let follow: MoveFollow
    let name: String
    let from: MoveSource
    let move: Move
    @Environment(\.dismiss) private var dismiss
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let elsewhere = move.elsewhere
        let first = elsewhere.isEmpty ? "" : "Visitors of \(ImportWords.names(elsewhere)) still go to \(from.name). "
        QuestionFrame("Finish the Move?", text: "\(first)These steps\(move.env.cutover?.canMoveBack == true ? " and Move Back" : "") go away\(from == .railway ? ", and Servera forgets the Railway token" : ""). \(name) stays on \(from.name) until you remove it.",
                      action: "Finish", danger: false) {
            try await follow.finish()
            dismiss()
            toasts.show("The move from \(from.name) is finished")
        }
    }
}

/// A question that needs the token again when the kept one is gone.
private struct TokenQuestionFrame: View {
    let title: String
    let text: String
    let action: String
    let from: MoveSource
    let asks: Bool
    @Binding var token: String
    let perform: () async throws -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if asks {
            DialogFrame(title, text: text) {
                MoveTokenField(from: from, token: $token, note: from.tokenNote, focusesFirst: true)
            } footer: { footer }
        } else {
            DialogFrame(title, text: text) {} footer: { footer }
        }
    }

    @ViewBuilder
    private var footer: some View {
        Button("Cancel") { dismiss() }.dialogButton(leaves: true)
        WorkButton(action, .primary, action: perform).dialogButton().disabled(asks && from == .railway && token.isBlank).keyboardShortcut(.defaultAction)
    }
}

extension String {
    /// Nil when there is nothing in it.
    var said: String? {
        let s = trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

// MARK: - The steps

private struct MoveSteps: View {
    let follow: MoveFollow
    let migration: Migration
    let move: Move
    let asks: MoveAsks
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Letters so large that a step's result goes under its name.
    private var large: Bool { typeSize.isAccessibilitySize }
    private var rights: MoveRights { MoveRights(session) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(move.steps) { step in
                HStack(alignment: .top, spacing: 10) {
                    StepMark(state: step.state, tone: step.state == .now ? move.tone : nil).frame(width: 16, height: line)
                    VStack(alignment: .leading, spacing: 0) {
                        (large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 16))) {
                            Text(step.title).type(.body, step.state == .now ? .medium : .regular).foregroundStyle(step.state == .now ? .fg : .fgMuted).lineLimit(large ? nil : 1)
                            if !large { Spacer(minLength: 0) }
                            if step.id == .switch, step.state == .now, move.env.cutover?.state == "running", let since = move.env.cutover?.startedAt {
                                Elapsed(since: since).type(.caption).foregroundStyle(.fgMuted)
                            } else if let result = step.result { StepResult(result: result) }
                        }
                        .frame(minHeight: line)
                        if step.state == .now {
                            VStack(alignment: .leading, spacing: 0) { details(step.id) }
                                .type(.caption)
                                .foregroundStyle(.fgMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.bottom, 12)
                                .transition(.opacity)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
        .animation(.panel, value: move.current.id)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "servera-service", let id = UUID(uuidString: url.host() ?? "") else { return .systemAction }
            open(id, url.pathComponents.count > 1 ? .settings : .overview, section: url.pathComponents.count > 1 ? url.lastPathComponent : nil)
            return .handled
        })
    }

    /// The height of one line; a finger's is a little more.
    private var line: CGFloat { wide ? 32 : 40 }

    /// On a phone the sheet goes first.
    private func open(_ service: UUID, _ place: ServicePlace = .overview, section: String? = nil) {
        if !wide { dismiss() }
        route.open(service: service, at: place, section: section)
    }

    @ViewBuilder
    private func details(_ step: Move.Kind) -> some View {
        switch step {
        case .bring: EmptyView()
        case .data: data
        case .services: health
        case .switch: switchover
        case .others: others
        case .finish: finish
        }
    }

    // MARK: The other environments

    @ViewBuilder
    private var others: some View {
        proxyOff.padding(.bottom, 4)
        VStack(spacing: 0) {
            ForEach(move.others) { other in
                Button {
                    if !wide { dismiss() }
                    route.go { $0.environment = other.id }
                } label: {
                    HStack(spacing: 8) {
                        Text(other.name).foregroundStyle(.fg).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(other.word).foregroundStyle(other.failed ? .danger : .fgMuted).lineLimit(1)
                        Icon(.chevronRight, size: 14).foregroundStyle(.fgSubtle)
                    }
                    .frame(minHeight: wide ? 28 : 40)
                    .contentShape(.rect)
                }
                .buttonStyle(PartPress())
            }
        }
        let stands = move.env.cutover?.canMoveBack == true
        if rights.switches, !move.along.isEmpty || stands {
            actions {
                if !move.along.isEmpty {
                    Button(move.along.contains { !$0.move.domains.isEmpty } ? "Switch…" : "Copy…") { asks.rest = true }.buttonStyle(.pill(.primary, .small))
                }
                if stands { back(.secondary) }
            }
        }
    }

    /// The switch stands without Cloudflare's proxy, so a proxy that stayed off is told, not undone.
    @ViewBuilder
    private var proxyOff: some View {
        if !move.withoutProxy.isEmpty {
            Text(AttributedString("Cloudflare’s proxy could not be turned back on for ")
                + sentence(move.withoutProxy.map { ($0.domain.hostname, "servera-service://\($0.service.uuidString)/networking") })).foregroundStyle(.warning).tint(Ink.fg.color())
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Data

    @ViewBuilder
    private var data: some View {
        let failed = move.data.filter { $0.state == "failed" }, running = move.data.contains { $0.state == "running" }
        // Of many, those that are here already need one line together.
        let here = move.data.count { $0.state == "done" }, together = move.data.count > 5 && here > 1
        let waiting = move.waiting && !running && failed.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            if move.data.contains(where: { $0.state != "none" }) {
                ForEach(move.data.filter { !together || $0.state != "done" }) { d in
                    Button { open(d.service) } label: {
                        StepPart(state: d.state, name: d.name, note: d.state == "failed" ? d.error ?? "It could not be copied" : nil, since: d.state == "running" ? d.since : nil)
                    }
                    .buttonStyle(PartPress())
                }
                if together { StepPart(state: "done", name: "\(here) copied") }
            } else if !waiting {
                Text(ImportWords.names(move.data.map(\.name), max: 4)).fixedSize(horizontal: false, vertical: true)
            }
            if waiting { Text("Waiting for the command on Dokploy’s server").fixedSize(horizontal: false, vertical: true) }
            if rights.manages, !running {
                actions {
                    if move.from == .dokploy {
                        Button(waiting ? "New Command…" : failed.isEmpty ? "Copy…" : "Try Again…") { asks.command = .missing }.buttonStyle(.pill(waiting ? .secondary : .primary, .small))
                    } else if migration.hasToken {
                        // Nothing of it is here yet, so there is nothing to warn of; only a missing token is asked for.
                        WorkButton(failed.isEmpty ? "Copy" : "Try Again", .primary, .small) { try await follow.copy(only: failed.map(\.service)) }
                    } else {
                        Button(failed.isEmpty ? "Copy" : "Try Again") { asks.question = .copy }.buttonStyle(.pill(.primary, .small))
                    }
                }
            }
        }
    }

    // MARK: Services

    @ViewBuilder
    private var health: some View {
        if move.problems.isEmpty {
            Text("\(move.well) of \(move.all) online").monospacedDigit().contentTransition(.numericText())
        } else {
            // As a sentence, each name a way to its service.
            let said = move.problems.count > 4 ? Array(move.problems.prefix(3)) : move.problems
            let more = move.problems.count - said.count
            Text(sentence(said.map { ($0.service.name, "servera-service://\($0.id.uuidString)") }, more: more)
                + AttributedString(" \(move.problems.count > 1 ? "are" : "is") not online")).tint(Ink.fg.color())
            // An app may need its data to start.
            if rights.manages, move.from == .dokploy, !move.data.isEmpty, move.data.allSatisfy({ $0.state == "none" }) {
                actions { Button("Copy the Data First…") { asks.command = .all }.buttonStyle(.pill(.secondary, .small)) }
            }
        }
    }

    // MARK: The switch

    @ViewBuilder
    private var switchover: some View {
        let co = move.env.cutover, left = move.leftByHand
        if let co, co.acts { acting(co) } else if !left.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Change \(left.count > 1 ? "these records" : "this record") at your DNS provider")
                VStack(spacing: 0) {
                    ForEach(left) { d in
                        Button { open(d.service, .settings, section: "networking") } label: {
                            HStack(spacing: 8) {
                                Text(d.domain.hostname).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                Text(ImportWords.dns(d.domain.dns?.state, d.domain.dns?.provider)).lineLimit(1)
                                Icon(.chevronRight, size: 14).foregroundStyle(.fgSubtle)
                            }
                            .frame(minHeight: wide ? 28 : 40)
                            .contentShape(.rect)
                        }
                        .buttonStyle(PartPress())
                    }
                }
            }
            if rights.switches, co?.canMoveBack == true { actions { back(.secondary) } }
        } else {
            let failed = co?.state == "failed", stuck = failed && co?.canMoveBack == true, empty = move.startedEmpty
            // Nothing to look into first after a Cancel: it goes on as before the switch.
            let wrong = failed && co?.isCancelled != true, goes = rights.switches && empty.isEmpty
            let tries = !move.domains.isEmpty && !stuck && (move.from == .railway || !wrong)
            Text(said(co)).fixedSize(horizontal: false, vertical: true)
            if !empty.isEmpty { Text(startedWithout(empty, domains: !move.domains.isEmpty)).fixedSize(horizontal: false, vertical: true).padding(.top, 6) }
            if goes || tries {
                actions {
                    if goes, stuck { back(.primary) } else if goes {
                        Button(wrong ? "Try Again…" : move.domains.isEmpty ? "Copy…" : "Switch…") { asks.switching = true }.buttonStyle(.pill(.primary, .small))
                    }
                    if tries { TryFirst(move: move, installation: follow.project.installation) }
                }
            }
            if rights.manages, !rights.switches, empty.isEmpty { Text("An administrator of this Servera can switch").padding(.top, 8) }
        }
    }

    /// A switch, or Move Back, while it runs.
    @ViewBuilder
    private func acting(_ co: MoveEnvironment.Cutover) -> some View {
        let back = co.puttingBack, at = ImportWords.names(move.env.copyingNow, max: 2)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(co.steps) { step in
                // What a person cancelled did not go wrong.
                StepPart(state: step.state, name: step.title, note: step.state == "failed" && !co.isCancelled ? step.detail : nil,
                         value: step.id == "copy" && step.state == "running" && !back ? at : nil, calm: co.isCancelled)
            }
        }
        if co.state == "running", !back { MoveOthers(names: co.others ?? []).padding(.top, 6) }
        if back, co.stopped?.isEmpty == false { Text("Starting the apps on \(move.from.name) again").padding(.top, 6) }
        // Until the data is here it can still be broken off, with nothing changed.
        if rights.switches, !back, co.steps.contains(where: { $0.id == "command" }), co.steps.contains(where: { $0.id == "copy" && $0.state != "done" }) {
            actions {
                if co.steps.contains(where: { $0.id == "command" && $0.state == "running" }) {
                    Button(follow.makesNewCommand ? "New Command…" : "Show the Command…") { asks.running = true }.buttonStyle(.pill(.primary, .small))
                }
                WorkButton("Cancel", .secondary, .small, goesOn: co.startedAt != nil && follow.cancelled == co.startedAt) { try await follow.cancelSwitch() }
            }
        }
    }

    /// Imported before its data could be copied.
    private func startedWithout(_ services: [CanvasService], domains: Bool = false) -> String {
        "\(ImportWords.names(services.map(\.service.name), max: 4)) started without \(services.count > 1 ? "their" : "its") data: "
            + (follow.switchesDokploy == true ? "import the project again, or copy it\(domains ? " and point the domains here" : "") yourself" : "copy it yourself, or import the project again")
    }

    private func said(_ co: MoveEnvironment.Cutover?) -> String {
        if co?.state == "failed" { return co?.error ?? "The switch did not go through" }
        if co?.state == "moved-back", let at = co?.finishedAt { return "Moved back \(Format.ago(at))" }
        return move.domains.isEmpty ? "So that nothing written on \(move.from.name) since is lost" : "Visitors still go to \(move.from.name)"
    }

    private func back(_ kind: PillStyle.Kind) -> some View { Button("Move Back…") { asks.question = .back }.buttonStyle(.pill(kind, .small)) }

    // MARK: The end

    @ViewBuilder
    private var finish: some View {
        VStack(alignment: .leading, spacing: 6) {
            proxyOff
            let empty = follow.copiesDokploy == false ? [] : move.startedEmpty
            if !empty.isEmpty { Text(startedWithout(empty)).padding(.bottom, 2) }
            if move.env.cutover?.state == "switched" { MoveOthers(names: move.env.cutover?.others ?? []).padding(.bottom, 2) }
            Text(AttributedString("\(yours)Once \(migration.environments.count > 1 ? "every environment" : "everything") works here, remove ")
                + name(migration.name, migration.address) + AttributedString(" on \(migration.from.name)\(migration.from == .railway ? " so that it stops billing" : "")")).tint(Ink.fg.color())
        }
        .fixedSize(horizontal: false, vertical: true)
        if rights.manages {
            actions {
                Button("Finish…") { asks.question = .finish }.buttonStyle(.pill(.primary, .small))
                if rights.switches, move.env.cutover?.canMoveBack == true { back(.secondary) }
            }
        }
    }

    /// What a move from Dokploy leaves to the person where the installation cannot switch.
    private var yours: String {
        guard move.from == .dokploy, follow.switchesDokploy != true else { return "" }
        if follow.copiesDokploy == false { return "Copy the data with a dump and point the domains here yourself. " }
        return move.domains.isEmpty ? "" : "Point the domains here yourself. "
    }

    // MARK: Parts

    private func actions(@ViewBuilder _ content: () -> some View) -> some View { HStack(spacing: 8, content: content).padding(.top, 10) }

    /// A name in a sentence that leads to what it names.
    private func name(_ text: String, _ url: URL?) -> AttributedString {
        var out = AttributedString(text)
        out.link = url
        out.underlineStyle = .single
        return out
    }

    private func sentence(_ names: [(String, String)], more: Int = 0) -> AttributedString {
        var out = AttributedString()
        for (i, one) in names.enumerated() {
            if i > 0 { out += AttributedString(i == names.count - 1 && more == 0 ? " and " : ", ") }
            out += name(one.0, URL(string: one.1))
        }
        return more > 0 ? out + AttributedString(" and \(more) more") : out
    }
}

/// The services on the addresses they have here: their own domains still lead to where they come from.
private struct TryFirst: View {
    let move: Move
    let installation: Installation
    @Environment(\.openURL) private var openURL

    var body: some View {
        let here = move.triable(installation)
        if here.count == 1 {
            Button { openURL(here[0].url) } label: {
                HStack(spacing: 6) { Text("Try It First"); Icon(.arrowUpRight, size: 14).foregroundStyle(.fgMuted) }
            }
            .buttonStyle(.pill(.secondary, .small))
        } else if !here.isEmpty {
            Menu {
                ForEach(here, id: \.id) { s in Button(s.name) { openURL(s.url) } }
            } label: {
                HStack(spacing: 6) { Text("Try It First"); Icon(.chevronDown, size: 14).foregroundStyle(.fgMuted) }
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.pill(.secondary, .small))
            .fixedSize()
        }
    }
}

/// Done, where it stands, or still to come: a check or a dot.
private struct StepMark: View {
    let state: Move.State
    var tone: Tone?
    var small = false
    /// The check draws itself for whoever saw it happen.
    @State private var seen = false

    var body: some View {
        ZStack {
            if state == .done {
                if seen { DrawnCheck(size: small ? 14 : 16).foregroundStyle(.success) } else { Icon(.check, size: small ? 14 : 16).foregroundStyle(.success) }
            } else {
                Circle()
                    .fill(state == .later ? Ink.borderStrong : tone == .danger ? .danger : tone == .warning ? .warning : .fg)
                    .frame(width: small ? 6 : 8, height: small ? 6 : 8)
                    .modifier(Breathing(on: state == .now && tone == .warning))
            }
        }
        .onChange(of: state) { seen = true }
        .accessibilityHidden(true)
    }
}

/// What came of a step, or when it was; the numbers behind it for whoever points at it or presses it.
private struct StepResult: View {
    let result: Move.Result
    @State private var shown = false

    var body: some View {
        if let said = result.text ?? result.at.map({ Format.ago($0) }) {
            let line = Text(said).type(.caption).foregroundStyle(result.warns ? .warning : .fgMuted).lineLimit(1).truncationMode(.middle)
            if result.detail.isEmpty { line } else {
                Button { shown.toggle() } label: { line.contentShape(.rect) }
                    .buttonStyle(.plain)
                    .help(result.detail.prefix(10).joined(separator: "\n"))
                    .popover(isPresented: $shown) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(result.detail.prefix(10), id: \.self) { Text($0).type(.caption).monospacedDigit().foregroundStyle(.fg) }
                            if result.detail.count > 10 { Text("and \(result.detail.count - 10) more").type(.caption).foregroundStyle(.fgMuted) }
                        }
                        .padding(16)
                        .presentationCompactAdaptation(.popover)
                    }
            }
        }
    }
}

/// One of several things a step is made of.
private struct StepPart: View {
    /// none, pending, skipped, running, failed or done.
    let state: String
    let name: String
    var note: String?
    var since: Date?
    /// What it is at right now.
    var value: String?
    /// It ended because somebody wanted that.
    var calm = false
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let at: Move.State = state == "done" ? .done : ["running", "failed"].contains(state) ? .now : .later
        let line: CGFloat = wide ? 28 : 34
        HStack(alignment: .top, spacing: 8) {
            StepMark(state: at, tone: state == "failed" && !calm ? .danger : .warning, small: true).frame(width: 16, height: line)
            VStack(alignment: .leading, spacing: 0) {
                (large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))) {
                    Text(name).foregroundStyle(at == .later ? .fgMuted : .fg).lineLimit(large ? nil : typeSize > .large ? 2 : 1).layoutPriority(1)
                    if !large { Spacer(minLength: 0) }
                    if let since { Elapsed(since: since).lineLimit(1).fixedSize().layoutPriority(2) }
                    if let value { Text(value).lineLimit(large ? nil : 1).truncationMode(.middle) }
                }
                .frame(minHeight: line)
                if let note { Text(note).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6) }
            }
        }
        .multilineTextAlignment(.leading)
        .contentShape(.rect)
    }
}

private struct PartPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Press(configuration: configuration) }

    private struct Press: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background {
                    RoundedRectangle(cornerRadius: Corner.xs, style: .continuous).fill(.surface2).opacity(configuration.isPressed ? 1 : hovered ? 0.7 : 0).padding(.horizontal, -6)
                }
                .onHover { hovered = $0 }
                .animation(.press, value: hovered)
        }
    }
}
