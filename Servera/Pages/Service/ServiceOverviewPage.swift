import SwiftUI

/// What a service shows first: how it is, what happened when something did, how to reach it, and how
/// much it uses. Everything else has a place of its own.
struct ServiceOverviewPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    /// What waits for a deployment, for a restored database alone.
    @State private var changes: [WaitingList.Entry] = []

    var body: some View {
        // What is only worth doing is in the one list; but without a source this row is the only way on.
        // A domain that does not lead here says so in its own row, and tables that are gone in theirs.
        let attention = item.attention?.filter { ($0.idea != true || $0.kind == "source") && !["domain", "tables"].contains($0.kind) } ?? []
        let serves = item.condition.serves
        Page {
            Groups {
                ServiceHead(project: project, item: item)
                ServiceFailure(project: project, item: item)
                if !attention.isEmpty { Pane { ForEach(attention, id: \.self) { needs($0) } } }
                if item.service.database?.engine == "postgres" { LostTables(project: project, item: item) }
                if item.service.restoredFrom != nil || item.service.restoringTo != nil { RestoredFrom(project: project, item: item, changes: $changes) }
                if item.service.kind == "database" {
                    ConnectionString(project: project, item: item) { ServiceReach(project: project, item: item) }
                } else { ServiceReach(project: project, item: item) }
                // Nothing measures the runs of a cron job.
                if serves, item.schedule == nil { ServiceUsage(project: project, item: item) }
                if item.schedule != nil { CronRuns(project: project, item: item) }
                if item.serverless, serves { FunctionRequests(project: project, item: item) }
                UnwellReplicas(item: item)
            }
        }
        .animation(.surface, value: project.losses.all)
        .modifier(WatchesLosses(project: project, item: item))
        .task(id: RestoredFrom.edited(project, item)) {
            guard !RestoredFrom.edited(project, item).isEmpty, let list = try? await WaitingList.of(project) else { return }
            withAnimation(.surface) { changes = list.services ?? [] }
        }
    }

    @ViewBuilder
    private func needs(_ a: ProjAttention) -> some View {
        let open = {
            // A secret is shown by a deployment, whose page says where it was read.
            if a.kind == "secret", let deployment = a.target.flatMap(UUID.init) { return route.open(deployment: deployment) }
            route.open(service: item.id, at: ServicePlace(address: a.tab) ?? .overview, section: a.section, target: a.target)
        }
        if let gone = a.deleted, session.isWorkspaceAdmin {
            // What it misses comes back from here; everything else is mended where it is set.
            Row(a.title, lead: Dot(.warning), note: a.detail, whole: true) {
                WorkButton("Put Back", .secondary, .small) {
                    await model.putBack(gone.id, name: gone.name, toasts: toasts)
                    await project.loadServices()
                }
            }
        } else if a.kind == "port", session.canDeploy, let port = a.ports?.first, item.domains?.contains(where: { $0.targetPort == nil }) == true {
            // Nothing takes the requests it gets, and it listens somewhere else: one press sends them there.
            // Its button says where; of several, all are told.
            Row(a.title, lead: Dot(.warning), note: a.ports?.count == 1 ? nil : a.detail, whole: true) {
                WorkButton("Use Port \(port)", .secondary, .small, goesOn: item.next != nil) { try await project.use("networking.port", .number(Double(port)), for: item, deploys: item.pending == 0, route: route) }
            }
        } else if a.kind == "open", session.canDeploy, let id = item.domains?.first(where: { $0.hostname == a.target })?.id {
            // An address nothing had asked for, which an earlier version opened by itself: a person says whether it stays.
            Row(a.title, lead: Dot(.warning), note: a.detail, whole: true) {
                WorkButton("Keep", .ghost, .small) {
                    try await project.client.patch("/domains/\(id.uuidString)", body: ["keep": true])
                    await project.loadServices()
                }
                WorkButton("Remove", .secondary, .small) {
                    try await project.client.delete("/domains/\(id.uuidString)")
                    await project.loadServices()
                }
            }
        } else if a.tab == "variables", !session.canDeploy {
            // A viewer has no variables to be taken to.
            Row(a.title, lead: Dot(.warning), note: a.detail, whole: true)
        } else if a.idea == true {
            Row(a.title, note: a.detail, value: a.place, action: open)
        } else {
            Row(a.title, lead: Dot(.warning), note: a.detail, value: a.place, whole: true, action: open)
        }
    }
}

// MARK: - How it is

/// The service in one word, large, how long it has been so, and what can be done about it.
struct ServiceHead: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    /// How many of a serverless function run now, from its gateway (ADR 0067).
    @State private var activity: FnActivity?
    /// Its server, while that does not answer and nobody can say how the service is.
    @State private var silent: Silent?

    private struct Silent: Decodable, Sendable {
        let id: UUID
        let name: String
        /// Only an admin of the installation is told more about a server than its name.
        let lastSeenAt: Date?
    }

    var body: some View {
        let word = model.away ? Words.service("unknown") : item.condition.word
        StateHead(tone: word.tone, busy: word.busy) {
            Text(word.label).type(.heading, .semibold).foregroundStyle(.fg).contentTransition(.opacity)
        } aside: {
            TimelineView(.periodic(from: .now, by: word.busy ? 1 : model.away ? 5 : 30)) { time in
                if let aside = aside(word, now: time.date) {
                    let says = Text(aside.says).type(.lead).monospacedDigit().foregroundStyle(.fgMuted)
                    if let open = aside.open { Button(action: open) { says }.buttonStyle(.plain) } else { says.help(aside.exactly ?? "") }
                }
            }
        } actions: {
            actions
        }
        .animation(.surface, value: word)
        .task(id: item.condition.is == "unknown" ? item.deployment?.nodeId : nil) {
            guard item.condition.is == "unknown", let node = item.deployment?.nodeId else { silent = nil; return }
            while !Task.isCancelled {
                let nodes: [Silent]? = try? await project.client.get("/nodes")
                silent = nodes?.first { $0.id == node } ?? silent
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .task(id: item.id) {
            guard item.serverless else { return }
            while !Task.isCancelled {
                activity = (try? await project.client.get("/services/\(item.id.uuidString)/function-activity", query: project.query)) ?? activity
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// Beside the state: how long it has been so, or what there is to know instead. `open` leads to where it is seen to.
    private func aside(_ word: Word, now: Date) -> (says: String, exactly: String?, open: (() -> Void)?)? {
        if model.away { return ("Servera last answered \(Format.ago(model.answeredAt, now: now))", nil, nil) }
        let state = item.condition, d = item.deployment
        func held(_ since: Date?) -> (String, String?, (() -> Void)?)? {
            since.map { (Format.ago($0, now: now).replacing(#/ ago$/#, with: ""), "Since \(Format.dateTime($0))", nil) }
        }
        if word.busy {
            guard let going = item.going else { return nil }
            if let waits = going.waitsFor { return (waits, nil, going.silentPort == nil ? nil : { route.open(service: item.id, at: .settings, section: "networking") }) }
            return going.buildStartedAt == nil ? nil : (Format.stopwatch(now.timeIntervalSince(going.runningSince)), nil, nil)
        }
        if state.is == "unknown" {
            return silent.map { server in
                (server.lastSeenAt.map { "\(server.name) last answered \(Format.ago($0, now: now))" } ?? "\(server.name) does not answer", nil,
                 session.isAdmin ? { route.open(server: server.id) } : nil)
            }
        }
        if let schedule = item.schedule, state.serves {
            return (item.onlyByHand(preview: project.environment?.preview != nil) ? CanvasService.onlyByHand : Schedule.words(schedule), nil, nil)
        }
        // A function comes and goes with its requests: how long its deployment is live is not how long it runs.
        if item.serverless, state.serves { return activity.flatMap { $0.running > 1 ? (Format.plural($0.running, "instance"), nil, nil) : nil } }
        return switch state.is {
        case "online": held(d?.liveAt ?? d?.startedAt)
        case "down", "stopped": held(d?.finishedAt ?? d?.updatedAt)
        default: nil
        }
    }

    private var actions: some View {
        let all = ServiceAction.of(item, admin: session.isWorkspaceAdmin, viewer: !session.canDeploy, running: project.runs(item))
        // What there is to do before anything else can happen is a button; the rest waits in the menu.
        let lead = all.first { $0.button != nil }
        return HStack(spacing: 8) {
            if let going = item.going { Button("View Log") { route.open(deployment: going.id) }.buttonStyle(.pill()) }
            if let lead, let kind = lead.button {
                WorkButton(lead.label(item), kind) { try await project.perform(lead, on: item, route: route, toasts: toasts) }
            }
            if item.service.kind == "database", item.condition.serves { ConnectButton(project: project, item: item) }
            ServiceMore(project: project, item: item, lead: lead)
        }
    }
}

/// The schedules offered wherever one is set.
enum Cron {
    static let presets = [("Every 15 minutes", "*/15 * * * *"), ("Hourly", "0 * * * *"), ("Daily at 03:00", "0 3 * * *"), ("Weekly", "0 3 * * 1")]
}

// MARK: - What happened

/// Why it is down, or why its newest deployment did not take over, with the button to what mends it.
private struct ServiceFailure: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @State private var newest: Deployment?

    private var down: Bool { item.condition.is == "down" }
    private var failed: Bool { !down && item.condition.lastFailed == true && item.condition.doing == nil }

    var body: some View {
        if down || failed {
            let own = item.deployment.flatMap { [.failed, .crashed].contains($0.status) ? $0 : nil }
            let deployment = (down ? own : nil) ?? item.failed ?? newest ?? item.deployment
            let problem = why(deployment)
            VStack(alignment: .leading, spacing: 0) {
                if failed { Text("The last deployment \(problem.held ? "was held back" : "failed")").type(.body, .semibold).foregroundStyle(.fg).padding(.bottom, 4).accessibilityAddTraits(.isHeader) }
                Text((problem.held ? problem.detail : nil) ?? problem.summary).type(.lead).lineSpacing(3).foregroundStyle(.fg)
                if let line = problem.line { Text(line).type(.caption, mono: true).lineSpacing(3).foregroundStyle(.fg).padding(.top, 6) }
                FlowRow(spacing: 8, lines: 8) {
                    if let fix = problem.fix {
                        FixButton(fix: fix, item: item, project: project, checks: deployment?.checksURL) { route.open(deployment: $0.id) }
                    }
                    // What a running one printed is in the service's log, not in its deployment's.
                    if let deployment, deployment.status == .failed {
                        Button("View Log") { route.open(deployment: deployment.id) }.buttonStyle(.pill())
                    } else {
                        Button("View Logs") { route.open(service: item.id, at: .logs) }.buttonStyle(.pill())
                    }
                }
                .padding(.top, 16)
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onPane()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("service-failure")
            .task(id: item.id) {
                guard item.failed == nil, own == nil else { return }
                let list: [Deployment]? = try? await project.client.get("/services/\(item.id.uuidString)/deployments", query: project.query)
                newest = list?.first { [.failed, .crashed].contains($0.status) }
            }
        }
    }
}

private extension ServiceFailure {
    func why(_ deployment: Deployment?) -> DeployProblem {
        if down, (item.replicas ?? []).contains(where: { $0.oomKilled == true }) {
            return DeployProblem(title: "It ran out of memory", fix: .place("Raise Memory", .settings, section: "scale"))
        }
        return deployment?.problem ?? DeployProblem(title: "It stopped by itself")
    }
}

// MARK: - How to reach it

/// Its addresses, each to open and to copy. The private one shows only where nothing is public.
struct ServiceReach: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Toasts.self) private var toasts
    @Environment(Route.self) private var route
    @Environment(\.openURL) private var openURL
    @State private var proxies: [SvcTCPProxy] = []
    @State private var all = false
    /// The first account's name and password, once they are read.
    @State private var account: (user: String?, password: String)?
    /// Its password is sealed, or was taken away since: nobody is told of an account they cannot use.
    @State private var noAccount = false
    @Environment(Session.self) private var session
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size
    private var large: Bool { size.isAccessibilitySize }
    /// What is said of an address stands under it, where it would leave the address no room.
    private var under: Bool { large || !wide }

    var body: some View {
        let domains = (item.domains ?? []).ordered
        let open = !domains.isEmpty || !proxies.isEmpty
        // A cron job answers nobody, and what never ran has no address yet.
        if open || (item.schedule == nil && item.condition.is != "none") {
            Pane {
                ForEach(all ? domains : Array(domains.prefix(3)), id: \.identity) { domain in
                    let state = domain.word.map { word in
                        Button { route.open(service: item.id, at: .settings, section: "networking", target: domain.hostname) } label: {
                            Text(word.label).type(under ? .caption : .body).foregroundStyle(word.tone.ink).lineLimit(large ? 3 : 1).fixedSize(horizontal: !large, vertical: true)
                                .frame(minHeight: under ? nil : Size.target).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            if domain.openable, let url = domain.url(project.installation) {
                                Button { openURL(url) } label: {
                                    HostName(domain.shown, opens: true)
                                }
                                .buttonStyle(AddressStyle())
                                .accessibilityLabel(domain.shown)
                                .accessibilityHint("Opens it")
                            } else {
                                HostName(domain.hostname).type(.body, .medium).foregroundStyle(.fg)
                            }
                            if under { state }
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if !under { state }
                        CopyButton(domain.localHostname == nil ? domain.hostname : domain.url(project.installation)?.absoluteString ?? domain.shown,
                                   label: "Copy \(domain.shown)")
                            .padding(.trailing, -10)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .frame(minHeight: Size.row)
                }
                if domains.count > 3, !all { ActionRow("Show \(domains.count - 3) More") { withAnimation(.surface) { all = true } } }
                if let signIn = item.signIn, session.canDeploy { signInRow(signIn, at: domains.primary) }
                ForEach(proxies) { proxy in
                    let address = "\(proxy.domain):\(proxy.publicPort)"
                    let port = HStack(spacing: 6) {
                        Icon(.arrowRight, size: 14).foregroundStyle(.fgSubtle).accessibilityLabel("to port")
                        Text(String(proxy.applicationPort)).type(.body).monospacedDigit().foregroundStyle(.fgMuted)
                    }
                    .fixedSize()
                    let name = HostName(address).type(.body, .medium).foregroundStyle(.fg)
                    HStack(spacing: 16) {
                        // On a phone it goes under an address that needs the width.
                        ViewThatFits(in: .horizontal) {
                            if under { HStack(spacing: 16) { name.fixedSize(); Spacer(minLength: 0); port } } else { HStack(spacing: 16) { name.frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading); port } }
                            VStack(alignment: .leading, spacing: 2) { name; port }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        CopyButton(address).padding(.trailing, -10)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .frame(minHeight: Size.row)
                }
                if !open {
                    let host = "\(item.service.slug ?? item.service.name).servera.internal" + (item.config?.networking?.port.map { ":\($0)" } ?? "")
                    let generates = item.service.kind == "app" && session.canDeploy
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 2) {
                                HostName(host).type(.body, .medium).foregroundStyle(.fg)
                                if under { Text("Private").type(.caption).foregroundStyle(.fgMuted) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if !under { Text("Private").type(.body).foregroundStyle(.fgMuted).fixedSize() }
                            HStack(spacing: 8) {
                                if wide, generates { WorkButton("Generate Domain", .secondary, .small) { try await generate() } }
                                CopyButton(host).padding(.trailing, -10)
                            }
                        }
                        .padding(.vertical, 10)
                        .frame(minHeight: Size.row)
                        if !wide, generates { WorkButton("Generate Domain", .secondary, .small) { try await generate() }.padding(.bottom, 16) }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .task(id: item.id) {
                proxies = (try? await project.client.get("/services/\(item.id.uuidString)/tcp-proxies", query: project.query)) ?? proxies
            }
            .task(id: item.signIn) { await readAccount() }
        }
    }

    /// Who to sign in as the first time, where the template made an account: nobody else would say.
    @ViewBuilder
    private func signInRow(_ signIn: FirstSignIn, at domain: DomainSummary?) -> some View {
        if !noAccount {
            HStack(spacing: 16) {
                // On a phone the two are too long for one line.
                (wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: -4))) {
                    Group {
                        if let path = signIn.path, let url = domain?.url(project.installation).flatMap({ URL(string: path, relativeTo: $0) }) {
                            Button("First sign-in at \(path)") { openURL(url) }.buttonStyle(AddressStyle())
                        } else { Text("First sign-in").type(.body, .medium).foregroundStyle(.fg) }
                    }
                    .multilineTextAlignment(.leading)
                    .lineLimit(large ? 2 : 1)
                    if wide { Spacer(minLength: 0) }
                    if let account {
                        Text([account.user, DatabaseWay.dots].compactMap(\.self).joined(separator: "  ")).type(wide ? .body : .caption).foregroundStyle(.fgMuted)
                            .lineLimit(large ? 2 : 1).truncationMode(.middle).accessibilityLabel(account.user ?? "")
                            .padding(.bottom, wide ? 0 : 10)
                    }
                }
                if !wide { Spacer(minLength: 0) }
                if let account { CopyButton(account.password, label: "Copy Password").padding(.trailing, -10) }
            }
            .padding(.horizontal, 20)
            .frame(minHeight: Size.row)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("first-sign-in")
        }
    }

    private func readAccount() async {
        struct Held: Decodable, Sendable { let resolved: [String: String]?, sealed: [String]? }
        account = nil
        noAccount = false
        guard let signIn = item.signIn, session.canDeploy,
              let held: Held = try? await project.client.get("/services/\(item.id.uuidString)/variables", query: project.query) else { return }
        let values = held.resolved ?? [:]
        guard held.sealed?.contains(signIn.passwordVariable) != true, let password = values[signIn.passwordVariable], !password.isEmpty else { noAccount = true; return }
        account = (signIn.userVariable.flatMap { values[$0] } ?? signIn.user, password)
    }

    private func generate() async throws {
        let _: DomainSummary = try await project.client.call("POST", "/services/\(item.id.uuidString)/domains", query: project.query, body: Empty())
        await project.loadServices()
    }
}

/// An address that opens: the text's own colour, underlined under the pointer.
struct AddressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Address(configuration: configuration) }

    private struct Address: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .type(.body, .medium)
                .foregroundStyle(.fg)
                .underline(hovered)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .frame(minHeight: Size.target)
                .contentShape(.rect)
                .onHover { hovered = $0 }
        }
    }
}

extension DomainSummary {
    /// What is in the way, when it does not serve yet; nothing when it does.
    var word: Word? {
        switch dns?.state {
        case "live", "local", "unchecked", nil: nil
        case "ready": Word(dns?.provider == "Cloudflare" ? "Waiting for Cloudflare" : "Waiting for certificate", .warning, busy: true)
        case "proxied": Word("Behind Cloudflare proxy", .warning)
        case "elsewhere": Word(dns?.provider.flatMap { $0.isEmpty ? nil : "Points to \($0)" } ?? "Points elsewhere", .warning)
        case "missing": Word("No DNS record", .warning)
        case "error": Word("Check failed", .danger)
        default: Word("Checking…", .neutral, busy: true)
        }
    }
}

// MARK: - How much it uses

/// Requests, CPU and memory over the last day: a word, its figure and its line.
struct ServiceUsage: View {
    let project: ProjectModel
    let item: CanvasService
    @State private var resources: ResourceMetrics?
    @State private var http: HTTPMetrics?
    /// Why nobody can say how many requests there are.
    @State private var failure: String?
    @State private var now = Date.now
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    private var answers: Bool { item.service.kind != "database" && !(item.domains ?? []).isEmpty }

    var body: some View {
        let points = resources?.points ?? [], limits = item.config?.deploy?.resources, rate = http?.rate ?? []
        let window = now.addingTimeInterval(-86400)...now
        let figure: Trend.Figure = rate.last.map { .known(Format.perMinute($0.value)) } ?? (http == nil && failure == nil ? .loading : .unknown(failure))
        let requests = Trend("Requests", figure, points: rate, window: window, format: Format.perMinute)
        let cpu = Trend("CPU", item.cpuPercent.map { .known(Format.percent($0)) } ?? .unknown(nil), points: points.map { ($0.ts, $0.cpuPercent) }, window: window,
                        limit: limits?.cpus.flatMap { $0 > 0 ? $0 * 100 : nil }, format: Format.percent)
        let memory = Trend("Memory", item.memoryMB.map { .known(Format.megabytes($0)) } ?? .unknown(nil), points: points.map { ($0.ts, $0.memoryBytes / 1_048_576) }, window: window,
                           limit: limits?.memoryMB.flatMap { $0 > 0 ? $0 : nil }, format: Format.megabytes)
        Group {
            if wide {
                HStack(spacing: 12) {
                    if answers { requests }
                    cpu
                    memory
                }
            } else {
                VStack(spacing: 12) {
                    if answers { requests }
                    if size.isAccessibilitySize { cpu; memory } else { HStack(spacing: 12) { cpu; memory } }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Usage over the last day")
        .task(id: "\(item.id) \(answers)") {
            while !Task.isCancelled {
                let path = "/services/\(item.id.uuidString)", query = project.query.merging(["since": "24h"]) { $1 }
                async let used: ResourceMetrics? = try? project.client.get("\(path)/metrics", query: query)
                if answers {
                    do { http = try await project.client.get("\(path)/http-metrics", query: query); failure = nil } catch { if !Task.isCancelled { failure = error.localizedDescription } }
                }
                resources = await used ?? resources
                now = .now
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

extension HTTPMetrics {
    /// Requests a minute, by the steps they were counted in. The newest step is still being counted, so
    /// it says less than there is and is left out.
    var rate: [(date: Date, value: Double)] {
        guard points.count > 1 else { return [] }
        let minutes = points[1].ts.timeIntervalSince(points[0].ts) / 60
        return points.dropLast().map { ($0.ts, $0.requests / minutes) }
    }
}

// MARK: - Replicas

/// Only the replicas that are not well, while the others keep it online.
private struct UnwellReplicas: View {
    let item: CanvasService
    @Environment(InstallationModel.self) private var model
    @State private var nodes: [NodeSummary] = []

    var body: some View {
        let unwell = replicas
        if !item.serverless, item.condition.serves, (item.replicas?.count ?? 0) > 1, !unwell.isEmpty {
            Pane {
                ForEach(unwell, id: \.index) { index, replica in
                    let starting = replica.state == "starting"
                    Row("Replica \(index + 1)" + (server(index).map { " on \($0)" } ?? ""), lead: Dot(starting ? .warning : .danger),
                        note: [replica.oomKilled == true ? "Out of memory" : replica.state?.capitalizedFirst, replica.detail].compactMap { $0.flatMap { $0.isEmpty ? nil : $0 } }.joined(separator: ": "),
                        value: starting ? nil : Format.bytes(replica.memoryBytes))
                }
            }
            .task { nodes = (try? await model.installation.client().get("/nodes")) ?? [] }
        }
    }

    /// In order, by the number their container's name ends in.
    private var replicas: [(index: Int, replica: Replica)] {
        (item.replicas ?? []).enumerated()
            .map { offset, replica in (index: replica.name?.split(separator: "-").last.flatMap { Int($0) } ?? offset, replica: replica) }
            .filter { $0.replica.oomKilled == true || !["healthy", "idle"].contains($0.replica.state ?? "") }
            .sorted { $0.index < $1.index }
    }

    private func server(_ index: Int) -> String? {
        let spread = item.deployment?.replicaNodes ?? []
        let id = spread.indices.contains(index) ? spread[index] : item.deployment?.nodeId
        return nodes.first { $0.id == id }?.name
    }
}
