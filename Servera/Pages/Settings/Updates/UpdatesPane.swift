import SwiftUI

/// Which version runs and, when there is something to do about it, the one thing to do. Upgrading
/// (ADR 0022, ADR 0070) shows its steps, waits while Servera restarts, and goes on when the new
/// version answers.
struct UpdatesPane: View {
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @State private var upgrades = Upgrades()
    @State private var asking: Ask?
    @State private var turningOff = false
    /// Why it could not be turned off.
    @State private var refused: String?
    /// A press starts the watching anew, at the pace of what it started.
    @State private var round = 0

    private enum Ask: String, Identifiable {
        case upgrade, servers, news, terminal, last, auto
        var id: Self { self }
        var size: DialogSize { self == .upgrade || self == .servers ? .small : self == .auto ? .medium : .large }
    }

    var body: some View {
        Group {
            if let v = upgrades.version, let u = upgrades.upgrade {
                Groups { content(v, u) }
            } else if let failure = upgrades.failure {
                PageError(failure) { round += 1 }
            } else {
                Groups {
                    HStack(spacing: 14) {
                        Skeleton(width: 12, height: 12, radius: 6)
                        Skeleton(width: 208, height: 20)
                    }
                    .frame(height: 36)
                    SkeletonRows(1)
                }
            }
        }
        .task(id: round) { await upgrades.watch(session) { await model.loadVersion() } }
        .readsAgain { await upgrades.read(session) }
        .dialog(item: $asking, size: asking?.size ?? .large) { ask in if let v = upgrades.version, let u = upgrades.upgrade { dialog(ask, v, u) } }
    }

    @ViewBuilder private func content(_ v: SetVersion, _ u: SetUpgrade) -> some View {
        let at = standing(v, u)
        UpdatesHead(says: upgrades.checking ? Says(tone: .neutral, busy: true, title: "Checking for updates", aside: Version.plain(v.current)) : says(at, v, u)) {
            action(at, v, u)
        } menu: {
            if hasMenu(at, v, u) { RoundMenu { menu(at, v, u) } }
        }
        switch at {
        case .upgrading(let to, let serversOnly):
            // A server alone is in the head already.
            if serversOnly { if u.ownServers(v).count > 1 { ServerSteps(v: v, u: u) } } else {
                UpgradeSteps(u: u, step: UpgradeStep(u, away: upgrades.away, to: to))
                LogPane(text: u.status?.log)
            }
        case .failed(_, _, let log): LogPane(text: log)
        case .behind(let servers) where servers.count > 1:
            Pane {
                ForEach(servers) { n in
                    Row(n.name, note: n.online ? u.why(n.name) : "Offline", tone: n.online ? .danger : nil, value: "\(Version.plain(n.version)) → \(Version.plain(v.current))")
                }
            }
        // Servera cannot move itself to the release: what to do instead is on the page.
        case .new where !u.available: UpgradeCommands(v: v, own: true, others: u.others.count)
        default: EmptyView()
        }
        if case .new(let release) = at { NewsPanes(releases: v.behind.isEmpty ? [release] : v.behind) }
        if case .current = at, upgrades.greets, let installed = v.installed { NewsPanes(releases: [installed], before: false) }
        if Version.isRelease(v.current), !u.underWay, v.checkEnabled || u.auto != nil {
            Pane { auto(v, u) }
        }
    }

    /// Turning it on, or moving the window, takes the password; turning it off does not.
    @ViewBuilder private func auto(_ v: SetVersion, _ u: SetUpgrade) -> some View {
        let line = AutoLine(v, u), on = u.auto != nil && !turningOff
        Row("Update automatically", note: refused ?? line.note, tone: refused != nil ? .danger : line.tone, value: line.next) {
            Toggle(isOn: Binding { on } set: { on in
                refused = nil
                if on { asking = .auto } else { Task { await turnOff() } }
            }) { EmptyView() }.toggleStyle(.design).accessibilityLabel("Update automatically")
        }
        if on, let window = u.auto?.window { Row("Update window", value: window.words) { asking = .auto } }
    }

    /// Servera itself did not answer the check: what stood there before is not news of now.
    private func standing(_ v: SetVersion, _ u: SetUpgrade) -> UpgradeStanding {
        let at = UpgradeStanding(v, u)
        guard let why = upgrades.unanswered, at.isQuiet else { return at }
        return .unreachable(why)
    }

    private func checkNow(_ v: SetVersion, _ u: SetUpgrade) async {
        do { try await upgrades.check(session) } catch {
            // Something more important stands in the head, so a failure is said beside it.
            if !UpgradeStanding(v, u).isQuiet { toasts.show("Could not check for updates: \(error.said)", tone: .danger) }
        }
    }

    private func turnOff() async {
        turningOff = true
        defer { turningOff = false }
        do {
            try await session.client.send("PUT", "/system/upgrade/auto", body: AutoUpdateDialog.Request())
            await upgrades.read(session)
        } catch { withAnimation(.surface) { refused = error.said } }
    }

    // MARK: The head

    private func says(_ at: UpgradeStanding, _ v: SetVersion, _ u: SetUpgrade) -> Says {
        let version = Version.plain(v.current)
        switch at {
        case .upgrading(let to, let serversOnly):
            let own = serversOnly ? u.ownServers(v) : []
            return Says(tone: .warning, busy: true, title: serversOnly ? "Updating \(own.count == 1 ? own[0] : "the servers")" : "Updating to \(Version.plain(to))",
                        since: serversOnly ? nil : u.plan?.startedAt ?? u.status.flatMap { Version.date($0.startedAt) },
                        why: upgrades.away ? "Servera is restarting. This page comes back by itself." : "Apps keep running, and you can leave this page.")
        case .failed(let to, let why, _): return Says(tone: .danger, title: "The update to \(Version.plain(to)) failed", aside: "still on \(version)", why: why)
        case .new(let release):
            let why = !u.available ? u.reason?.asSentence : v.mustUpdate ? v.urgency : nil
            return Says(tone: v.mustUpdate ? .warning : .success, title: "\(Version.plain(release.version)) is available", aside: "you run \(version)", why: why)
        case .behind(let servers):
            let why = servers.lazy.compactMap { $0.online ? u.why($0.name) : nil }.first
            let tone: Tone = why == nil ? .warning : .danger
            guard servers.count == 1 else { return Says(tone: tone, title: "\(servers.count) servers run an older Servera") }
            return Says(tone: tone, title: "\(servers[0].name) runs an older Servera", aside: "\(Version.plain(servers[0].version)) → \(version)",
                        why: servers[0].online ? why : "It is offline. Update it once it is back.")
        case .source: return Says(tone: .neutral, title: "Development build", aside: version == "dev" ? nil : version)
        case .off: return Says(tone: .neutral, title: "Checks for updates are off", aside: version, why: "SERVERA_UPDATE_CHECK is off on the server.")
        case .unreachable(let why): return Says(tone: .neutral, title: "Could not check for updates", aside: version, why: Version.unreachable(why))
        case .unchecked: return Says(tone: .neutral, title: "Not checked yet", aside: version)
        case .current: return upgrades.greets ? Says(tone: .success, done: true, title: "Servera is on \(version)") : Says(tone: .success, title: "Up to date", aside: version)
        }
    }

    @ViewBuilder private func action(_ at: UpgradeStanding, _ v: SetVersion, _ u: SetUpgrade) -> some View {
        switch at {
        case .new where u.available: Button("Update") { asking = .upgrade }.buttonStyle(.pill(.primary))
        case .failed where u.available: Button("Try Again") { asking = .upgrade }.buttonStyle(.pill(.primary))
        case .behind(let servers) where servers.contains(where: \.online):
            Button(servers.count == 1 ? "Update Server" : "Update Servers") { asking = .servers }.buttonStyle(.pill(.primary))
        case .unreachable: WorkButton("Try Again") { await checkNow(v, u) }
        default: EmptyView()
        }
    }

    // MARK: The menu

    private func hasMenu(_ at: UpgradeStanding, _ v: SetVersion, _ u: SetUpgrade) -> Bool {
        guard Version.isRelease(v.current) else { return false }
        if case .upgrading = at { return false }
        return hasNews(at, v) || isNew(at) || checks(at, v) || byTerminal(at, v, u) || hasLast(at, u)
    }

    private func isNew(_ at: UpgradeStanding) -> Bool { if case .new = at { true } else { false } }
    private func hasNews(_ at: UpgradeStanding, _ v: SetVersion) -> Bool {
        if case .failed = at { return true }
        return !isNew(at) && v.installed != nil && !upgrades.greets
    }
    private func checks(_ at: UpgradeStanding, _ v: SetVersion) -> Bool { if case .unreachable = at { false } else { v.checkEnabled } }
    private func byTerminal(_ at: UpgradeStanding, _ v: SetVersion, _ u: SetUpgrade) -> Bool {
        if case .behind = at { return true }
        return v.updateAvailable && !(isNew(at) && !u.available)
    }
    private func hasLast(_ at: UpgradeStanding, _ u: SetUpgrade) -> Bool { if case .failed = at { false } else { u.status != nil } }

    @ViewBuilder private func menu(_ at: UpgradeStanding, _ v: SetVersion, _ u: SetUpgrade) -> some View {
        if hasNews(at, v) { Button("What’s New") { asking = .news } }
        if case .new(let release) = at { Button("Open on GitHub") { if let url = URL(string: release.url) { openURL(url) } } }
        if checks(at, v) {
            Button("Check Now") { Task { await checkNow(v, u) } }
        }
        if byTerminal(at, v, u) { Button("Update from a Terminal…") { asking = .terminal } }
        if hasLast(at, u) { Button("Last Update…") { asking = .last } }
    }

    // MARK: The dialogs

    @ViewBuilder private func dialog(_ ask: Ask, _ v: SetVersion, _ u: SetUpgrade) -> some View {
        let at = UpgradeStanding(v, u)
        switch ask {
        case .upgrade:
            if let release = v.latest {
                UpgradeQuestion(title: "Update to \(Version.plain(release.version))?", text: scope(u)) { proof in
                    try await session.client.send("POST", "/system/upgrade", body: Start(version: release.version, password: proof.password, code: proof.code))
                    await started()
                }
            }
        case .servers:
            let one: String? = if case .behind(let servers) = at, servers.count == 1 { servers[0].name } else { nil }
            UpgradeQuestion(title: "Update \(one ?? "the servers") to \(Version.plain(v.current))?", text: "Apps keep running.") { proof in
                try await session.client.send("POST", "/system/upgrade/nodes", body: proof)
                await started()
            }
        case .news:
            if case .failed(let to, _, _) = at { NewsDialog(version: to, releases: v.behind.isEmpty ? [v.latest].compactMap(\.self) : v.behind) } else {
                NewsDialog(version: v.current, releases: [v.installed].compactMap(\.self))
            }
        case .terminal:
            DialogFrame("Update from a Terminal", text: "It does the same as the button, with the backup first.") {
                let own: Bool = if case .behind = at { false } else { true }
                UpgradeCommands(v: v, own: own, others: u.others.count)
            }
        case .last: DialogFrame("Last Update", text: u.last) { if let log = u.status?.log, !log.isEmpty { UpgradeLog(text: log) } }
        case .auto: AutoUpdateDialog(version: v.current, auto: u.auto) { await upgrades.read(session) }
        }
    }

    private struct Start: Encodable, Sendable { let version: String, password: String, code: String }

    /// The page shows what was just started before the dialog goes.
    private func started() async {
        await upgrades.read(session)
        round += 1
        asking = nil
    }

    /// What one upgrade moves, and what it interrupts.
    private func scope(_ u: SetUpgrade) -> String {
        let others = u.others.count, deploys = u.runningDeploys
        let then = others == 0 ? "" : others == 1 ? " The other server follows." : " The \(others) other servers follow."
        let now = switch deploys {
        case 0: "Apps keep running."
        case 1: "Apps keep running, and the deploy under way now starts over."
        default: "Apps keep running, and the \(deploys) deploys under way now start over."
        }
        return "Servera backs up its database, then restarts on it.\(then) \(now)"
    }
}

// MARK: - Its parts

private struct Says {
    var tone: Tone
    /// It goes on now.
    var busy = false
    /// Something just ended well: a check instead of the dot.
    var done = false
    var title: String
    var aside: String?
    /// Since when it goes on.
    var since: Date?
    /// The one sentence it takes, where it takes one.
    var why: String?
}

/// Where the installation stands, and the one thing to do about it. On a phone the button comes after
/// the words.
private struct UpdatesHead<Action: View, More: View>: View {
    let says: Says
    @ViewBuilder var action: Action
    @ViewBuilder var menu: More
    @Environment(\.isWide) private var wide

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Group { if says.done { DrawnCheck(size: 20).foregroundStyle(.success) } else { Dot(says.tone, busy: says.busy, size: 12) } }
                        .frame(width: 12)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 7 }
                    title
                }
                .frame(minHeight: 36, alignment: .top)
                .padding(.top, 3)
                Spacer(minLength: 8)
                if wide { action }
                menu
            }
            if let why = says.why {
                Text(why).type(.body).lineSpacing(3).foregroundStyle(says.tone == .danger ? .danger : .fgMuted).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 26).padding(.top, wide ? 4 : 8)
            }
            if !wide, Action.self != EmptyView.self { action.padding(.leading, 26).padding(.top, 20) }
        }
    }

    private var title: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) { words.lineLimit(1) }
            VStack(alignment: .leading, spacing: 4) { words }
        }
    }

    @ViewBuilder private var words: some View {
        Text(says.title).type(.heading, .semibold).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            .id(says.title).transition(.opacity)
        if let since = says.since {
            Text(timerInterval: since...since.addingTimeInterval(86_400), countsDown: false).type(.lead).monospacedDigit().foregroundStyle(.fgMuted)
        } else if let aside = says.aside {
            Text(aside).type(.lead).monospacedDigit().foregroundStyle(.fgMuted)
        }
    }
}

/// The head's menu: a filled round button, as beside the title of a page.
private struct RoundMenu<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Menu { content } label: { Icon(.ellipsis).foregroundStyle(.fg).frame(width: Size.button, height: Size.button).contentShape(.circle) }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(QuietRound(filled: true))
            .fixedSize()
            .accessibilityLabel("More")
    }
}

/// An upgrade from the click until every server runs the new version, one row a step.
private struct UpgradeSteps: View {
    let u: SetUpgrade
    let step: UpgradeStep

    var body: some View {
        let others = u.others.count
        let order = others > 0 ? UpgradeStep.allCases : [.download, .backup, .restart]
        // Without another server, Servera answering on the new version ends the last step.
        let at = order.firstIndex(of: step) ?? order.count
        let left = u.leftBehind
        Pane {
            ForEach(Array(order.enumerated()), id: \.offset) { i, step in
                StepRow(title: step.label, state: i < at ? .done : i == at ? .now : .later,
                        value: step == .servers && i == at ? "\(min(others, u.nodesDone.count + 1)) of \(others)" : nil,
                        why: step == .servers && i == at ? left?.why : nil, tone: left?.tone ?? .danger)
            }
        }
    }
}

private struct ServerSteps: View {
    let v: SetVersion
    let u: SetUpgrade

    var body: some View {
        Pane {
            ForEach(u.ownSteps(v), id: \.name) { name, stage in
                StepRow(title: name, state: stage, value: u.nodes.contains { $0.name == name && !$0.online } ? "Offline" : nil, why: stage == .failed ? u.why(name) : nil)
            }
        }
    }
}

/// One step of something Servera does to itself: an upgrade, or its move to another server.
struct StepRow: View {
    let title: String
    let state: UpgradeStage
    var value: String?
    var why: String?
    var tone: Tone? = .danger

    var body: some View {
        Row(title, lead: mark, note: why, tone: tone, value: value).opacity(state == .later ? 0.6 : 1).accessibilityValue(state.rawValue)
    }

    private var mark: some View {
        Group {
            switch state {
            case .done: DrawnCheck(size: 16).foregroundStyle(.success)
            case .now: Dot(.warning, busy: true)
            case .failed: Dot(.danger)
            case .later: Dot(.neutral)
            }
        }
        .frame(width: 16)
    }
}

/// What the upgrader wrote, behind one row.
private struct LogPane: View {
    let text: String?

    var body: some View {
        if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            Pane { FoldRow(title: "Log") { UpgradeLog(text: text) } }
        }
    }
}
