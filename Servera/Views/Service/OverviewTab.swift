import Charts
import SwiftUI

/// The panel's Overview, as the dashboard lays it out (OverviewTab.tsx): how the service is doing and
/// what to do about it, its addresses and where it runs, its activity, and its last deploys.
struct OverviewTab: View {
    /// Changes made elsewhere wake the loop below (the Mac); without, it polls.
    @Environment(LiveChanges.self) private var live: LiveChanges?
    let context: ServiceContext
    let showTab: (PanelTab) -> Void
    let openDeployment: (Deployment) -> Void
    @State private var deployments: [Deployment] = []
    @State private var toast: Toast?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                #if os(macOS)
                StatusHero(context: context, toast: $toast, showLogs: { showTab(.logs) }, openSettings: { section in
                    MacLinks.shared.serviceSection = (context.service.id, section)
                    showTab(.settings)
                })
                if let attention = context.item.attention, !attention.isEmpty {
                    MacServiceAttention(context: context, items: attention, showTab: showTab)
                }
                #else
                StatusHero(context: context, toast: $toast, showLogs: { showTab(.logs) })
                #endif
                Facts(context: context, toast: $toast)
                #if os(macOS)
                // A cron job's runs (CronRuns.tsx); the iPhone has them later.
                if let schedule = context.item.config?.deploy?.cronSchedule, !schedule.isEmpty {
                    MacCronRuns(context: context)
                }
                #endif
                if context.item.config?.source?.type == "code", context.item.deployment?.status == .active {
                    FnActivitySection(context: context)
                }
                if context.service.kind != "bucket" {
                    Activity(context: context)
                }
                #if os(macOS)
                if MacReplicas.shows(context.item) {
                    MacReplicas(context: context)
                }
                #endif
                recentDeploys
            }
            .padding(20)
            .padding(.bottom, 20)
        }
        .refreshable { await context.reload(); await loadDeployments() }
        .task(id: context.service.id) {
            while !Task.isCancelled {
                await loadDeployments()
                await LiveChanges.wait(live, seconds: 5, project: context.projectID)
            }
        }
        .toast($toast)
    }

    @ViewBuilder
    private var recentDeploys: some View {
        let recent = Array(deployments.prefix(3))
        if context.service.kind != "bucket", !recent.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeading(title: "Deploys") {
                    if deployments.count > 3, context.service.kind != "database" {
                        Button("All deploys") { showTab(.deployments) }
                            .font(.ui.footnote)
                            .foregroundStyle(Theme.fgMuted)
                    }
                }
                ForEach(recent) { d in
                    Button { openDeployment(d) } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(d.status == .active ? Theme.success : DeploymentTone.of(d.status))
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.title)
                                    .font(.ui.subheadline)
                                    .foregroundStyle(Theme.fg)
                                    .lineLimit(1)
                                Text(reason(d) ?? "\(relativeTime(d.createdAt)) \(triggerName(d.trigger))")
                                    .font(.ui.caption)
                                    .foregroundStyle(failing(d) ? Theme.danger : Theme.fgSubtle)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                        }
                        .padding(.vertical, 8)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func failing(_ d: Deployment) -> Bool { d.status == .failed || d.status == .crashed }

    /// Why a deployment is where it is, when that is worth a line (lib/status.ts, deploymentReason).
    private func reason(_ d: Deployment) -> String? {
        guard let detail = d.statusDetail, !detail.isEmpty else { return nil }
        return [.failed, .crashed, .skipped, .waiting].contains(d.status) ? detail : nil
    }

    private func loadDeployments() async {
        if let list: [Deployment] = try? await context.client.get("/services/\(context.service.id.uuidString)/deployments",
                                                                   query: context.query.merging(["limit": "30"]) { $1 }) {
            deployments = list
        }
    }
}

/// The colour of a deployment's state, as its dot shows it.
enum DeploymentTone {
    static func of(_ status: DeploymentStatus) -> Color {
        switch status {
        case .active: Theme.success
        case .queued, .building, .deploying: Theme.warning
        case .waiting, .moving: Theme.fgMuted
        case .failed, .crashed: Theme.danger
        default: Theme.fgSubtle
        }
    }

    static func label(_ status: DeploymentStatus) -> String {
        switch status {
        case .waiting: "Waiting"
        case .moving: "Moving"
        case .queued: "Queued"
        case .building: "Building"
        case .deploying: "Deploying"
        case .active: "Running"
        case .failed: "Failed"
        case .crashed: "Crashed"
        case .removed: "Removed"
        case .cancelled: "Cancelled"
        case .skipped: "Skipped"
        case .unknown: "Unknown"
        }
    }
}

// MARK: - Status

/// How the service is doing, in a word, and the one or two things to do about it.
private struct StatusHero: View {
    let context: ServiceContext
    @Binding var toast: Toast?
    let showLogs: () -> Void
    /// Opens the service's Settings at a section: the Mac's fix button on a failure.
    var openSettings: ((String) -> Void)? = nil
    @State private var busy: String?
    #if os(macOS)
    /// What a serverless function is doing, for its heading (functionActivity.ts).
    @State private var activity: FnActivity?
    #endif

    private var item: CanvasService { context.item }
    private var current: Deployment? { item.next ?? item.deployment }
    private var asleep: Bool { item.asleep == true && item.next == nil }
    private var schedule: String? { item.config?.deploy?.cronSchedule.flatMap { $0.isEmpty ? nil : $0 } }

    var body: some View {
        if let d = item.deployment, d.status == .failed || d.status == .crashed {
            failed(d)
        } else {
            healthy
        }
    }

    private func failed(_ d: Deployment) -> some View {
        let oom = item.replicas?.contains { $0.oomKilled == true } == true
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle().fill(Theme.danger).frame(width: 10, height: 10)
                Text(DeploymentTone.label(d.status))
                    .font(.ui.title3.weight(.bold))
                    .foregroundStyle(Theme.danger)
                Text(relativeTime(d.finishedAt ?? d.updatedAt ?? d.createdAt))
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fgMuted)
            }
            Text(oom ? "It ran out of memory. Raise its memory limit or find what holds on to memory."
                     : (d.statusDetail.flatMap { $0.isEmpty ? nil : $0 } ?? "It stopped without a message."))
                .font(.ui.callout)
                .foregroundStyle(Theme.fg)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                SmallButton(title: "Redeploy", systemImage: "arrow.counterclockwise", primary: true, busy: busy == "redeploy") {
                    Task { await redeploy(d) }
                }
                SmallButton(title: "View Logs", systemImage: "text.alignleft", action: showLogs)
                if let openSettings, let fix = fix(d, oom: oom) {
                    SmallButton(title: fix.label, systemImage: "slider.horizontal.3") { openSettings(fix.section) }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.danger.opacity(0.12), in: .rect(cornerRadius: Theme.panel))
    }

    /// Where the fix is, when the failure says it (OverviewTab.tsx): the memory limit, or the build's settings.
    private func fix(_ d: Deployment, oom: Bool) -> (section: String, label: String)? {
        if oom { return ("scale", "Memory Limit") }
        let detail = d.statusDetail ?? ""
        if item.config?.source?.type == "repo",
           detail.range(of: "dockerfile|build/start commands|build command|start command", options: [.regularExpression, .caseInsensitive]) != nil {
            return ("build", "Build Settings")
        }
        return nil
    }

    private var healthy: some View {
        let status = NodeStatus(item)
        let d = item.deployment
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                titles(status, d)
                Spacer(minLength: 8)
                actions(d)
            }
            VStack(alignment: .leading, spacing: 14) {
                titles(status, d)
                actions(d)
            }
        }
        #if os(macOS)
        .task(id: "\(context.service.id)-\(item.config?.deploy?.scale != nil)") { await followActivity() }
        #endif
    }

    private func titles(_ status: NodeStatus, _ d: Deployment?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                StatusDot(tone: status.tone, pulsing: status.busy)
                Text(heading(status, d))
                    .font(.ui.title3.weight(.semibold))
                    .foregroundStyle(Theme.fg)
            }
            if let summary = summary(d) {
                Text(summary)
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fgMuted)
                    .lineLimit(2)
            }
        }
    }

    @ViewBuilder
    private func actions(_ d: Deployment?) -> some View {
        HStack(spacing: 8) {
            if d == nil, item.config?.source?.type != nil {
                SmallButton(title: "Deploy Now", primary: true, busy: busy == "deploy") { Task { await deployNow() } }
            }
            if asleep {
                SmallButton(title: "Wake Up", primary: true, busy: busy == "wake") { Task { await wake() } }
            }
            if schedule != nil, d?.status == .active {
                SmallButton(title: "Run Now", systemImage: "play.fill", primary: true, busy: busy == "run") { Task { await runNow() } }
            }
            if let d, !d.inProgress {
                SmallButton(title: "Redeploy", systemImage: "arrow.counterclockwise", busy: busy == "redeploy") {
                    Task { await redeploy(d) }
                }
            }
            if d?.status == .active, let url = openURL {
                Link(destination: url) {
                    HStack(spacing: 5) {
                        Text("Open")
                        Image(systemName: "arrow.up.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                    }
                    .font(.ui.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fg)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
                    .fixedSize()
                }
            }
        }
    }

    private var openURL: URL? {
        (item.domains ?? []).primary?.url(context.installation)
    }

    private func heading(_ status: NodeStatus, _ d: Deployment?) -> String {
        if asleep { return "Asleep" }
        #if os(macOS)
        if d?.status == .active, item.next == nil, schedule == nil, let a = activity, a.serverless {
            if a.starting > 0 && a.running == 0 { return "Starting" }
            if a.running == 0 { return a.paused > 0 ? "Paused" : "Idle" }
            let n = "\(a.running) \(a.running == 1 ? "instance" : "instances")"
            return a.inFlight > 0 ? "\(n) · \(a.inFlight) in flight" : n
        }
        #endif
        if d?.status == .active, item.next == nil { return schedule != nil ? "Scheduled" : "Online" }
        return status.label
    }

    #if os(macOS)
    /// A serverless function's activity, every five seconds while its Overview is open.
    private func followActivity() async {
        guard item.config?.source?.type == "code", item.config?.deploy?.scale != nil else { activity = nil; return }
        while !Task.isCancelled {
            if let next: FnActivity = try? await context.client.get("/services/\(context.service.id.uuidString)/function-activity",
                                                                     query: context.query), next != activity {
                activity = next
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }
    #endif

    private func summary(_ d: Deployment?) -> String? {
        if asleep { return "Wakes on its first request" }
        guard let d = current else {
            return item.config?.source?.type != nil ? "Not deployed yet" : "Connect a repository or an image in Settings"
        }
        if d.status == .active {
            #if os(macOS)
            if let schedule { return "\(d.title) · runs \(MacCron.describe(schedule)) (UTC)" }
            #else
            if let schedule { return "\(d.title) · runs \(schedule) (UTC)" }
            #endif
            return "\(d.title) · \(relativeTime(d.liveAt ?? d.startedAt ?? d.updatedAt ?? d.createdAt))"
        }
        if d.inProgress { return "Started \(relativeTime(d.createdAt))" }
        if d.status == .removed { return "Stopped \(relativeTime(d.finishedAt ?? d.updatedAt ?? d.createdAt))" }
        return nil
    }

    // MARK: Actions

    private func run(_ key: String, done: String, _ work: () async throws -> Void) async {
        busy = key
        defer { busy = nil }
        do {
            try await work()
            toast = Toast(text: done)
            await context.reload()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func redeploy(_ d: Deployment) async {
        guard await OwnerCheck.confirm("Redeploy \(context.service.name)") else { return }
        await run("redeploy", done: "Redeploying \(context.service.name)") {
            let started: Deployment = try await context.client.post("/deployments/\(d.id.uuidString)/redeploy", body: Empty())
            DeployActivities.start(started, context: context)
        }
    }

    private func deployNow() async {
        guard await OwnerCheck.confirm("Deploy \(context.service.name)") else { return }
        await run("deploy", done: "Deploying \(context.service.name)") {
            let started: Deployment = try await context.client.call("POST", "/services/\(context.service.id.uuidString)/deployments",
                                                                    query: context.query)
            DeployActivities.start(started, context: context)
        }
    }

    private func wake() async {
        await run("wake", done: "\(context.service.name) is waking up") {
            try await context.client.post("/services/\(context.service.id.uuidString)/wake", query: context.query)
        }
    }

    private func runNow() async {
        await run("run", done: "A run of \(context.service.name) started") {
            try await context.client.post("/services/\(context.service.id.uuidString)/cron/run", query: context.query)
        }
    }
}

// MARK: - Facts

/// Label and value rows: its public and private addresses, schedule, where it runs, its disk.
private struct Facts: View {
    let context: ServiceContext
    @Binding var toast: Toast?
    @State private var showAll = false
    @State private var nodes: [NodeSummary] = []
    #if os(macOS)
    /// Its TCP proxies, and a domain being generated (the Mac's Facts, as the dashboard's).
    @State private var proxies: [SvcTCPProxy] = []
    @State private var proxiesLoaded = false
    @State private var generating = false
    #endif

    private var item: CanvasService { context.item }

    #if os(macOS)
    /// An app with no public address yet: one click gives it a generated domain. A cron job needs none.
    private var unexposed: Bool {
        let failed = item.deployment?.status == .failed || item.deployment?.status == .crashed
        return context.service.kind == "app" && !failed && (item.domains ?? []).isEmpty && proxiesLoaded && proxies.isEmpty
            && (item.config?.deploy?.cronSchedule ?? "").isEmpty
    }

    private struct DomainBody: Encodable, Sendable { let hostname: String? }

    private func generateDomain() async {
        generating = true
        defer { generating = false }
        do {
            let d: SvcDomain = try await context.client.call("POST", "/services/\(context.service.id.uuidString)/domains", query: context.query,
                                                            body: DomainBody(hostname: nil))
            toast = Toast(text: "\(d.hostname) added")
            await context.reload()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
    #endif

    var body: some View {
        let domains = (item.domains ?? []).ordered
        let shown = showAll ? domains : Array(domains.prefix(3))
        VStack(alignment: .leading, spacing: 0) {
            #if os(macOS)
            if unexposed {
                row("Public") {
                    HStack(spacing: 12) {
                        Text("None").foregroundStyle(Theme.fgMuted)
                        Spacer(minLength: 8)
                        SmallButton(title: "Generate Domain", busy: generating) { Task { await generateDomain() } }
                    }
                }
            }
            #endif
            ForEach(Array(shown.enumerated()), id: \.element.hostname) { index, domain in
                row(index == 0 ? "Public" : "", copy: domain.hostname) {
                    HStack(spacing: 8) {
                        if let url = domain.url(context.installation), domain.openable {
                            Link(domain.hostname, destination: url).foregroundStyle(Theme.fg)
                        } else {
                            Text(domain.hostname)
                        }
                        // The dashboard's words for the state (domainState.ts), "Waiting for certificate" among them.
                        if domain.dns?.state != "live", domain.dns?.state != "local", domain.dns?.state != "unchecked" {
                            Text(svcDNSState(domain.dns?.state, provider: domain.dns?.provider).label).foregroundStyle(Theme.warning)
                        }
                    }
                    .lineLimit(1)
                }
            }
            if domains.count > 3, !showAll {
                row("") {
                    Button("\(domains.count - 3) more") { showAll = true }.foregroundStyle(Theme.fgMuted)
                }
            }
            #if os(macOS)
            ForEach(proxies) { p in
                row("TCP", copy: "\(p.domain):\(p.publicPort)") {
                    HStack(spacing: 6) {
                        Text(verbatim: "\(p.domain):\(p.publicPort)").lineLimit(1)
                        Image(systemName: "arrow.right").font(.ui.caption2).foregroundStyle(Theme.fgSubtle).accessibilityLabel("to")
                        Text(verbatim: ":\(p.applicationPort)").foregroundStyle(Theme.fgMuted)
                    }
                    .font(.ui.footnote.monospaced())
                }
            }
            #endif
            row("Private", copy: privateHost) {
                HStack(spacing: 8) {
                    Text(privateHost).font(.ui.footnote.monospaced())
                    Text("also \(aliases.joined(separator: ", "))").foregroundStyle(Theme.fgSubtle)
                }
                .lineLimit(1)
            }
            if let schedule = item.config?.deploy?.cronSchedule, !schedule.isEmpty {
                #if os(macOS)
                row("Schedule") {
                    Text("\(MacCron.describe(schedule).capitalizedFirst) (UTC)").hoverTip(schedule)
                }
                #else
                row("Schedule") { Text("\(schedule) (UTC)").font(.ui.footnote.monospaced()) }
                #endif
            }
            if !runsOn.isEmpty {
                row("Runs on") {
                    Text("\(Text(runsOn.joined(separator: ", ")).foregroundStyle(Theme.fg))\(replicaNote)")
                }
            }
            if let used = item.volumes?.first?.usedBytes, used > 0 {
                row("Disk") { Text(formatBytes(Double(used))) }
            }
        }
        .font(.ui.subheadline)
        .foregroundStyle(Theme.fg)
        .task { nodes = (try? await context.client.get("/nodes")) ?? [] }
        #if os(macOS)
        .task(id: "\(context.service.id)-\((item.domains ?? []).count)") {
            if let list: [SvcTCPProxy] = try? await context.client.get("/services/\(context.service.id.uuidString)/tcp-proxies", query: context.query) {
                proxies = list
            }
            proxiesLoaded = true
        }
        #endif
    }

    private var replicaNote: Text {
        let replicas = item.replicas ?? []
        let restarts = replicas.reduce(0) { $0 + ($1.restarts ?? 0) }
        let count = replicas.count > 1 ? Text(" · \(replicas.count) replicas").foregroundStyle(Theme.fgMuted) : Text("")
        let restarted = restarts > 0
            ? Text(" · restarted \(restarts == 1 ? "once" : "\(restarts) times")").foregroundStyle(Theme.warning)
            : Text("")
        return Text("\(count)\(restarted)")
    }

    private var privateHost: String {
        let port = item.config?.networking?.port.map { ":\($0)" } ?? ""
        return "\(item.service.slug ?? item.service.name).servera.internal\(port)"
    }

    private var aliases: [String] {
        let slug = item.service.slug ?? item.service.name
        return [slug] + (item.config?.networking?.aliases ?? []).filter { !$0.isEmpty && $0 != slug }
    }

    private var runsOn: [String] {
        guard item.deployment?.status == .active, let id = item.deployment?.nodeId else { return [] }
        let replicaNodes = (item.replicas ?? []).compactMap(\.node)
        if !replicaNodes.isEmpty { return Array(Set(replicaNodes)).sorted() }
        #if os(macOS)
        // Spread replicas run on several servers, their own first (deploymentNodeNames).
        let ids = [id] + (item.deployment?.replicaNodes ?? [])
        let unique = ids.enumerated().filter { ids.firstIndex(of: $0.element) == $0.offset }.map(\.element)
        return unique.compactMap { node in nodes.first { $0.id == node }?.name }
        #else
        return nodes.first { $0.id == id }.map { [$0.name] } ?? []
        #endif
    }

    private func row<Value: View>(_ label: String, copy: String? = nil, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(Theme.fgMuted)
                .frame(width: 76, alignment: .leading)
            value()
                .frame(maxWidth: .infinity, alignment: .leading)
            if let copy {
                Button("Copy", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = copy
                    toast = Toast(text: "Copied")
                }
                .labelStyle(.iconOnly)
                .font(.ui.footnote)
                .foregroundStyle(Theme.fgSubtle)
            }
        }
        .padding(.vertical, 9)
    }
}

// MARK: - Activity

/// CPU, memory and, for a service with an address, requests and response time over a range.
private struct Activity: View {
    let context: ServiceContext
    @State private var range = "24h"
    @State private var resources: ResourceMetrics?
    @State private var http: HTTPMetrics?

    private static let ranges = [("1H", "1h"), ("6H", "6h"), ("24H", "24h"), ("7D", "168h")]

    private var item: CanvasService { context.item }
    private var hasHTTP: Bool { !(item.domains ?? []).isEmpty && item.service.kind != "database" }
    private var running: Bool { item.deployment?.status == .active }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeading(title: "Activity") { rangePicker }
            let points = resources?.points ?? []
            #if os(macOS)
            if quiet(points) {
                Text("No activity in this range").font(.ui.subheadline).foregroundStyle(Theme.fgMuted).padding(.vertical, 8)
            } else {
                macCharts(points)
            }
            #else
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 28, alignment: .top)], alignment: .leading, spacing: 18) {
                TrendChart(label: "CPU",
                      value: running ? formatPercent(item.cpuPercent ?? 0) : "—",
                      values: points.map { ($0.ts, $0.cpuPercent) },
                      format: formatPercent,
                      tone: Theme.series1)
                TrendChart(label: "Memory",
                      value: running ? formatMegabytes(item.memoryMB ?? 0) : "—",
                      values: points.map { ($0.ts, $0.memoryBytes / 1_048_576) },
                      format: formatMegabytes,
                      tone: Theme.series2)
                if hasHTTP {
                    let hp = http?.points ?? []
                    let requests = http?.summary?.requests ?? 0
                    TrendChart(label: "Requests",
                          value: Int(requests).formatted(),
                          note: requests > 0 ? String(format: "%.1f%% errors", (http?.summary?.errorRate ?? 0) * 100) : nil,
                          values: hp.map { ($0.ts, $0.requests) },
                          format: { Int($0.rounded()).formatted() },
                          tone: Theme.series3)
                    TrendChart(label: "Response time",
                          value: requests > 0 ? milliseconds(http?.summary?.p95Ms ?? 0) : "—",
                          values: hp.map { ($0.ts, $0.requests > 0 ? ($0.p95Ms ?? 0) : 0) },
                          format: milliseconds,
                          tone: Theme.series7)
                }
            }
            #endif
        }
        .task(id: "\(item.service.id)-\(range)") {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    #if os(macOS)
    /// Nothing ran and nothing was asked of it in the range (OverviewTab.tsx's `quiet`).
    private func quiet(_ points: [ResourceMetrics.Point]) -> Bool {
        !running && resources != nil && points.isEmpty && (http?.summary?.requests ?? 0) == 0
    }

    /// The web's charts: CPU and memory against their limits, and what Requests and Response time mean.
    private func macCharts(_ points: [ResourceMetrics.Point]) -> some View {
        let cpus = item.config?.deploy?.resources?.cpus.flatMap { $0 > 0 ? $0 : nil }
        let memory = item.config?.deploy?.resources?.memoryMB.flatMap { $0 > 0 ? $0 : nil }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 28, alignment: .top)], alignment: .leading, spacing: 18) {
            TrendChart(label: "CPU",
                       value: running ? formatPercent(item.cpuPercent ?? 0) : "—",
                       note: cpus.map { "of \($0.formatted()) vCPU" },
                       values: points.map { ($0.ts, $0.cpuPercent) },
                       format: formatPercent,
                       tone: Theme.series1,
                       limit: cpus.map { $0 * 100 })
            TrendChart(label: "Memory",
                       value: running ? formatMegabytes(item.memoryMB ?? 0) : "—",
                       note: memory.map { "of \(formatMegabytes($0))" },
                       values: points.map { ($0.ts, $0.memoryBytes / 1_048_576) },
                       format: formatMegabytes,
                       tone: Theme.series2,
                       limit: memory)
            if hasHTTP {
                let hp = http?.points ?? []
                let requests = http?.summary?.requests ?? 0
                TrendChart(label: "Requests",
                           value: Int(requests).formatted(),
                           note: requests > 0 ? String(format: "%.1f%% errors", (http?.summary?.errorRate ?? 0) * 100) : nil,
                           values: hp.map { ($0.ts, $0.requests) },
                           format: { Int($0.rounded()).formatted() },
                           tone: Theme.series3,
                           about: "Requests answered over the range, and the share that failed with a server error (5xx).")
                TrendChart(label: "Response time",
                           value: requests > 0 ? milliseconds(http?.summary?.p95Ms ?? 0) : "—",
                           values: hp.map { ($0.ts, $0.requests > 0 ? ($0.p95Ms ?? 0) : 0) },
                           format: milliseconds,
                           tone: Theme.series7,
                           about: "95 of every 100 requests were answered in this time or less (the 95th percentile): a slow few do not hide behind a fast average.")
            }
        }
    }
    #endif

    private var rangePicker: some View {
        HStack(spacing: 2) {
            ForEach(Self.ranges, id: \.1) { label, value in
                Button(label) { range = value }
                    .font(.ui.caption.weight(.semibold))
                    .foregroundStyle(range == value ? Theme.fg : Theme.fgMuted)
                    .frame(width: 38, height: 26)
                    .background(range == value ? Theme.surface3 : .clear, in: .rect(cornerRadius: 7))
                    .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Theme.surface2, in: .rect(cornerRadius: 9))
    }

    private func milliseconds(_ ms: Double) -> String {
        ms >= 1000 ? String(format: "%.1f s", ms / 1000) : "\(Int(ms.rounded())) ms"
    }

    private func load() async {
        let id = item.service.id.uuidString
        var query = context.query
        query["since"] = range
        resources = try? await context.client.get("/services/\(id)/metrics", query: query)
        if hasHTTP {
            query["since"] = range == "168h" ? "24h" : range
            http = try? await context.client.get("/services/\(id)/http-metrics", query: query)
        }
    }
}
