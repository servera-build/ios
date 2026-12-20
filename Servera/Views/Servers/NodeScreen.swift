import Charts
import SwiftUI

/// One server (features/nodes/NodePage.tsx): where it stands, what it is, what it uses over time,
/// the services running on it and the volumes kept on it, and its disks; its actions in the bar.
struct NodeScreen: View {
    /// Changes made elsewhere wake the loop below (the Mac); without, it polls.
    @Environment(LiveChanges.self) private var live: LiveChanges?
    let nodeID: UUID
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var nodes: Loadable<[NodeInfo]> = .loading
    @State private var toast: Toast?
    @State private var allowing = false

    private var node: NodeInfo? { nodes.value?.first { $0.id == nodeID } }

    var body: some View {
        PaneScroll {
            if !session.isAdmin {
                ScreenMessage(title: "Managed by the administrator",
                              detail: "The installation's administrator manages its servers. Your projects run on them as before.")
                    .padding(.top, 40)
            } else {
                switch nodes {
                case .loading:
                    SkeletonBlock(radius: Theme.card).frame(width: 220, height: 56)
                    SkeletonBlock(radius: Theme.panel).frame(height: 220)
                case .failed(let reason):
                    LoadableView(state: Loadable<Void>.failed(reason), retry: load) { _ in EmptyView() }
                case .loaded:
                    if let node {
                        content(node)
                    } else {
                        ScreenMessage(title: "This server is not here", detail: "It may have been removed.").padding(.top, 60)
                    }
                }
            }
        }
        .navigationTitle(node?.name ?? "Server")
        .navigationBarTitleDisplayMode(.large)
        #if os(iOS)
        .toolbar {
            if let node, session.isAdmin {
                if node.state.id == .cordoned {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(allowing ? "Working…" : "Take New Services") { Task { await allow(node) } }
                            .disabled(allowing)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NodeActionsMenu(node: node, toast: $toast, reload: load, removed: { dismiss() })
                }
            }
        }
        #endif
        .refreshable { await load() }
        .toast($toast)
        .task(id: session.isAdmin) {
            guard session.isAdmin else { return }
            while !Task.isCancelled {
                await load()
                await LiveChanges.wait(live, seconds: 5)
            }
        }
    }

    @ViewBuilder
    private func subtitle(_ n: NodeInfo) -> some View {
        Text([n.controlPlane == true ? "Runs Servera and your services" : "Runs your services",
              n.whereText.homeNonEmpty].compactMap { $0 }.joined(separator: " · "))
            .font(.ui.subheadline)
            .foregroundStyle(Theme.fgMuted)
    }

    @ViewBuilder
    private func content(_ n: NodeInfo) -> some View {
        let state = n.state
        #if os(macOS)
        // The Mac's toolbar shows no dialog from its items: the server's actions sit in the page.
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            subtitle(n)
            Spacer(minLength: 8)
            if session.isAdmin {
                if state.id == .cordoned {
                    SmallButton(title: allowing ? "Working…" : "Take New Services", busy: allowing) { Task { await allow(n) } }
                }
                NodeActionsMenu(node: n, toast: $toast, reload: load, removed: { dismiss() })
                    .fixedSize()
            }
        }
        .padding(.top, -12)
        #else
        subtitle(n)
            .padding(.top, -12)
        #endif
        StatusLine(tone: state.tone, title: state.label, detail: state.detail)
        if n.status == "pending" {
            NodeJoinSection(node: n)
        } else {
            NodeFacts(node: n)
            NodeUsage(node: n)
            NodeContentsSection(node: n)
        }
        if let storage = n.capacity?.storage { NodeDisks(storage: storage) }
    }

    private func load() async {
        do {
            let list: [NodeInfo] = try await session.client.get("/nodes")
            nodes = .loaded(list)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if nodes.value == nil { nodes = .failed(homeMessage(error)) }
        }
    }

    private func allow(_ n: NodeInfo) async {
        struct Body: Encodable, Sendable { let schedulable: Bool }
        allowing = true
        defer { allowing = false }
        do {
            try await session.client.patch("/nodes/\(n.id.uuidString)", body: Body(schedulable: true))
            toast = Toast(text: "\(n.name) takes new services again")
            await load()
        } catch {
            toast = Toast(text: homeMessage(error), failed: true)
        }
    }
}

/// What the server is: where it is reached, what it runs, since when.
private struct NodeFacts: View {
    let node: NodeInfo
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let c = node.capacity
        HomeSection("Details") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20, alignment: .topLeading), count: sizeClass == .regular ? 4 : 2),
                      alignment: .leading, spacing: 18) {
                if node.tunnel == true {
                    fact("Public address", "None", info: "Reached through a Cloudflare Tunnel: Cloudflare serves its domains and sends their requests over a connection this server opened. HTTP only.")
                } else if node.behindRouter {
                    fact("Public address", "None", info: "Behind a router: it reaches the other servers, and nothing on the internet reaches it. It runs only the services moved to it, and they wait for it while it is off instead of moving.")
                } else {
                    fact("Public address", node.publicAddress.homeNonEmpty ?? "—", mono: true,
                         info: "Apps on this server also reach the internet from this address: give it to services that only accept known addresses.")
                }
                fact("Private address", node.meshAddress.homeNonEmpty ?? "—", mono: true)
                fact("System", [c?.os, c?.arch].compactMap { $0 }.joined(separator: " · ").homeNonEmpty ?? "—")
                fact("Size", c?.cpus.map { "\($0) vCPU · \(homeBytes(c?.memoryBytes ?? 0)) · \(homeBytes(c?.diskBytes ?? 0))" } ?? "—")
                fact("Docker", c?.docker?.homeNonEmpty ?? "—")
                fact("Agent", node.version?.homeNonEmpty ?? "—", mono: true)
                fact("Joined", node.createdAt.map { relativeTime($0) } ?? "—")
                fact("Load", c?.load1.map { String(format: "%.2f (1 min)", $0) } ?? "—")
            }
            .padding(.top, 4)
        }
    }

    private func fact(_ label: String, _ value: String, mono: Bool = false, info: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                Text(label).font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                if let info { HomeInfoButton(text: info).padding(-4) }
            }
            Text(value)
                .font(mono ? .subheadline.monospaced() : .subheadline)
                .foregroundStyle(Theme.fg)
                .lineLimit(2)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// CPU, memory and disk now, then over a chosen time as one chart: the same unit (%), one axis.
/// A finger on the chart reads the three at that moment.
private struct NodeUsage: View {
    let node: NodeInfo
    @Environment(Session.self) private var session
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var range = "24h"
    @State private var metrics: [String: NodeMetrics] = [:]
    @State private var selected: Date?

    private struct Sample: Identifiable {
        let ts: Date
        let series: String
        let value: Double
        var id: String { "\(series)-\(ts.timeIntervalSince1970)" }
    }

    var body: some View {
        let c = node.capacity
        let u = node.usage
        HomeSection(title: "Usage", info: "Disk is the disk Docker keeps images, containers and volumes on. A bar turns red past 90%.") {
            Picker("Time range", selection: $range) {
                Text("1 hour").tag("1h")
                Text("24 hours").tag("24h")
                Text("7 days").tag("168h")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        } content: {
            VStack(alignment: .leading, spacing: 16) {
                if node.online {
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .top), count: sizeClass == .regular ? 3 : 1)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                        now("CPU", u.cpu, c?.cpus.map { "of \($0) vCPU" } ?? "")
                        now("Memory", u.memory, c?.memoryBytes.map { "\(homeBytes(c?.memoryUsed ?? 0)) of \(homeBytes($0))" } ?? "")
                        now("Disk", u.disk, c?.diskBytes.map { "\(homeBytes(u.diskUsed ?? 0)) of \(homeBytes($0))" } ?? "")
                    }
                }
                chart
            }
        }
        .task(id: range) {
            while !Task.isCancelled {
                if let m: NodeMetrics = try? await session.client.get("/nodes/\(node.id.uuidString)/metrics", query: ["since": range]) {
                    metrics[range] = m
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func now(_ label: String, _ pct: Double?, _ of: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                Text(nodePercent(pct)).font(.ui.body.weight(.semibold)).monospacedDigit()
                    .foregroundStyle((pct ?? 0) > 90 ? Theme.danger : Theme.fg)
                Spacer(minLength: 8)
                Text(of).font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
            }
            if let pct { HomeMeter(percent: pct, label: label) } else { Color.clear.frame(height: 6) }
        }
        .accessibilityElement(children: .combine)
    }

    private var samples: [Sample] {
        (metrics[range]?.points ?? []).flatMap { p -> [Sample] in
            var out = [Sample(ts: p.ts, series: "CPU", value: p.cpuPercent)]
            if p.memoryTotal > 0 { out.append(Sample(ts: p.ts, series: "Memory", value: p.memoryBytes / p.memoryTotal * 100)) }
            if let total = p.diskTotal, total > 0 { out.append(Sample(ts: p.ts, series: "Disk", value: (total - (p.diskFree ?? 0)) / total * 100)) }
            return out
        }
    }

    @ViewBuilder
    private var chart: some View {
        if metrics[range] == nil {
            SkeletonBlock(radius: Theme.card).frame(height: 200)
        } else if samples.isEmpty {
            Text("No measurements in this time yet.")
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fgMuted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        } else {
            let all = samples
            let point = selected.flatMap { s in all.min { abs($0.ts.timeIntervalSince(s)) < abs($1.ts.timeIntervalSince(s)) }?.ts }
            VStack(alignment: .leading, spacing: 10) {
                legend(at: point, all)
                Chart {
                    ForEach(all) { s in
                        LineMark(x: .value("Time", s.ts), y: .value("Percent", s.value))
                            .foregroundStyle(by: .value("Series", s.series))
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                            .interpolationMethod(.monotone)
                    }
                    if let point {
                        RuleMark(x: .value("Time", point))
                            .foregroundStyle(Theme.fgSubtle)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        ForEach(all.filter { $0.ts == point }) { s in
                            PointMark(x: .value("Time", s.ts), y: .value("Percent", s.value))
                                .foregroundStyle(by: .value("Series", s.series))
                                .symbolSize(36)
                        }
                    }
                }
                .chartForegroundStyleScale(["CPU": Theme.series1, "Memory": Theme.series2, "Disk": Theme.series3])
                .chartLegend(.hidden)
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 50, 100]) { value in
                        AxisGridLine().foregroundStyle(Theme.border)
                        AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%").font(.ui.caption2).foregroundStyle(Theme.fgSubtle) }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(range == "168h" ? date.formatted(.dateTime.day().month(.abbreviated)) : Clock.time(date, seconds: false))
                                    .font(.ui.caption2).foregroundStyle(Theme.fgSubtle)
                            }
                        }
                    }
                }
                .chartXSelection(value: $selected)
                // A short hold, then the finger reads along the line: a quick swipe still scrolls the
                // page, and a sideways drag is not taken for the system's swipe back.
                .chartGesture { proxy in
                    LongPressGesture(minimumDuration: 0.15)
                        .sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { value in
                            if case .second(true, let drag?) = value { proxy.selectXValue(at: drag.location.x) }
                        }
                        .onEnded { _ in selected = nil }
                }
                #if os(macOS)
                .macHoverSelection($selected, range: all.map(\.ts).min().flatMap { lo in all.map(\.ts).max().map { lo...max($0, lo) } })
                #endif
                .frame(height: 200)
                .sensoryFeedback(.selection, trigger: point)
                .accessibilityLabel("CPU, memory and disk over \(range == "1h" ? "1 hour" : range == "24h" ? "24 hours" : "7 days")")
            }
        }
    }

    /// The series' names with their colours; under a finger, their values at that moment and when.
    private func legend(at point: Date?, _ all: [Sample]) -> some View {
        HStack(spacing: 14) {
            ForEach([("CPU", Theme.series1), ("Memory", Theme.series2), ("Disk", Theme.series3)], id: \.0) { name, tone in
                HStack(spacing: 5) {
                    Circle().fill(tone).frame(width: 7, height: 7)
                    Text(name).foregroundStyle(Theme.fgMuted)
                    if let point, let v = all.first(where: { $0.ts == point && $0.series == name })?.value {
                        Text("\(Int(v.rounded()))%").foregroundStyle(Theme.fg).monospacedDigit()
                    }
                }
            }
            Spacer(minLength: 4)
            if let point {
                Text(Clock.time(point, seconds: false) + (Calendar.current.isDateInToday(point) ? "" : " · " + point.formatted(.dateTime.day().month(.abbreviated))))
                    .foregroundStyle(Theme.fgMuted)
                    .monospacedDigit()
            }
        }
        .font(.ui.caption)
        .animation(.snappy(duration: 0.15), value: point)
    }
}

/// The services running on the server and the volumes kept on it; a row opens its service.
private struct NodeContentsSection: View {
    let node: NodeInfo
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var contents: Loadable<NodeContents> = .loading

    var body: some View {
        LoadableView(state: contents, skeletonRows: 3, retry: load) { d in
            VStack(alignment: .leading, spacing: 28) {
                HomeSection("Services", count: d.services.count,
                            info: node.online
                                ? "Running on this server now, the busiest first; a service with replicas elsewhere counts only its containers here. A row opens the service."
                                : "What ran here when the server last reported. Whether it still runs is unknown until the server is back.") {
                    if !d.reported {
                        Text(node.online ? "Waiting for the server to report what runs on it." : "Unknown while the server is offline.")
                            .font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    } else if d.services.isEmpty {
                        Text("No service runs here yet.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    } else {
                        CardList {
                            ForEach(d.services) { s in serviceRow(s) }
                        }
                    }
                    if !d.others.isEmpty {
                        Text("Also running: \(d.others.map(\.name).joined(separator: ", ")) (builds and jobs Servera runs here).")
                            .font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                    }
                }
                if !d.volumes.isEmpty {
                    HomeSection("Volumes", count: d.volumes.count,
                                info: "Kept on this server's disk, so their services run here. To take the server out, move each with its service: Settings → Scale → Server.") {
                        CardList {
                            ForEach(d.volumes) { v in volumeRow(v) }
                        }
                    }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func load() async {
        do {
            contents = .loaded(try await session.client.get("/nodes/\(node.id.uuidString)/services"))
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if contents.value == nil { contents = .failed(homeMessage(error)) }
        }
    }

    private func open(project: UUID, environment: UUID, service: UUID?) {
        model.open(Destination(installationID: session.installation.id, projectID: project, environmentID: environment, serviceID: service))
    }

    private func serviceRow(_ s: NodeContents.Service) -> some View {
        let (label, tone): (String, Color) =
            !node.online ? ("Unknown", Theme.fgSubtle)
            : s.state == "failed" ? ("Failed", Theme.danger)
            : s.state == "exited" ? ("Stopped", Theme.fgSubtle)
            : s.state == "starting" ? ("Starting", Theme.change)
            : s.healthy < s.containers ? ("\(s.healthy) of \(s.containers) healthy", Theme.warning)
            : (s.containers > 1 ? "\(s.containers) healthy" : "Healthy", Theme.success)
        let cpu = s.cpuPercent < 0.1 ? "0%" : String(format: "%.1f%%", s.cpuPercent)
        return Button { open(project: s.projectId, environment: s.environmentId, service: s.serviceId) } label: {
            HStack(spacing: 12) {
                ServiceIcon(kind: s.serviceKind, template: s.serviceTemplate, icon: s.serviceIcon, sourceType: s.sourceType, repo: s.repo, image: nil, size: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Text("\(s.projectName) / ").foregroundStyle(Theme.fgMuted))\(Text(s.serviceName).fontWeight(.medium))\(s.environmentName != "production" ? Text(" · \(s.environmentName)").foregroundStyle(Theme.fgSubtle) : Text(""))")
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if sizeClass != .regular {
                        Text("CPU \(cpu) · \(homeBytes(s.memoryBytes))").font(.ui.caption).foregroundStyle(Theme.fgMuted).monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
                if sizeClass == .regular {
                    Text(cpu).frame(width: 64, alignment: .trailing).accessibilityLabel("CPU \(cpu)")
                    Text(homeBytes(s.memoryBytes)).frame(width: 80, alignment: .trailing)
                }
                HStack(spacing: 6) {
                    Text(label)
                    Circle().fill(tone).frame(width: 8, height: 8)
                }
                .accessibilityHint(s.restarts > 0 ? "Restarted \(s.restarts) \(s.restarts == 1 ? "time" : "times")" : "")
                Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
            }
            .font(.ui.caption)
            .foregroundStyle(Theme.fgMuted)
            .monospacedDigit()
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func volumeRow(_ v: NodeContents.Volume) -> some View {
        Button { if v.serviceId != nil { open(project: v.projectId, environment: v.environmentId, service: v.serviceId) } } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(v.name).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                    Text(v.mountPath).font(.ui.caption.monospaced()).foregroundStyle(Theme.fgMuted).lineLimit(1)
                    Text("\(v.projectName)\(v.serviceName.map { " / \($0)" } ?? "")\(v.environmentName != "production" ? Text(" · \(v.environmentName)").foregroundStyle(Theme.fgSubtle) : Text(""))")
                        .font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(homeBytes(v.usedBytes)).font(.ui.caption).foregroundStyle(Theme.fgMuted).monospacedDigit()
                Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                    .opacity(v.serviceId == nil ? 0 : 1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(v.serviceId == nil)
    }
}

/// RAID arrays and each disk's SMART result.
private struct NodeDisks: View {
    let storage: NodeStorage

    var body: some View {
        let arrays = storage.arrays ?? []
        let disks = storage.disks ?? []
        if !arrays.isEmpty || !disks.isEmpty {
            HomeSection("Disks", info: "RAID arrays and each disk's SMART check\(storage.smartCheckedAt.map { ", last read \(relativeTime($0))" } ?? ""). A failing disk or a degraded array is reported to the notification channels.") {
                CardList {
                    ForEach(arrays, id: \.name) { a in
                        let ok = a.active >= a.devices
                        row(title: a.name, detail: NodeStorage.levelName(a.level),
                            note: "\(a.active) of \(a.devices) disks\(a.sync.map { " · \($0)" } ?? "")",
                            state: ok ? "Healthy" : "Degraded", tone: ok ? Theme.success : Theme.warning)
                    }
                    ForEach(disks, id: \.device) { d in
                        let ok = d.passed && (d.problem ?? "").isEmpty
                        row(title: d.device, detail: d.model, note: d.wearPercent.map { "\($0)% worn" },
                            state: ok ? "Healthy" : (d.problem?.homeNonEmpty ?? "Failing"), tone: ok ? Theme.success : Theme.danger)
                    }
                }
            }
        }
    }

    private func row(title: String, detail: String?, note: String?, state: String, tone: Color) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(title).font(.ui.subheadline.monospaced().weight(.medium)))\(detail.map { Text(" · \($0)").foregroundStyle(Theme.fgMuted) } ?? Text(""))")
                    .font(.ui.subheadline).foregroundStyle(Theme.fg).lineLimit(1)
                if let note { Text(note).font(.ui.caption).foregroundStyle(Theme.fgMuted) }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Text(state).lineLimit(1)
                Circle().fill(tone).frame(width: 8, height: 8)
            }
            .font(.ui.caption)
            .foregroundStyle(Theme.fgMuted)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// A server that has not joined yet: a new join command, since the first was shown only once.
private struct NodeJoinSection: View {
    let node: NodeInfo
    @Environment(Session.self) private var session
    @State private var join: NodeJoin?
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        HomeSection("Join", info: "The join command was shown once, when the server was added. A new one replaces it: the old command stops working.") {
            if let join {
                NodeJoinCommand(join: join)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Run the join command as root on a fresh Ubuntu machine, and it joins as \(node.name).")
                        .font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    SmallButton(title: "Show a New Join Command", busy: busy) {
                        Task {
                            busy = true
                            defer { busy = false }
                            do { join = try await session.client.call("POST", "/nodes/\(node.id.uuidString)/token", body: Empty()) } catch { failure = homeMessage(error) }
                        }
                    }
                    if let failure { HomeErrorLine(text: failure) }
                }
            }
        }
    }
}
