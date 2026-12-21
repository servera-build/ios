import SwiftUI

/// OverviewTab.tsx on the Mac: is it OK and what to do, how to reach it and where it runs, how it is
/// doing, and what changed lately. Sections 40 points apart, inside the panel's 28-point margins.
struct MacOverviewTab: View {
    @Environment(LiveChanges.self) private var live: LiveChanges?
    let context: ServiceContext
    let showTab: (PanelTab) -> Void
    let openDeployment: (Deployment) -> Void
    @State private var deployments: [Deployment] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                MacStatusHero(context: context, showLogs: { showTab(.logs) }, openSettings: { section in
                    MacLinks.shared.serviceSection = (context.service.id, section)
                    showTab(.settings)
                })
                if let attention = context.item.attention, !attention.isEmpty {
                    MacServiceAttention(context: context, items: attention, showTab: showTab)
                }
                MacFacts(context: context)
                if let schedule = context.item.config?.deploy?.cronSchedule, !schedule.isEmpty {
                    MacCronRuns(context: context)
                }
                if context.item.config?.source?.type == "code", context.item.config?.deploy?.scale != nil,
                   context.item.deployment?.status == .active {
                    FnActivitySection(context: context)
                }
                MacActivity(context: context)
                if MacReplicas.shows(context.item) { MacReplicas(context: context) }
                recentDeploys
            }
            .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 64)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: context.service.id) {
            while !Task.isCancelled {
                if let list: [Deployment] = try? await context.client.get("/services/\(context.service.id.uuidString)/deployments",
                                                                           query: context.query.merging(["limit": "30"]) { $1 }) {
                    deployments = list
                }
                await LiveChanges.wait(live, seconds: 5, project: context.projectID)
            }
        }
    }

    @ViewBuilder
    private var recentDeploys: some View {
        let recent = Array(deployments.prefix(3))
        if context.service.kind != "bucket", !recent.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                MacOverviewHeading("Deploys") {
                    if deployments.count > 3 {
                        MacQuietLink(title: "All deploys") { showTab(.deployments) }
                    }
                }
                VStack(spacing: 0) {
                    ForEach(recent) { d in
                        MacDeployRow(deployment: d) { openDeployment(d) }
                    }
                }
                .padding(.horizontal, -10)
            }
        }
    }
}

/// A section's heading (text-body font-semibold text-fg-muted), with what belongs beside it.
struct MacOverviewHeading<Aside: View>: View {
    let title: String
    @ViewBuilder var aside: Aside

    init(_ title: String, @ViewBuilder aside: () -> Aside) {
        self.title = title
        self.aside = aside()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).ds(DS.Text.body, .semibold).foregroundStyle(DS.fgMuted).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            aside
        }
        .padding(.bottom, 12)
    }
}

extension MacOverviewHeading where Aside == EmptyView {
    init(_ title: String) {
        self.title = title
        self.aside = EmptyView()
    }
}

/// A deployment as the Overview lists it: its dot, what was deployed, when and why.
struct MacDeployRow: View {
    let deployment: Deployment
    let open: () -> Void
    @State private var hovering = false

    private var reason: String? {
        guard let detail = deployment.statusDetail, !detail.isEmpty,
              [.failed, .crashed, .skipped, .waiting].contains(deployment.status) else { return nil }
        return detail
    }

    var body: some View {
        let d = deployment
        let danger = d.status == .failed || d.status == .crashed
        Button(action: open) {
            HStack(spacing: 12) {
                DSStatusDot(tone: d.status == .active ? .success : MacTone.of(d.status), busy: d.inProgress)
                VStack(alignment: .leading, spacing: 0) {
                    Text(d.title).ds(DS.Text.body).foregroundStyle(DS.fg).lineLimit(1)
                    Text(reason ?? "\(DSFormat.relative(d.createdAt)) \(triggerName(d.trigger))")
                        .ds(DS.Text.caption).foregroundStyle(reason != nil && danger ? DS.danger : DS.fgSubtle).lineLimit(1)
                }
                Spacer(minLength: 8)
                DSIcon(.chevronRight, size: 16).foregroundStyle(DS.fgSubtle).opacity(hovering ? 1 : 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(hovering ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
    }
}

/// A deployment's state as a tone.
enum MacTone {
    static func of(_ status: DeploymentStatus) -> DSTone {
        switch status {
        case .active: .success
        case .failed, .crashed: .danger
        case .queued, .waiting, .moving, .building, .deploying: .warning
        default: .neutral
        }
    }
}

// MARK: - Status

private struct MacStatusHero: View {
    let context: ServiceContext
    let showLogs: () -> Void
    let openSettings: (String) -> Void
    @Environment(DSToasts.self) private var toasts
    @State private var busy: String?
    @State private var activity: FnActivity?

    private var item: CanvasService { context.item }
    private var current: Deployment? { item.next ?? item.deployment }
    private var asleep: Bool { item.asleep == true && item.next == nil }
    private var schedule: String? { item.config?.deploy?.cronSchedule.flatMap { $0.isEmpty ? nil : $0 } }

    var body: some View {
        Group {
            if let d = item.deployment, d.status == .failed || d.status == .crashed {
                failed(d)
            } else {
                healthy
            }
        }
        .task(id: "\(context.service.id)-\(item.config?.deploy?.scale != nil)") { await followActivity() }
    }

    private func failed(_ d: Deployment) -> some View {
        let oom = item.replicas?.contains { $0.oomKilled == true } == true
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Circle().fill(DS.danger).frame(width: 10, height: 10)
                Text(DeploymentTone.label(d.status)).ds(DS.Text.heading, .bold, design: .display, leading: .none, tracking: -0.025)
                    .foregroundStyle(DS.danger)
                Text(DSFormat.relative(d.finishedAt ?? d.updatedAt ?? d.createdAt)).ds(DS.Text.body).foregroundStyle(DS.fgMuted).padding(.leading, 4)
            }
            Text(oom ? "It ran out of memory. Raise its memory limit or find what holds on to memory."
                     : (d.statusDetail.flatMap { $0.isEmpty ? nil : $0 } ?? "It stopped without a message."))
                .ds(DS.Text.lead, leading: .relaxed).foregroundStyle(DS.fg)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.top, 12)
            HStack(spacing: 8) {
                DSButton("Redeploy", variant: .primary, size: .sm, icon: .rotateCcw, loading: busy == "redeploy") { Task { await redeploy(d) } }
                DSButton("View Logs", size: .sm, icon: .scrollText, action: showLogs)
                if let fix = fix(d, oom: oom) {
                    DSButton(fix.label, size: .sm, icon: .settings2) { openSettings(fix.section) }
                }
            }
            .padding(.top, 16)
        }
        .padding(.horizontal, 24).padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.dangerSoft, in: .rect(cornerRadius: DS.Radius.panel, style: .continuous))
    }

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
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    DSStatusDot(tone: MacStatusTone.of(status.tone), busy: status.busy, size: 10)
                    Text(heading(status, d)).ds(DS.Text.heading, .semibold, design: .display, leading: .tight, tracking: -0.025)
                        .foregroundStyle(DS.fg)
                }
                if let summary = summary(d) {
                    // The message gives way; when it was stays in view.
                    let parts = summary.components(separatedBy: " · ")
                    HStack(spacing: 0) {
                        Text(parts.dropLast().joined(separator: " · ")).lineLimit(1).truncationMode(.tail)
                        if parts.count > 1 { Text(" · \(parts.last!)").fixedSize() }
                        if parts.count == 1 { Text(summary).lineLimit(1) }
                    }
                    .ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                if d == nil, item.config?.source?.type != nil {
                    DSButton("Deploy Now", variant: .primary, size: .sm, loading: busy == "deploy") { Task { await deployNow() } }
                }
                if asleep {
                    DSButton("Wake Up", variant: .primary, size: .sm, loading: busy == "wake") { Task { await wake() } }
                }
                if schedule != nil, d?.status == .active {
                    DSButton("Run Now", variant: .primary, size: .sm, icon: .play, loading: busy == "run") { Task { await runNow() } }
                }
                if let d, !d.inProgress {
                    DSButton("Redeploy", variant: .outline, size: .sm, icon: .rotateCcw, loading: busy == "redeploy") { Task { await redeploy(d) } }
                }
                if d?.status == .active, let url = (item.domains ?? []).primary?.url(context.installation) {
                    MacOpenButton(url: url)
                }
            }
        }
    }

    private func heading(_ status: NodeStatus, _ d: Deployment?) -> String {
        if asleep { return "Asleep" }
        if d?.status == .active, item.next == nil, schedule == nil, let a = activity, a.serverless {
            if a.starting > 0 && a.running == 0 { return "Starting" }
            if a.running == 0 { return a.paused > 0 ? "Paused" : "Idle" }
            let n = "\(a.running) \(a.running == 1 ? "instance" : "instances")"
            return a.inFlight > 0 ? "\(n) · \(a.inFlight) in flight" : n
        }
        if d?.status == .active, item.next == nil { return schedule != nil ? "Scheduled" : "Online" }
        return status.label
    }

    private func summary(_ d: Deployment?) -> String? {
        if asleep { return "Wakes on its first request" }
        guard let d = current else {
            return item.config?.source?.type != nil ? "Not deployed yet" : "Connect a repository or an image in Settings"
        }
        if d.status == .active {
            if let schedule { return "\(d.title) · runs \(MacCron.describe(schedule)) (UTC)" }
            return "\(d.title) · \(DSFormat.relative(d.liveAt ?? d.startedAt ?? d.updatedAt ?? d.createdAt))"
        }
        if d.inProgress { return "Started \(DSFormat.relative(d.createdAt))" }
        if d.status == .removed { return "Stopped \(DSFormat.relative(d.finishedAt ?? d.updatedAt ?? d.createdAt))" }
        return nil
    }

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

    private func run(_ key: String, done: String, _ work: () async throws -> Void) async {
        busy = key
        defer { busy = nil }
        do {
            try await work()
            toasts.show(done, tone: .success)
            await context.reload()
        } catch {
            toasts.show(error.localizedDescription, tone: .danger)
        }
    }

    private func redeploy(_ d: Deployment) async {
        await run("redeploy", done: "Redeploying \(context.service.name)") {
            let started: Deployment = try await context.client.post("/deployments/\(d.id.uuidString)/redeploy", body: Empty())
            DeployActivities.start(started, context: context)
        }
    }

    private func deployNow() async {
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

/// A node's tone in the design system's terms.
enum MacStatusTone {
    static func of(_ color: Color) -> DSTone {
        switch color {
        case Theme.success: .success
        case Theme.danger: .danger
        case Theme.warning: .warning
        default: .neutral
        }
    }
}

/// Open: the dashboard's link that looks like a small secondary button (h-7 rounded-lg surface-2).
private struct MacOpenButton: View {
    let url: URL
    @State private var hovering = false

    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            HStack(spacing: 6) {
                Text("Open").ds(DS.Text.body, .medium, leading: .none).foregroundStyle(DS.fg)
                DSIcon(.arrowUpRight, size: 14).foregroundStyle(DS.fgMuted)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(hovering ? DS.surface3 : DS.surface2, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.dsHover, value: hovering)
        .dsTooltip(url.host() ?? url.absoluteString)
    }
}

// MARK: - Facts

/// How to reach the service and where it runs, one fact a row: a quiet 80-point label, the value,
/// and a copy button where there is something to copy.
private struct MacFacts: View {
    let context: ServiceContext
    @Environment(DSToasts.self) private var toasts
    @State private var showAll = false
    @State private var nodes: [NodeSummary] = []
    @State private var proxies: [SvcTCPProxy] = []
    @State private var proxiesLoaded = false
    @State private var generating = false

    private var item: CanvasService { context.item }

    private var unexposed: Bool {
        let failed = item.deployment?.status == .failed || item.deployment?.status == .crashed
        return context.service.kind == "app" && !failed && (item.domains ?? []).isEmpty && proxiesLoaded && proxies.isEmpty
            && (item.config?.deploy?.cronSchedule ?? "").isEmpty
    }

    var body: some View {
        let domains = (item.domains ?? []).ordered
        let shown = showAll ? domains : Array(domains.prefix(3))
        VStack(alignment: .leading, spacing: 0) {
            if unexposed {
                row("Public") {
                    HStack(spacing: 12) {
                        Text("None").foregroundStyle(DS.fgMuted)
                        Spacer(minLength: 8)
                        DSButton("Generate Domain", size: .sm, loading: generating) { Task { await generateDomain() } }
                    }
                }
            }
            ForEach(Array(shown.enumerated()), id: \.element.hostname) { index, domain in
                row(index == 0 ? (domain.localHostname == nil ? "Public" : "This Mac") : "", copy: domain.address(context.installation)) {
                    HStack(spacing: 8) {
                        if let url = domain.url(context.installation), domain.openable {
                            MacDomainLink(hostname: domain.shown, url: url, showsArrow: false)
                        } else {
                            Text(domain.shown).lineLimit(1)
                        }
                        // The dashboard's words for the state (domainState.ts), "Waiting for certificate" among them.
                        if domain.dns?.state != "live", domain.dns?.state != "local", domain.dns?.state != "unchecked" {
                            Text(svcDNSState(domain.dns?.state, provider: domain.dns?.provider).label).foregroundStyle(DS.warning)
                        }
                    }
                }
            }
            if domains.count > 3, !showAll {
                row("") { MacQuietLink(title: "\(domains.count - 3) more") { showAll = true }.ds(DS.Text.body) }
            }
            ForEach(proxies) { p in
                row("TCP", copy: "\(p.domain):\(p.publicPort)") {
                    HStack(spacing: 6) {
                        Text(verbatim: "\(p.domain):\(p.publicPort)").lineLimit(1)
                        DSIcon(.arrowRight, size: 12).foregroundStyle(DS.fgSubtle).accessibilityLabel("to")
                        Text(verbatim: ":\(p.applicationPort)").foregroundStyle(DS.fgMuted)
                    }
                    .ds(DS.Text.caption, design: .mono)
                }
            }
            row("Private", copy: privateHost) {
                HStack(spacing: 8) {
                    Text(privateHost).ds(DS.Text.caption, design: .mono).lineLimit(1)
                    Text("also \(aliases.joined(separator: ", "))").foregroundStyle(DS.fgSubtle).lineLimit(1)
                }
            }
            if let schedule = item.config?.deploy?.cronSchedule, !schedule.isEmpty {
                row("Schedule") { Text("\(MacCron.describe(schedule).capitalizedFirst) (UTC)").hoverTip(schedule) }
            }
            if !runsOn.isEmpty {
                row("Runs on") { runsOnText.lineLimit(1) }
            }
            if let used = item.volumes?.first?.usedBytes, used > 0 {
                row("Disk") { Text(DSFormat.bytes(Double(used))) }
            }
        }
        .ds(DS.Text.body)
        .foregroundStyle(DS.fg)
        .task { nodes = (try? await context.client.get("/nodes")) ?? [] }
        .task(id: "\(context.service.id)-\((item.domains ?? []).count)") {
            if let list: [SvcTCPProxy] = try? await context.client.get("/services/\(context.service.id.uuidString)/tcp-proxies", query: context.query) {
                proxies = list
            }
            proxiesLoaded = true
        }
    }

    private struct DomainBody: Encodable, Sendable { let hostname: String? }

    private func generateDomain() async {
        generating = true
        defer { generating = false }
        do {
            let d: SvcDomain = try await context.client.call("POST", "/services/\(context.service.id.uuidString)/domains", query: context.query,
                                                            body: DomainBody(hostname: nil))
            toasts.show("\(d.hostname) added", tone: .success)
            await context.reload()
        } catch {
            toasts.show(error.localizedDescription, tone: .danger)
        }
    }

    private var runsOnText: Text {
        let replicas = item.replicas ?? []
        let restarts = replicas.reduce(0) { $0 + ($1.restarts ?? 0) }
        var text = Text(runsOn.joined(separator: ", "))
        if replicas.count > 1 { text = Text("\(text)\(Text(" · \(replicas.count) replicas").foregroundStyle(DS.fgMuted))") }
        if restarts > 0 { text = Text("\(text)\(Text(" · restarted \(restarts == 1 ? "once" : "\(restarts) times")").foregroundStyle(DS.warning))") }
        return text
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
        let ids = [id] + (item.deployment?.replicaNodes ?? [])
        let unique = ids.enumerated().filter { ids.firstIndex(of: $0.element) == $0.offset }.map(\.element)
        return unique.compactMap { node in nodes.first { $0.id == node }?.name }
    }

    private func row<Value: View>(_ label: String, copy: String? = nil, @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 16) {
            Text(label).foregroundStyle(DS.fgMuted).frame(width: 80, alignment: .leading)
            value().frame(maxWidth: .infinity, alignment: .leading)
            if let copy { DSCopyButton(value: copy, label: "Copy \(copy)") }
        }
        .frame(minHeight: 36)
    }
}

// MARK: - Activity

/// How it is doing, as numbers with a trend beside them; two columns once there is room.
private struct MacActivity: View {
    let context: ServiceContext
    @State private var range = "24h"
    @State private var resources: ResourceMetrics?
    @State private var http: HTTPMetrics?
    @State private var width: CGFloat = 0

    private static let ranges = [("1H", "1h"), ("6H", "6h"), ("24H", "24h"), ("7D", "168h")]
    private var item: CanvasService { context.item }
    private var hasHTTP: Bool { !(item.domains ?? []).isEmpty && item.service.kind != "database" }
    private var running: Bool { item.deployment?.status == .active }

    var body: some View {
        let points = resources?.points ?? []
        VStack(alignment: .leading, spacing: 0) {
            MacOverviewHeading("Activity") { rangePicker }
            if !running && resources != nil && points.isEmpty && (http?.summary?.requests ?? 0) == 0 {
                Text("No activity in this range").ds(DS.Text.body).foregroundStyle(DS.fgMuted).padding(.vertical, 12)
            } else {
                // @container, @lg: two columns from 512 points.
                let columns = width >= 512 ? 2 : 1
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 40, alignment: .top), count: columns),
                          alignment: .leading, spacing: 16) {
                    trends(points)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .task(id: "\(item.service.id)-\(range)") {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    @ViewBuilder
    private func trends(_ points: [ResourceMetrics.Point]) -> some View {
        let cpus = item.config?.deploy?.resources?.cpus.flatMap { $0 > 0 ? $0 : nil }
        let memory = item.config?.deploy?.resources?.memoryMB.flatMap { $0 > 0 ? $0 : nil }
        MacTrend(label: "CPU", value: running ? DSFormat.percent(item.cpuPercent ?? 0) : "—",
                 note: cpus.map { "of \($0.formatted()) vCPU" },
                 points: points.map { ($0.ts, $0.cpuPercent) }, limit: cpus.map { $0 * 100 },
                 format: { v in v == 0 ? "0%" : v < 1 ? "\(String(format: "%.2g", v))%" : v < 10 ? String(format: "%.1f%%", v) : "\(Int(v.rounded()))%" },
                 tone: DS.series1)
        MacTrend(label: "Memory", value: running ? DSFormat.megabytes(item.memoryMB ?? 0) : "—",
                 note: memory.map { "of \(DSFormat.megabytes($0))" },
                 points: points.map { ($0.ts, $0.memoryBytes / 1_048_576) }, limit: memory,
                 format: DSFormat.megabytes, tone: DS.series2)
        if hasHTTP {
            let hp = http?.points ?? []
            let requests = http?.summary?.requests ?? 0
            MacTrend(label: "Requests", about: "Requests answered over the range, and the share that failed with a server error (5xx).",
                     value: Int(requests).formatted(),
                     note: requests > 0 ? String(format: "%.1f%% errors", (http?.summary?.errorRate ?? 0) * 100) : nil,
                     points: hp.map { ($0.ts, $0.requests) }, format: { Int($0.rounded()).formatted() }, tone: DS.series3)
            MacTrend(label: "Response time",
                     about: "95 of every 100 requests were answered in this time or less (the 95th percentile): a slow few do not hide behind a fast average.",
                     value: requests > 0 ? milliseconds(http?.summary?.p95Ms ?? 0) : "—",
                     points: hp.map { ($0.ts, $0.requests > 0 ? ($0.p95Ms ?? 0) : 0) }, format: milliseconds, tone: DS.series7)
        }
    }

    /// The range: a small segmented control (h-7, micro semibold).
    private var rangePicker: some View {
        HStack(spacing: 0) {
            ForEach(Self.ranges, id: \.1) { label, value in
                MacRangeButton(title: label, on: range == value) { range = value }
            }
        }
        .padding(2)
        .frame(height: 28)
        .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
    }

    private func milliseconds(_ ms: Double) -> String {
        ms >= 1000 ? String(format: "%.2f s", ms / 1000) : "\(Int(ms.rounded())) ms"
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

private struct MacRangeButton: View {
    let title: String
    let on: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).ds(DS.Text.micro, .semibold, leading: .none).monospacedDigit()
                .foregroundStyle(on || hovering ? DS.fg : DS.fgMuted)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(on ? DS.surface3 : .clear, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Trend: a metric's value and its shape over the range, small and without axes; hovering shows
/// the value and time under the pointer, the peak is named under the label.
struct MacTrend: View {
    let label: String
    var about: String?
    let value: String
    var note: String?
    let points: [(Date, Double)]
    var limit: Double?
    let format: (Double) -> String
    let tone: Color
    @State private var at: Int?

    var body: some View {
        let values = points.map(\.1)
        let peak = max(values.max() ?? 0, 0)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(label).ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                    if let about { DSInfoTip(about) }
                }
                .frame(height: 19)
                Text(at.flatMap { values.indices.contains($0) ? format(values[$0]) : nil } ?? value)
                    .ds(DS.Text.title, .semibold, leading: .tight, tracking: -0.025).monospacedDigit()
                    .foregroundStyle(DS.fg).lineLimit(1)
                Text(third(values, peak: peak))
                    .ds(DS.Text.micro, leading: .none).monospacedDigit()
                    .foregroundStyle(DS.fgSubtle).lineLimit(1)
                    .frame(height: 16, alignment: .leading)
            }
            .frame(width: 128, alignment: .leading)
            // A trend needs two points: with fewer (nothing measured in the range yet) the line
            // still runs across, flat at the one value or at zero, so the row never stands empty.
            let measured = values.count > 1
            MacSparkline(values: measured ? values : Array(repeating: values.first ?? 0, count: 2), limit: limit, tone: tone,
                         measured: measured, at: $at)
                .frame(height: 36)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(measured ? "\(label) over the range, peak \(format(peak))" : "\(label): nothing measured in the range")
        }
    }

    private func third(_ values: [Double], peak: Double) -> String {
        if let at, points.indices.contains(at) {
            let long = (points.last?.0.timeIntervalSince(points.first?.0 ?? .now) ?? 0) > 86_400
            return points[at].0.formatted(long ? .dateTime.day().month(.abbreviated).hour().minute() : .dateTime.hour().minute())
        }
        if peak > 0 && values.count > 1 { return "peak \(format(peak))" }
        return note ?? ""
    }
}

/// The trend's drawing: a 1.5-point line over a fading area, the limit dashed, the peak marked;
/// a crosshair and dot under the pointer.
private struct MacSparkline: View {
    let values: [Double]
    let limit: Double?
    let tone: Color
    /// False for the flat line drawn when nothing was measured: no peak, nothing to point at.
    var measured = true
    @Binding var at: Int?

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            // The dashboard's 300 × 32 viewBox, stretched to the frame.
            let sy = h / 32
            let peak = max(values.max() ?? 0, 0)
            // One value alone sits halfway up (unless a limit sets the scale), not pinned to the top.
            let reach = max(limit ?? 0, measured ? peak : peak * 2)
            let top = reach == 0 ? 1 : reach
            let step = values.count > 1 ? w / CGFloat(values.count - 1) : w
            let y: (Double) -> CGFloat = { v in (32 - 3 - CGFloat(v / top) * 26) * sy }
            let line = Path { p in
                for (i, v) in values.enumerated() {
                    let pt = CGPoint(x: CGFloat(i) * step, y: y(v))
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
            }
            let area = Path { p in
                p.addPath(line)
                p.addLine(to: CGPoint(x: CGFloat(values.count - 1) * step, y: h))
                p.addLine(to: CGPoint(x: 0, y: h))
                p.closeSubpath()
            }
            ZStack(alignment: .topLeading) {
                area.fill(LinearGradient(colors: [tone.opacity(0.22), tone.opacity(0)], startPoint: .top, endPoint: .bottom))
                if let limit {
                    Path { p in p.move(to: CGPoint(x: 0, y: y(limit))); p.addLine(to: CGPoint(x: w, y: y(limit))) }
                        .stroke(DS.fgSubtle, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                line.stroke(tone, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                if let at, values.indices.contains(at) {
                    Path { p in p.move(to: CGPoint(x: CGFloat(at) * step, y: 0)); p.addLine(to: CGPoint(x: CGFloat(at) * step, y: h)) }
                        .stroke(DS.borderStrong, lineWidth: 1)
                    Circle().fill(tone).frame(width: 5, height: 5).position(x: CGFloat(at) * step, y: y(values[at]))
                } else if measured, peak > 0, let i = values.firstIndex(of: peak) {
                    Circle().fill(tone).frame(width: 5, height: 5).position(x: CGFloat(i) * step, y: y(peak))
                }
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                switch phase {
                case .active(let p) where measured:
                    at = min(max(Int((p.x / max(w, 1) * CGFloat(values.count - 1)).rounded()), 0), values.count - 1)
                default: at = nil
                }
            }
        }
    }
}
