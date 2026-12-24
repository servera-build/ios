import SwiftUI
import UniformTypeIdentifiers

/// One deployment, a step closer: how it is, how it got there, and its log.
struct DeploymentPage: View {
    let project: ProjectModel
    let item: CanvasService
    let deployment: UUID
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.isWide) private var wide
    @Environment(\.isTight) private var tight
    @State private var stream = DeploymentStream()
    @State private var today: JSONValue?
    @State private var people = DeployPeople()
    @Environment(\.dynamicTypeSize) private var large
    /// The step whose first line was asked for.
    @State private var jump: LogView.Jump?
    @State private var searching = false
    @State private var query = ""
    @State private var showsSettings = false
    /// The variables that are meant to be public, once read: until then nothing is said of a secret.
    @State private var meant: [String]?
    /// They could not be read, as by a viewer: then the server's own sentence says what everybody can read.
    @State private var unread = false
    /// The list it is in, once read: the one it puts back is told by its title.
    @State private var known: [Deployment] = []
    @State private var asking: Deployment?
    /// When it began or ended while it was looked at.
    @State private var turned = Date.distantPast
    @State private var headHeight: CGFloat = 0
    @State private var height: CGFloat = 0

    var body: some View {
        Group {
            if let d = stream.deployment {
                page(d)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if wide, !tight { IconButton(.chevronLeft, "Back") { route.farther() }.padding(.leading, 14).padding(.top, 16) }
                    if stream.missing {
                        EmptyState("This deployment is not here", text: "It may have been deleted.") {
                            Button("All Deployments") { route.settle { $0.deployment = nil } }.buttonStyle(.pill())
                        }
                        .frame(maxHeight: .infinity)
                        .notHere { $0.deployment = nil }
                    } else if let failure = stream.failure {
                        PageError(failure, title: "This deployment could not be read") { await stream.open(deployment, on: project.client) }.frame(maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .task(id: deployment) {
            jump = nil
            query = ""
            searching = false
            await stream.open(deployment, on: project.client)
        }
        .task(id: stream.deployment?.triggeredBy) { if let d = stream.deployment { await people.load(for: [d], project: project, session: session) } }
        .task(id: stream.deployment.map { $0.shownSecrets([]).isEmpty ? nil : $0.id }) { await readMeant() }
        .onReceive(NotificationCenter.default.publisher(for: SvcEvents.changed)) { _ in Task { await readMeant() } }
        .task(id: item.pending) { today = try? await project.client.get("/services/\(item.id.uuidString)/config", query: project.query) }
        // Its stream ends with it; what happens to it after (replaced, stopped) shows in the service.
        .onChange(of: item.deployment?.id) { Task { await stream.refresh(on: project.client) } }
        .onChange(of: stream.deployment?.inProgress) { turned = .now }
        .onChange(of: item.deployment?.status) { Task { await stream.refresh(on: project.client) } }
        .task(id: stream.deployment?.source?.putBack) {
            guard stream.deployment?.source?.putBack != nil, known.isEmpty else { return }
            known = (try? await project.client.get("/services/\(item.id.uuidString)/deployments", query: project.query.merging(["limit": "100"]) { $1 })) ?? []
        }
        .putsBack($asking, of: item, in: project, began: began)
        .dialog(isPresented: $showsSettings) { if let d = stream.deployment { DeploymentSettings(rows: d.settings(today), config: d.config ?? .null) } }
    }

    private func readMeant() async {
        guard let d = stream.deployment, !d.shownSecrets([]).isEmpty else { return }
        do { meant = try await project.publicVariables(of: item.id) ?? [] } catch { unread = true }
    }

    private func page(_ d: Deployment) -> some View {
        let steps = d.steps(stream.lines), problem = d.problem
        return Group {
            if large.isAccessibilitySize {
                // Words this large leave no room for a part that scrolls: the page scrolls as a whole, down to its log.
                ScrollViewReader { page in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            bar(d)
                            head(d, steps: steps, problem: problem)
                            tools(steps) { withAnimation(.surface) { page.scrollTo("log", anchor: .bottom) } }
                            log(d).frame(maxWidth: .infinity, alignment: .topLeading).frame(height: stream.lines.isEmpty ? nil : height * 0.75, alignment: .top).id("log")
                        }
                    }
                    .onChange(of: searching) { if searching { withAnimation(.surface) { page.scrollTo("log", anchor: .bottom) } } }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    bar(d)
                    // The words of a failure can be many; the log keeps its half of the page.
                    ScrollView {
                        head(d, steps: steps, problem: problem)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headHeight = $0 }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(headHeight, max(120, height * 0.5)))
                    tools(steps) {}
                    log(d).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .animation(.surface, value: searching)
        .animation(.surface, value: d.status)
        .background(.bg)
    }

    /// Over the log: its steps, and the field that searches it.
    private func tools(_ steps: [DeployStep], shows: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 16) {
            if !searching || wide { DeploymentSteps(steps: steps) { query = ""; jump = LogView.Jump(line: $0); shows() }.frame(maxWidth: .infinity, alignment: .leading) }
            if searching { search }
        }
        .padding(.leading, wide ? 60 : 20)
        .padding(.trailing, wide ? 24 : 20)
        .padding(.bottom, 8)
    }

    // MARK: What was deployed

    private func bar(_ d: Deployment) -> some View {
        let title = d.title(people.name(d, session: session), among: known)
        return HStack(alignment: wide ? .center : .top, spacing: 6) {
            // In a small window the bar has the way back, and the title stands over what is under it.
            if wide, !tight { IconButton(.chevronLeft, "Back") { route.farther() } }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(.subtitle, .semibold).foregroundStyle(.fg).lineLimit(wide ? 1 : 2).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    .help(d.pulled ?? title)
                if wide, !d.inProgress { facts(d) }
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                if wide { main(d) }
                Menu { items(d) } label: { Icon(.ellipsis).foregroundStyle(.fg).frame(width: Size.button, height: Size.button) }
                    .menuIndicator(.hidden)
                    .menuStyle(.button)
                    .buttonStyle(QuietRound(filled: true))
                    .fixedSize()
                    .accessibilityLabel("More")
                    .accessibilityIdentifier("deployment-menu")
                    .background { Button("Search Log") { searching = true }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true) }
            }
        }
        .padding(.leading, tight ? 60 : wide ? 14 : 20)
        .padding(.trailing, wide ? 24 : 20)
        .padding(.top, wide ? 20 : 12)
        .padding(.bottom, wide ? 8 : 12)
    }

    /// Who deployed it, from where, and when: once it is over. While it runs its clock says when, and its title what.
    private func facts(_ d: Deployment) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { time in
            let parts = [d.byWhom(people.name(d, session: session)), wide ? d.branch : nil].compactMap { $0 }
            let sha = d.shortSHA.flatMap { $0.isEmpty ? nil : $0 }
            let ago = Format.ago(d.createdAt, now: time.date)
            Group {
                if large.isAccessibilitySize {
                    // Too long for one line: words that go on under each other. Its commit can be copied from the menu.
                    Text((parts + [sha].compactMap(\.self) + [ago]).joined(separator: " · ")).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 0) {
                        Text(parts.joined(separator: " · ")).lineLimit(1)
                        if let sha {
                            if !parts.isEmpty { Text(" · ") }
                            if let url = d.commitURL {
                                Button { openURL(url) } label: { Text(sha).type(wide ? .caption : .body, mono: true) }.buttonStyle(.plain).help(d.commitHint)
                            } else {
                                Text(sha).type(wide ? .caption : .body, mono: true)
                            }
                        }
                        Text((parts.isEmpty && sha == nil ? "" : " · ") + ago).lineLimit(1).help(Format.dateTime(d.createdAt))
                    }
                }
            }
            .type(wide ? .caption : .body)
            .foregroundStyle(.fgMuted)
        }
    }

    /// It is what the service has now: the one that serves, or the last there was.
    private func isNewest(_ d: Deployment) -> Bool {
        guard let now = item.deployment else { return false }
        return [.active, .crashed].contains(now.status) ? [.active, .crashed].contains(d.status) : now.id == d.id
    }

    /// The one thing to do next, by how it is; everything else waits in the menu.
    private enum Next { case cancel, open(URL), putBack, again }
    private func next(_ d: Deployment) -> Next? {
        if d.inProgress { return .cancel }
        if d.status == .active { return item.domains?.primary?.url(project.installation).map { .open($0) } }
        // What failed or was held back has its buttons beside the reason.
        if d.problem != nil { return nil }
        return d.isPast(item) ? .putBack : .again
    }

    @ViewBuilder
    private func main(_ d: Deployment) -> some View {
        switch next(d) {
        case .open(let url):
            Button { openURL(url) } label: {
                HStack(spacing: 6) {
                    Text("Open")
                    Icon(.arrowUpRight, size: 16).foregroundStyle(.fgMuted)
                }
            }
            .buttonStyle(.pill())
        case .cancel where session.canDeploy: WorkButton("Cancel") { try await act(.cancel, d) }
        case .putBack where session.canDeploy: WorkButton("Put This One Back") { try await act(.putBack, d) }
        case .again where session.canDeploy: WorkButton(d.againLabel(item)) { try await act(.redeploy, d) }
        default: EmptyView()
        }
    }

    private func act(_ act: DeployAct, _ d: Deployment) async throws {
        // A press can put the opposite in its own place, Cancel where Redeploy was: the second half of a
        // double click is not meant for that one.
        guard Date.now.timeIntervalSince(turned) > 0.6 else { return }
        if act == .putBack, item.pending > 0 { asking = d; return }
        if let started = try await project.act(act, on: d, of: item, route: route) { began(started) }
        await stream.refresh(on: project.client)
    }

    /// The one a press here began takes its place.
    private func began(_ started: Deployment) { route.go { $0.deployment = started.id } }

    @ViewBuilder
    private func items(_ d: Deployment) -> some View {
        let anyway = canGoAnyway(d)
        let beside: DeployAct? = switch next(d) {
        case .cancel: .cancel
        case .putBack: .putBack
        case .again: .redeploy
        case .open: nil
        // What failed or was held back has it beside its reason.
        case nil: d.problem == nil ? nil : !anyway ? .redeploy : d.meantPublic.isEmpty ? .anyway : nil
        }
        DeploymentItems(project: project, item: item, deployment: d, newest: isNewest(d), anyway: anyway, beside: beside, asking: $asking, began: began)
        Divider()
        Button("Search Log") { searching = true }.disabled(stream.lines.isEmpty)
        #if os(macOS)
        Button("Download Log") { MacSave.text(LogFile.text(stream.lines), name: file(d)) }.disabled(stream.lines.isEmpty)
        #else
        ShareLink("Share Log", item: LogFile(name: file(d), lines: stream.lines), preview: SharePreview(file(d))).disabled(stream.lines.isEmpty)
        #endif
        Button("Settings Used…") { showsSettings = true }
    }

    private func file(_ d: Deployment) -> String { "\(item.service.slug ?? item.service.name)-\(d.shortSHA ?? String(d.id.uuidString.prefix(8)).lowercased()).txt" }

    // MARK: How it is

    /// How wide its sentences run.
    private static let measure: CGFloat = 680

    /// Its ring and its word, or what went wrong with it.
    private func head(_ d: Deployment, steps: [DeployStep], problem: DeployProblem?) -> some View {
        let word = d.word(in: item)
        return HStack(alignment: .top, spacing: 12) {
            StateRing(tone: problem?.tone ?? word.tone, busy: word.busy, reach: d.reach(steps)).frame(height: 36)
            VStack(alignment: .leading, spacing: 0) {
                if wide || problem != nil {
                    state(d, problem, HStackLayout(alignment: .firstTextBaseline, spacing: 12)).frame(minHeight: 36)
                } else {
                    // On a phone what else its word leaves open goes under it, and the button under both as a last way.
                    let under = VStackLayout(alignment: .leading, spacing: 2)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { state(d, nil, HStackLayout(alignment: .firstTextBaseline, spacing: 12)).lineLimit(1); Spacer(minLength: 0); main(d) }
                        HStack(alignment: .top, spacing: 12) { state(d, nil, under).lineLimit(1); Spacer(minLength: 0); main(d) }
                        VStack(alignment: .leading, spacing: 12) { state(d, nil, under); main(d) }
                    }
                    .frame(minHeight: 36)
                }
                if let waits = d.waitsFor { Text(waits).type(.lead).monospacedDigit().foregroundStyle(.fgMuted).padding(.top, 4) }
                if let problem {
                    if let detail = problem.detail { Text(detail + (served(d) ? " Visitors still have the version before." : "")).type(.lead).lineSpacing(3).foregroundStyle(.fg).textSelection(.enabled).frame(maxWidth: Self.measure, alignment: .leading).padding(.top, 4) }
                    if let line = problem.line { Text(line).type(.caption, mono: true).lineSpacing(3).foregroundStyle(.fg).textSelection(.enabled).padding(.top, 8) }
                    mend(d, problem).padding(.top, 14)
                }
                if let meant { exposed(d.shownSecrets(meant)) }
                else if unread, let said = item.attention?.first(where: { $0.kind == "secret" && $0.target.flatMap(UUID.init) == d.id })?.detail { exposed(said) }
                if !wide, !d.inProgress { facts(d).padding(.top, 8) }
            }
            .frame(maxWidth: 880, alignment: .leading)
        }
        .padding(.leading, wide ? 20 : 16)
        .padding(.trailing, wide ? 24 : 20)
        .padding(.top, wide ? 12 : 4)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func state(_ d: Deployment, _ problem: DeployProblem?, _ layout: some Layout) -> some View {
        let word = d.word(in: item)
        return Ticking(every: word.busy ? 1 : 30) { now in
            let aside = word.busy ? Format.stopwatch(now.timeIntervalSince(d.runningSince)) : problem == nil || d.status == .crashed ? d.aside : nil
            layout {
                Text(problem?.title ?? word.label).type(.heading, .semibold).foregroundStyle(.fg).contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true)
                if let aside { Text(aside).type(.lead).monospacedDigit().foregroundStyle(.fgMuted).lineLimit(word.busy ? 1 : 2) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("deployment-state")
        }
    }

    /// It was held back and can still go live as it is.
    private func canGoAnyway(_ d: Deployment) -> Bool { d.canGoAnyway([item.deployment, item.next].compactMap { $0 }) }
    private func served(_ d: Deployment) -> Bool { canGoAnyway(d) && item.deployment?.status == .active }

    /// What everybody can read of the version that serves.
    @ViewBuilder
    private func exposed(_ leaks: [DeploymentCheck.Leak]) -> some View {
        let names = Deployment.names(leaks)
        ForEach(leaks, id: \.self) { leak in
            exposed(leak.name == ".git" ? "The source code can be read in /.git." : "\(leak.name) can be read in \(leak.path).")
        }
        if session.canDeploy, (1...2).contains(names.count), !names.contains(".git") { publish(names).padding(.top, 14) }
    }

    private func exposed(_ said: String) -> some View {
        Text(said).type(.lead).lineSpacing(3).foregroundStyle(.warning).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: Self.measure, alignment: .leading).padding(.top, 4)
    }

    private func publish(_ names: [String], held: Deployment? = nil) -> some View {
        WorkButton("\(names.count > 1 ? "They’re" : "It’s") Meant to Be Public") {
            if let started = try await project.publish(names, of: item, held: held, route: route, toasts: toasts) { began(started) }
        }
    }

    /// The way to what mends it, then another try. A key that may be public has one button; the rest is in
    /// the menu.
    private func mend(_ d: Deployment, _ problem: DeployProblem) -> some View {
        FlowRow(spacing: 8, lines: 8) {
            if let fix = problem.fix { FixButton(fix: fix, item: item, project: project, checks: d.checksURL, began: began) }
            // What a running one printed is in the service's log, not in its deployment's.
            if d.status == .crashed { Button("View Logs") { route.open(service: item.id, at: .logs) }.buttonStyle(.pill()) }
            if session.canDeploy {
                if canGoAnyway(d) {
                    if d.meantPublic.isEmpty { WorkButton("Deploy Anyway") { try await act(.anyway, d) } } else { publish(d.meantPublic, held: d) }
                } else {
                    WorkButton(d.status == .skipped ? "Deploy Anyway" : "Redeploy") { try await act(.redeploy, d) }
                }
            }
        }
    }

    // MARK: Its log

    private var search: some View {
        HStack(spacing: 4) {
            Field("Search log", text: $query, prompt: "Search log", focusesFirst: true).frame(maxWidth: wide ? 288 : .infinity)
            IconButton(.x, "Close Search") { searching = false; query = "" }.keyboardShortcut(.cancelAction)
        }
        .transition(.opacity)
    }

    @ViewBuilder
    private func log(_ d: Deployment) -> some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let lines = needle.isEmpty ? stream.shown : stream.shown.filter { $0.text.localizedCaseInsensitiveContains(needle) }
        if !stream.lines.isEmpty {
            if lines.isEmpty {
                Text("No lines match “\(needle)”.").type(.body).foregroundStyle(.fgMuted).padding(.leading, wide ? 60 : 20).padding(.top, 12)
            } else {
                LogView(lines: lines, grows: true, words: needle.isEmpty ? [] : [needle], inset: wide ? 60 : 20, dated: false, jump: jump)
            }
        } else if let failure = stream.failure {
            HStack(spacing: 12) {
                Text("The log could not be read").type(.body).foregroundStyle(.fgMuted).help(failure)
                WorkButton("Try Again", .secondary, .small) { await stream.open(deployment, on: project.client) }
            }
            .padding(.leading, wide ? 60 : 20)
        } else if !stream.ended, d.buildStartedAt != nil {
            VStack(alignment: .leading, spacing: 11) { ForEach([256, 320, 208, 300, 288] as [CGFloat], id: \.self) { Skeleton(width: $0, height: 9) } }
                .padding(.leading, wide ? 60 : 20)
                .padding(.top, 12)
                .accessibilityLabel("Loading")
        }
    }
}

private extension DeploymentLogLine {
    /// Without the marks the server sets for a terminal: the log has its own.
    var shown: LogView.Line {
        let text = line.replacing(#/^(▸|✖|✔) /#, with: "").replacing(#/^ {2}│ /#, with: "  ")
        let failed = level == "error" || line.hasPrefix("✖")
        // Servera's own lines stand out from what the build and the app print under them.
        return LogView.Line(id: seq, at: ts, text: text, level: failed ? "error" : nil, under: !failed && line.first?.isWhitespace == true)
    }
}

/// Its log as a file, written out only when it is asked for.
private struct LogFile: Transferable {
    let name: String
    let lines: [DeploymentLogLine]

    static func text(_ lines: [DeploymentLogLine]) -> String { lines.map { "\($0.ts.formatted(.iso8601)) \($0.line)" }.joined(separator: "\n") }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { Data(text($0.lines).utf8) }.suggestedFileName { $0.name }
    }
}

/// A deployment as it goes: what it is, and its lines as they are written.
@MainActor
@Observable
final class DeploymentStream {
    private(set) var deployment: Deployment?
    private(set) var lines: [DeploymentLogLine] = []
    /// The same lines as the log shows them.
    private(set) var shown: [LogView.Line] = []
    private(set) var ended = false
    private(set) var failure: String?
    /// It is not there, or not any more.
    private(set) var missing = false
    @ObservationIgnored private var id: UUID?

    func open(_ id: UUID, on client: APIClient) async {
        if self.id != id { deployment = nil; lines = []; shown = [] }
        self.id = id
        ended = false
        failure = nil
        missing = false
        await refresh(on: client)
        guard !missing else { return }
        var last = lines.last?.seq ?? -1
        while !Task.isCancelled, !ended {
            do {
                for try await event in client.events("/deployments/\(id.uuidString)/logs", query: last >= 0 ? ["after": String(last)] : [:]) {
                    guard self.id == id else { return }
                    switch event.name {
                    case "logs":
                        let new = ((try? APIClient.decode([DeploymentLogLine].self, from: event.data)) ?? []).filter { $0.seq > last }
                        if let seq = new.last?.seq { last = seq; lines += new; shown += new.map(\.shown) }
                    case "deployment": if let d = try? APIClient.decode(Deployment.self, from: event.data) { take(d) }
                    case "end": ended = true
                    default: break
                    }
                }
                if !(deployment?.inProgress ?? true) { ended = true }
            } catch is CancellationError { return } catch let error as URLError where error.code == .cancelled { return } catch {
                if deployment == nil || (lines.isEmpty && deployment?.inProgress == false) { failure = error.localizedDescription; return }
            }
            if !ended { try? await Task.sleep(for: .seconds(1.5)); await refresh(on: client) }
        }
    }

    func refresh(on client: APIClient) async {
        guard let id else { return }
        do {
            let told: Told = try await client.get("/deployments/\(id.uuidString)")
            if self.id == id { take(told.deployment) }
        } catch is CancellationError {} catch let error as URLError where error.code == .cancelled {} catch let error as APIError where error.status == 404 { missing = true } catch { if deployment == nil { failure = error.localizedDescription } }
    }

    /// The answer has its containers beside it.
    private struct Told: Decodable { let deployment: Deployment }

    /// The newest word on it counts, whichever way it came, and that it is over counts always.
    private func take(_ d: Deployment) {
        if let mine = deployment, mine.id == d.id, d.inProgress || !mine.inProgress, let old = mine.updatedAt, let new = d.updatedAt, new < old { return }
        // That its log could not be read stays true.
        if deployment == nil { failure = nil }
        // What it changed is not told along with its log.
        var d = d
        if d.changes == nil, deployment?.id == d.id { d.changes = deployment?.changes }
        if d != deployment { deployment = d }
    }
}

/// How a deployment is, in one sign: the amber light that goes around its card on the map goes around
/// here; live closes the ring in green and draws the check; a failure stops where it was and turns red,
/// and what was held back stops there in amber.
private struct StateRing: View {
    let tone: Tone
    let busy: Bool
    /// How far around it is; nil while there is no end in sight.
    let reach: Double?
    /// The check draws itself for whoever saw it happen, not each time an old deployment is opened.
    @State private var seen: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    init(tone: Tone, busy: Bool, reach: Double?) {
        self.tone = tone
        self.busy = busy
        self.reach = reach
        _seen = State(initialValue: busy)
    }

    var body: some View {
        let light = busy && reach == nil
        ZStack {
            Circle().stroke(.border, lineWidth: 2)
            if light {
                if still { Circle().trim(from: 0, to: 0.3).stroke(.warning, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90)) } else { RingLight() }
            }
            Circle()
                .trim(from: 0, to: reach ?? 0)
                .stroke(tone.dot, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.travel, value: reach)
            if tone == .success { check.foregroundStyle(.success) }
        }
        .frame(width: 26, height: 26)
        .padding(1)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var check: some View {
        if seen { DrawnCheck(size: 16) } else { Icon(.check, size: 15, stroke: 2.4) }
    }
}

private struct RingLight: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = Ink.warning.color(on: .page)
        TimelineView(.animation) { time in
            let turn = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
            Circle().stroke(AngularGradient(stops: [.init(color: ink.opacity(0), location: 0), .init(color: ink, location: 0.3), .init(color: ink.opacity(0), location: 0.45)],
                                            center: .center), lineWidth: 2)
                .rotationEffect(.degrees(turn * 360))
        }
    }
}

/// The steps and how long each took. A press brings the step's first line to the top.
private struct DeploymentSteps: View {
    let steps: [DeployStep]
    let show: (Int) -> Void

    /// The times come all at once when it is over: one after the other they would push the steps to come aside.
    private var over: Bool { steps.allSatisfy { $0.state != .now && $0.state != .later } }

    var body: some View {
        FlowRow(spacing: 0, lines: 0) {
            ForEach(steps) { step in
                Button { if let seq = step.seq { show(seq) } } label: {
                    HStack(spacing: 6) {
                        Text(step.label).type(.body, .medium).foregroundStyle(ink(step.state))
                        if over, let took = step.took, took >= 0.1 { Text(Format.duration(took)).type(.body).monospacedDigit().foregroundStyle(.fgMuted) }
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: Size.target)
                    .contentShape(.rect)
                }
                .buttonStyle(StepStyle())
                .disabled(step.seq == nil)
            }
        }
        .padding(.leading, -10)
        .animation(.surface, value: steps)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Steps")
    }

    private func ink(_ state: DeployStep.State) -> Ink {
        switch state {
        case .done: .fg
        case .now, .held: .warning
        case .later: .fgSubtle
        case .failed: .danger
        case .stopped: .fgMuted
        }
    }
}

/// The plain style fades what cannot be pressed; a step without lines keeps the ink of its state.
private struct StepStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Things beside each other, going on under each other where the line ends.
struct FlowRow: Layout {
    var spacing: CGFloat = 8
    var lines: CGFloat = 8

    /// What is wider than a whole line gets the line and breaks its own words.
    private func size(of view: LayoutSubview, in width: CGFloat) -> CGSize {
        let own = view.sizeThatFits(.unspecified)
        return own.width > width + 1 ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : own
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (CGSize, [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, widest: CGFloat = 0
        var points: [CGPoint] = []
        for view in subviews {
            let size = size(of: view, in: width)
            // Its own width comes back rounded to the pixel: less than that is no reason for another line.
            if x > 0, x + size.width > width + 1 { x = 0; y += tall + lines; tall = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            tall = max(tall, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + tall), points)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? .infinity, subviews).0 }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(bounds.width, subviews).1) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: ProposedViewSize(size(of: view, in: bounds.width)))
        }
    }
}

/// The settings a deployment ran with, and what each is now where that differs: what putting it back
/// would change.
private struct DeploymentSettings: View {
    let rows: [DeploySetting]
    let config: JSONValue

    var body: some View {
        DialogFrame("Settings Used") {
            Pane {
                if rows.isEmpty { EmptyRow("Everything is automatic") }
                ForEach(rows) { Row($0.name, note: $0.now.map { "Now \($0.inOneLine)" }, value: $0.value).code($0.lang) }
            }
        } footer: {
            WorkButton("Copy as JSON", done: "Copied") { Clipboard.copy(config.prettyPrinted) }
        }
    }
}
