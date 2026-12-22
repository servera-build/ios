import SwiftUI

/// What a service shows first: how it is, what happened when something did, how to reach it, and how
/// much it uses. Everything else has a place of its own.
struct ServiceOverviewPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        let serves = item.condition.serves
        Page {
            Groups {
                ServiceHead(project: project, item: item)
                ServiceFailure(project: project, item: item)
                if let attention = item.attention, !attention.isEmpty {
                    Pane {
                        ForEach(attention, id: \.self) { a in
                            Row(a.title, lead: Dot(.warning), note: a.detail, value: a.place) {
                                route.open(service: item.id, at: ServicePlace(address: a.tab) ?? .overview, section: a.section)
                            }
                        }
                    }
                }
                ServiceReach(project: project, item: item)
                // Nothing measures the runs of a cron job.
                if serves, item.schedule == nil { ServiceUsage(project: project, item: item) }
                if item.schedule != nil { CronRuns(project: project, item: item) }
                if item.serverless, serves { FunctionRequests(project: project, item: item) }
                UnwellReplicas(item: item)
            }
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
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    /// A serverless function says whether it runs now, from its gateway (ADR 0067).
    @State private var activity: FnActivity?

    var body: some View {
        let word = item.condition.word
        // One line where it fits; on a phone a long word has a line of its own.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                title(word).lineLimit(1)
                Spacer(minLength: 16)
                actions
            }
            VStack(alignment: .leading, spacing: 16) {
                title(word)
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: item.id) {
            guard item.serverless else { return }
            while !Task.isCancelled {
                activity = (try? await project.client.get("/services/\(item.id.uuidString)/function-activity", query: project.query)) ?? activity
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func title(_ word: Word) -> some View {
        HStack(spacing: 14) {
            Dot(word.tone, busy: word.busy, size: 12)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(word.busy ? word.label : activity.flatMap { $0.serverless ? $0.summary : nil } ?? word.label)
                    .type(.heading, .semibold)
                    .foregroundStyle(.fg)
                    .contentTransition(.opacity)
                if let aside = aside(word) {
                    Text(aside).type(.lead).monospacedDigit().foregroundStyle(.fgMuted)
                }
            }
        }
        .animation(.surface, value: word)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("service-state")
    }

    private func aside(_ word: Word) -> String? {
        if word.busy { return nil }
        let state = item.condition, d = item.deployment
        if let schedule = item.schedule, state.serves { return "\(Cron.words(schedule)) (UTC)" }
        if state.is == "none", !item.hasSource { return "Connect a repository or an image in Settings" }
        // How long its deployment is live says nothing of how long it has been idle.
        if activity?.serverless == true { return nil }
        guard let since = d?.status == .active ? (d?.liveAt ?? d?.startedAt) : (d?.finishedAt ?? d?.updatedAt) else { return nil }
        return Format.ago(since).replacing(#/ ago$/#, with: "")
    }

    @ViewBuilder
    private var actions: some View {
        let all = ServiceAction.of(item, admin: session.isWorkspaceAdmin, viewer: session.workspace?.role == "viewer")
        // What there is to do before anything else can happen is a button; the rest waits in the menu.
        let lead = all.first.flatMap { [.deploy, .wake, .run].contains($0) ? $0 : nil }
        HStack(spacing: 8) {
            // The first one is the deployment itself, not one that comes after it.
            if let next = item.next ?? item.deployment.flatMap({ $0.inProgress ? $0 : nil }), lead == nil {
                Button("View Build") { route.open(deployment: next.id) }.buttonStyle(.pill())
            }
            if let lead {
                WorkButton(lead.label(item), .primary) { try await project.perform(lead, on: item, route: route, toasts: toasts) }
            }
            if item.condition.serves, let domain = item.domains?.primary, let url = domain.url(project.installation) {
                Button { openURL(url) } label: {
                    HStack(spacing: 6) {
                        Text("Open")
                        Icon(.arrowUpRight, size: 16).foregroundStyle(.fgMuted)
                    }
                }
                .buttonStyle(.pill())
                .accessibilityIdentifier("open-service")
            }
            if all.contains(where: { $0 != lead }) {
                Menu { ServiceActionItems(project: project, item: item, lead: lead) } label: {
                    Icon(.ellipsis).foregroundStyle(.fg).frame(width: Size.button, height: Size.button)
                }
                .menuIndicator(.hidden)
                .menuStyle(.button)
                .buttonStyle(QuietRound(filled: true))
                .fixedSize()
                .accessibilityLabel("More")
                .accessibilityIdentifier("service-menu")
            }
        }
    }
}

extension FnActivity {
    /// "Idle", "1 instance", "2 instances · 3 in flight".
    var summary: String {
        if starting > 0, running == 0 { return "Starting" }
        if running == 0 { return paused > 0 ? "Paused" : "Idle" }
        let instances = Format.plural(running, "instance")
        return inFlight > 0 ? "\(instances) · \(inFlight) in flight" : instances
    }
}

/// Schedules, as people say them.
enum Cron {
    static let presets = [("Every 15 minutes", "*/15 * * * *"), ("Hourly", "0 * * * *"), ("Daily at 03:00", "0 3 * * *"), ("Weekly", "0 3 * * 1")]

    static func words(_ schedule: String) -> String {
        let schedule = schedule.trimmingCharacters(in: .whitespaces)
        return presets.first { $0.1 == schedule }?.0.lowercased() ?? schedule
    }
}

// MARK: - What happened

/// Why it is down, or why its newest deployment did not take over, with the button to what mends it.
private struct ServiceFailure: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @State private var newest: Deployment?

    private var down: Bool { item.condition.is == "down" }
    private var failed: Bool { !down && item.condition.lastFailed == true && item.condition.doing == nil }

    var body: some View {
        if down || failed {
            let own = item.deployment.flatMap { [.failed, .crashed].contains($0.status) ? $0 : nil }
            let deployment = (down ? own : nil) ?? item.failed ?? newest ?? item.deployment
            let problem = why(deployment)
            VStack(alignment: .leading, spacing: 0) {
                if failed { Text("The last deployment failed").type(.body).foregroundStyle(.fgMuted).padding(.bottom, 4) }
                Text(problem.title).type(.subtitle, .semibold).foregroundStyle(.fg)
                if let detail = problem.detail { Text(detail).type(.lead).lineSpacing(3).foregroundStyle(.fg).padding(.top, 4) }
                if let line = problem.line { Text(line).type(.caption, mono: true).lineSpacing(3).foregroundStyle(.fg).padding(.top, 8) }
                FlowRow(spacing: 8, lines: 8) {
                    if let fix = problem.fix, session.canDeploy, fix != .latest, fix != .checks { Button(fix.label) { route.open(fix, of: item.id) }.buttonStyle(.pill(.primary)) }
                    Button("View Logs") {
                        if let deployment { route.open(deployment: deployment.id) } else { route.open(service: item.id, at: .logs) }
                    }
                    .buttonStyle(.pill())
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
            return DeployProblem(title: "It ran out of memory", fix: .place("Raise Its Memory", .settings, section: "scale"))
        }
        return deployment?.problem ?? DeployProblem(title: "It stopped by itself", detail: deployment?.statusDetail.flatMap { $0.isEmpty ? nil : $0 })
    }
}

// MARK: - How to reach it

/// Its addresses, each to open and to copy. The private one shows only where nothing is public.
struct ServiceReach: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @State private var proxies: [SvcTCPProxy] = []
    @State private var all = false

    var body: some View {
        let domains = (item.domains ?? []).ordered
        let open = !domains.isEmpty || !proxies.isEmpty
        // A cron job answers nobody, and what never ran has no address yet.
        if open || (item.schedule == nil && item.condition.is != "none") {
            Pane {
                ForEach(all ? domains : Array(domains.prefix(3)), id: \.identity) { domain in
                    let word = domain.word
                    HStack(spacing: 16) {
                        Group {
                            if domain.openable, let url = domain.url(project.installation) {
                                Button(domain.shown) { openURL(url) }.buttonStyle(AddressStyle())
                            } else {
                                Text(domain.hostname).type(.body, .medium).foregroundStyle(.fg)
                            }
                        }
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let word { Text(word.label).type(.body).foregroundStyle(word.tone.ink).lineLimit(1).fixedSize() }
                        CopyButton(domain.localHostname == nil ? domain.hostname : domain.url(project.installation)?.absoluteString ?? domain.shown,
                                   label: "Copy \(domain.shown)")
                            .padding(.trailing, -10)
                    }
                    .padding(.horizontal, 20)
                    .frame(minHeight: Size.row)
                }
                if domains.count > 3, !all { ActionRow("Show \(domains.count - 3) More") { withAnimation(.surface) { all = true } } }
                ForEach(proxies) { proxy in
                    Row("\(proxy.domain):\(String(proxy.publicPort))") {
                        HStack(spacing: 6) {
                            Icon(.arrowRight, size: 14).foregroundStyle(.fgSubtle)
                            Text(String(proxy.applicationPort)).type(.body).monospacedDigit().foregroundStyle(.fgMuted)
                            CopyButton("\(proxy.domain):\(proxy.publicPort)").padding(.trailing, -10)
                        }
                    }
                }
                if !open {
                    let host = "\(item.service.slug ?? item.service.name).servera.internal" + (item.config?.networking?.port.map { ":\($0)" } ?? "")
                    Row(host, value: "Private") {
                        HStack(spacing: 8) {
                            if item.service.kind == "app" { WorkButton("Add Address", .secondary, .small) { try await generate() } }
                            CopyButton(host).padding(.trailing, -10)
                        }
                    }
                }
            }
            .task(id: item.id) {
                proxies = (try? await project.client.get("/services/\(item.id.uuidString)/tcp-proxies", query: project.query)) ?? proxies
            }
        }
    }

    private func generate() async throws {
        let domain: DomainSummary = try await project.client.call("POST", "/services/\(item.id.uuidString)/domains", query: project.query, body: Empty())
        toasts.show("\(domain.hostname) added")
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
        case "ready": Word("Waiting for certificate", .warning, busy: true)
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
    @Environment(\.isWide) private var wide

    private var answers: Bool { item.service.kind != "database" && !(item.domains ?? []).isEmpty }

    var body: some View {
        let points = resources?.points ?? [], limits = item.config?.deploy?.resources
        let requests = Trend("Requests", value: Format.count(Int(http?.summary?.requests ?? 0)),
                             points: (http?.points ?? []).map { ($0.ts, $0.requests) }) { Format.count(Int($0.rounded())) }
        let cpu = Trend("CPU", value: Format.percent(item.cpuPercent ?? 0), points: points.map { ($0.ts, $0.cpuPercent) },
                        limit: limits?.cpus.flatMap { $0 > 0 ? $0 * 100 : nil }, format: Format.percent)
        let memory = Trend("Memory", value: Format.megabytes(item.memoryMB ?? 0), points: points.map { ($0.ts, $0.memoryBytes / 1_048_576) },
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
                    HStack(spacing: 12) { cpu; memory }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Usage over the last day")
        .task(id: item.id) {
            while !Task.isCancelled {
                let path = "/services/\(item.id.uuidString)", query = project.query.merging(["since": "24h"]) { $1 }
                resources = (try? await project.client.get("\(path)/metrics", query: query)) ?? resources
                if answers { http = (try? await project.client.get("\(path)/http-metrics", query: query)) ?? http }
                try? await Task.sleep(for: .seconds(60))
            }
        }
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
