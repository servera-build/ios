import SwiftUI

/// The dashboard's Servers (features/nodes/NodesPage.tsx): one line on whether every server is
/// well, what they hold together, then one row per server, problems first; a row opens the server.
struct ServersScreen: View {
    /// Changes made elsewhere wake the loop below (the Mac); without, it polls.
    @Environment(LiveChanges.self) private var live: LiveChanges?
    @Environment(Session.self) private var session
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var nodes: Loadable<[NodeInfo]> = .loading
    @State private var adding = false

    static let summary = "The machines your projects run on, joined by an encrypted private network."

    var body: some View {
        #if os(macOS)
        macBody
        #else
        iosBody
        #endif
    }

    private var iosBody: some View {
        PaneScroll {
            Text(Self.summary).font(.ui.subheadline).foregroundStyle(Theme.fgMuted).padding(.top, -12)
            if !session.isAdmin {
                // Servers are the installation's: someone else is told whose they are.
                ScreenMessage(title: "Managed by the administrator",
                              detail: "The installation's administrator manages its servers. Your projects run on them as before.")
                    .padding(.top, 40)
            } else {
                switch nodes {
                case .loading:
                    VStack(alignment: .leading, spacing: 24) {
                        SkeletonBlock(radius: Theme.card).frame(width: 220, height: 52)
                        SkeletonRows(rows: 3)
                    }
                case .failed(let reason):
                    LoadableView(state: Loadable<Void>.failed(reason), retry: load) { _ in EmptyView() }
                case .loaded(let all):
                    let list = Self.sorted(all)
                    if list.isEmpty {
                        ScreenMessage(title: "No servers yet",
                                      detail: "Add a server and run the command it shows on a fresh Ubuntu machine.",
                                      action: ("Add Server", { adding = true }))
                            .padding(.top, 40)
                    } else {
                        status(list)
                        if list.count > 1 { capacity(list) }
                        HomeSection(title: "Servers", count: list.count,
                                    info: "A new service goes to the server with the most free memory, unless it is told where to run. A row opens the server.") {
                            SmallButton(title: "Add Server", systemImage: "plus") { adding = true }
                        } content: {
                            CardList {
                                ForEach(list) { node in
                                    NavigationLink(value: NodeRoute(id: node.id)) { NodeRow(node: node, wide: sizeClass == .regular) }
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Servers")
        .navigationDestination(for: NodeRoute.self) { NodeScreen(nodeID: $0.id) }
        .refreshable { await load() }
        .sheet(isPresented: $adding) { NodeAddSheet() }
        .task(id: session.isAdmin) {
            guard session.isAdmin else { return }
            while !Task.isCancelled {
                await load()
                await LiveChanges.wait(live, seconds: 5)
            }
        }
    }

    /// Problems first (offline, waiting to join, a disk problem, not taking services), then by name.
    static func sorted(_ nodes: [NodeInfo]) -> [NodeInfo] {
        nodes.filter { $0.capacity != nil || $0.status == "pending" }
            .sorted { ($0.state.id.rawValue, $0.name) < ($1.state.id.rawValue, $1.name) }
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

    /// One line on the servers as a whole: the problem that matters most, or that all is well.
    private func status(_ list: [NodeInfo]) -> some View {
        let by = { (id: NodeState.ID) in list.filter { $0.state.id == id } }
        let offline = by(.offline), disk = by(.disk), pending = by(.pending), cordoned = by(.cordoned)
        let live = list.filter(\.online)
        let services = list.reduce(0) { $0 + ($1.services ?? 0) }
        let name = { (ns: [NodeInfo], one: String, many: String) in ns.count == 1 ? "\(ns[0].name) \(one)" : "\(ns.count) servers \(many)" }
        let (tone, line): (Color, String) =
            !offline.isEmpty ? (Theme.danger, name(offline, "is offline", "are offline"))
            : !disk.isEmpty ? (Theme.warning, name(disk, "has a disk problem", "have a disk problem"))
            : !pending.isEmpty ? (Theme.fgSubtle, name(pending, "is waiting to join", "are waiting to join"))
            : !cordoned.isEmpty ? (Theme.warning, name(cordoned, "is not taking new services", "are not taking new services"))
            : (Theme.success, list.count == 1 ? "The server is healthy" : "All \(list.count) servers are healthy")
        let detail = offline.count == 1
            ? "\(offline[0].state.detail ?? ""). Its services cannot run until it is back, or they are moved."
            : disk.count == 1 ? disk[0].state.detail
            : "\(homePlural(services, "service")) on \(homePlural(live.count, "server"))."
        return StatusLine(tone: tone, title: line, detail: detail)
    }

    /// What the servers hold together: CPU, memory and disk in use of their total (online servers).
    private func capacity(_ list: [NodeInfo]) -> some View {
        let live = list.filter(\.online)
        let sum = { (f: (NodeInfo) -> Double?) in live.reduce(0) { $0 + (f($1) ?? 0) } }
        let cores = sum { $0.capacity?.cpus.map(Double.init) }
        let cpuUsed = sum { (($0.capacity?.cpuPercent ?? 0) / 100) * Double($0.capacity?.cpus ?? 0) }
        let mem = sum { $0.capacity?.memoryBytes }
        let memUsed = sum { $0.capacity?.memoryUsed }
        let disk = sum { $0.capacity?.diskBytes }
        let diskUsed = sum { $0.usage.diskUsed }
        return HomeSection("Capacity", info: "CPU, memory and disk in use on the servers that are online, of what they have together.") {
            HStack(alignment: .top, spacing: sizeClass == .regular ? 40 : 16) {
                total("CPU", value: cores > 0 ? "\(Int((cpuUsed / cores * 100).rounded()))%" : "—", of: "of \(Int(cores)) vCPU",
                      pct: cores > 0 ? cpuUsed / cores * 100 : nil)
                total("Memory", value: homeBytes(memUsed), of: "of \(homeBytes(mem))", pct: mem > 0 ? memUsed / mem * 100 : nil)
                total("Disk", value: homeBytes(diskUsed), of: "of \(homeBytes(disk))", pct: disk > 0 ? diskUsed / disk * 100 : nil)
            }
            .padding(.top, 4)
        }
    }

    private func total(_ label: String, value: String, of: String, pct: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            Text(value).font(.ui.title3.weight(.semibold)).foregroundStyle(Theme.fg).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(of).font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
            if let pct { HomeMeter(percent: pct, label: label).padding(.top, 6) } else { Color.clear.frame(height: 6).padding(.top, 6) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A server's row: its state's dot, its name and where it is; on a phone its use as a line of text,
/// on a wide window as meters; the services it runs.
struct NodeRow: View {
    let node: NodeInfo
    var wide = false

    var body: some View {
        let state = node.state
        let u = node.usage
        let c = node.capacity
        let place = [node.controlPlane == true ? "runs Servera" : nil, node.publicAddress.homeNonEmpty ?? node.meshAddress.homeNonEmpty]
            .compactMap { $0 }.joined(separator: " · ")
        HStack(spacing: 14) {
            StatusDot(tone: state.tone, pulsing: state.id == .pending)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.name).font(.ui.body.weight(.semibold)).foregroundStyle(Theme.fg).lineLimit(1)
                if node.online, !wide {
                    Text("CPU \(nodePercent(u.cpu)) · Memory \(nodePercent(u.memory)) · Disk \(nodePercent(u.disk))")
                        .font(.ui.caption).foregroundStyle(Theme.fgMuted).monospacedDigit().lineLimit(1)
                }
                Group {
                    if state.id != .online {
                        Text("\(Text(state.label).foregroundStyle(state.tone == Theme.fgSubtle ? Theme.fgMuted : state.tone))\(place.isEmpty ? "" : " · \(place)")")
                    } else {
                        Text(place)
                    }
                }
                .font(.ui.caption)
                .foregroundStyle(Theme.fgMuted)
                .lineLimit(1)
            }
            .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
            if wide {
                if node.online {
                    cell("CPU", u.cpu, c?.cpus.map { "\($0) vCPU" } ?? "")
                    cell("Memory", u.memory, c?.memoryBytes.map(homeBytes) ?? "")
                    cell("Disk", u.disk, c?.diskBytes.map(homeBytes) ?? "")
                } else {
                    Text(state.detail ?? "").font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(2)
                        .frame(minWidth: 300, maxWidth: .infinity, alignment: .leading)
                }
            }
            Text(node.online ? "\(node.services ?? 0)" : "—")
                .font(.ui.body.weight(.medium))
                .foregroundStyle(Theme.fg)
                .monospacedDigit()
                .frame(minWidth: 28, alignment: .trailing)
                .accessibilityLabel(node.online ? homePlural(node.services ?? 0, "service") : "")
            Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
        }
        .padding(.leading, 10)
        .padding(.trailing, 16)
        .padding(.vertical, 12)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func cell(_ label: String, _ pct: Double?, _ of: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(nodePercent(pct)).font(.ui.caption.weight(.medium)).foregroundStyle((pct ?? 0) > 90 ? Theme.danger : Theme.fg).monospacedDigit()
                Spacer(minLength: 4)
                Text(of).font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
            }
            if let pct { HomeMeter(percent: pct, label: label) } else { Capsule().fill(Theme.surface3.opacity(0.6)).frame(height: 6) }
        }
        .frame(maxWidth: .infinity)
    }
}

#if os(macOS)
extension ServersScreen {
    /// NodesPage.tsx on the Mac: the page's line under the window's title, whether all is well,
    /// what the servers hold together, then the servers as a table.
    var macBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.summary).ds(DS.Text.lead).foregroundStyle(DS.fgMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 28)
                    .dsHairline(.bottom)
                    .padding(.bottom, 32)
                if !session.isAdmin {
                    DSEmptyState(icon: .server, title: "Managed by the administrator",
                                 description: "The installation's administrator manages its servers. Your projects run on them as before.")
                } else {
                    switch nodes {
                    case .loading:
                        VStack(alignment: .leading, spacing: 24) {
                            DSSkeleton().frame(width: 320, height: 56)
                            DSSkeleton().frame(height: 192)
                        }
                    case .failed(let reason):
                        DSErrorState(message: reason) { Task { await load() } }
                    case .loaded(let all):
                        let list = Self.sorted(all)
                        if list.isEmpty {
                            DSEmptyState(icon: .server, title: "No servers yet",
                                         description: "Add a server and run the command it shows on a fresh Ubuntu machine.") {
                                DSButton("Add Server", variant: .primary) { adding = true }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 40) {
                                status(list)
                                if list.count > 1 { macCapacity(list) }
                                DSSection(title: "Servers", count: list.count,
                                          info: "A new service goes to the server with the most free memory, unless it is told where to run. A row opens the server.") {
                                    DSButton("Add Server", size: .sm, icon: .plus) { adding = true }
                                } content: {
                                    MacNodeTable(nodes: list)
                                }
                            }
                        }
                    }
                }
            }
            .macPageColumn()
            .padding(.top, 24)
            .padding(.bottom, 96)
            .dsPageLeading()
        }
        .background(DS.bg)
        .navigationTitle("Servers")
        .navigationDestination(for: NodeRoute.self) { NodeScreen(nodeID: $0.id) }
        .sheet(isPresented: $adding) { NodeAddSheet() }
        .task(id: session.isAdmin) {
            guard session.isAdmin else { return }
            while !Task.isCancelled {
                await load()
                await LiveChanges.wait(live, seconds: 5)
            }
        }
    }

    /// Fleet: three figures, each with what it is of and a meter (a dl of three columns).
    private func macCapacity(_ list: [NodeInfo]) -> some View {
        let live = list.filter(\.online)
        let sum = { (f: (NodeInfo) -> Double?) in live.reduce(0) { $0 + (f($1) ?? 0) } }
        let cores = sum { $0.capacity?.cpus.map(Double.init) }
        let cpuUsed = sum { (($0.capacity?.cpuPercent ?? 0) / 100) * Double($0.capacity?.cpus ?? 0) }
        let mem = sum { $0.capacity?.memoryBytes }
        let memUsed = sum { $0.capacity?.memoryUsed }
        let disk = sum { $0.capacity?.diskBytes }
        let diskUsed = sum { $0.usage.diskUsed }
        return DSSection(title: "Capacity", info: "CPU, memory and disk in use on the servers that are online, of what they have together.") {
            EmptyView()
        } content: {
            HStack(alignment: .top, spacing: 40) {
                macTotal("CPU", value: cores > 0 ? "\(Int((cpuUsed / cores * 100).rounded()))%" : "—", of: "of \(Int(cores)) vCPU",
                         pct: cores > 0 ? cpuUsed / cores * 100 : nil)
                macTotal("Memory", value: homeBytes(memUsed), of: "of \(homeBytes(mem))", pct: mem > 0 ? memUsed / mem * 100 : nil)
                macTotal("Disk", value: homeBytes(diskUsed), of: "of \(homeBytes(disk))", pct: disk > 0 ? diskUsed / disk * 100 : nil)
            }
            .padding(.top, 8)
        }
    }

    private func macTotal(_ label: String, value: String, of: String, pct: Double?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).ds(DS.Text.body).foregroundStyle(DS.fgMuted)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value).ds(DS.Text.heading, .semibold, design: .display, leading: .none, tracking: -0.025)
                    .foregroundStyle(DS.fg).monospacedDigit().lineLimit(1)
                Text(of).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).lineLimit(1)
            }
            .padding(.top, 4)
            if let pct { HomeMeter(percent: pct, label: label).padding(.top, 12) } else { Color.clear.frame(height: 6).padding(.top, 12) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The servers' table (NodesPage.tsx): its columns named, then a row a server, problems first; a row
/// opens the server.
struct MacNodeTable: View {
    let nodes: [NodeInfo]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MacNodeColumns {
                Text("Name").padding(.leading, 20)
                Text("CPU")
                Text("Memory")
                Text("Disk")
                Text("Services").frame(maxWidth: .infinity, alignment: .trailing)
                Color.clear
            }
            .ds(DS.Text.caption)
            .foregroundStyle(DS.fgSubtle)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            VStack(spacing: 0) {
                ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                    NavigationLink(value: NodeRoute(id: node.id)) { MacNodeRow(node: node) }
                        .buttonStyle(.plain)
                        .overlay(alignment: .top) { if index > 0 { Rectangle().fill(DS.border).frame(height: 1) } }
                }
            }
            .padding(.horizontal, -12)
        }
    }
}

/// The table's columns: the name 1.6 parts, each meter 1 part, the services 80 points and the
/// chevron 16, 24 apart (the grid of NodesPage.tsx).
struct MacNodeColumns: Layout {
    private static let parts: [CGFloat?] = [1.6, 1, 1, 1, nil, nil]
    private static let fixed: [CGFloat] = [0, 0, 0, 0, 80, 16]
    private static let gap: CGFloat = 24

    private func widths(_ total: CGFloat, _ count: Int) -> [CGFloat] {
        let n = min(count, Self.parts.count)
        let fixedSum = (0..<n).reduce(0) { $0 + (Self.parts[$1] == nil ? Self.fixed[$1] : 0) }
        let partSum = (0..<n).reduce(0) { $0 + (Self.parts[$1] ?? 0) }
        let free = max(0, total - fixedSum - Self.gap * CGFloat(max(n - 1, 0)))
        return (0..<n).map { Self.parts[$0].map { free * $0 / partSum } ?? Self.fixed[$0] }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 720
        let w = widths(total, subviews.count)
        let height = zip(subviews, w).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let w = widths(bounds.width, subviews.count)
        var x = bounds.minX
        for (view, width) in zip(subviews, w) {
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: nil))
            x += width + Self.gap
        }
    }
}

/// A server's row: its state as a dot, its name and where it is, a meter each for CPU, memory and
/// disk, the services it runs; the chevron on hover.
struct MacNodeRow: View {
    let node: NodeInfo
    @State private var hovering = false

    var body: some View {
        let state = node.state
        let u = node.usage
        let c = node.capacity
        let place = [node.controlPlane == true ? "runs Servera" : nil, node.publicAddress.homeNonEmpty ?? node.meshAddress.homeNonEmpty]
            .compactMap { $0 }.joined(separator: " · ")
        MacNodeColumns {
            HStack(spacing: 12) {
                // A plain dot in the state's colour (size-2), as the dashboard draws it.
                Circle().fill(state.tone).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(node.name).ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg).lineLimit(1)
                    Group {
                        if state.id != .online {
                            Text("\(Text(state.label).foregroundStyle(state.tone == Theme.danger ? DS.danger : state.tone == Theme.warning ? DS.warning : DS.fgMuted))\(place.isEmpty ? "" : " · \(place)")")
                        } else {
                            Text(place)
                        }
                    }
                    .ds(DS.Text.caption)
                    .foregroundStyle(DS.fgMuted)
                    .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if node.online {
                cell("CPU", u.cpu, c?.cpus.map { "\($0) vCPU" } ?? "")
                cell("Memory", u.memory, c?.memoryBytes.map(homeBytes) ?? "")
                cell("Disk", u.disk, c?.diskBytes.map(homeBytes) ?? "")
            } else {
                Text(state.detail ?? "").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).lineLimit(2)
                Color.clear.frame(height: 1)
                Color.clear.frame(height: 1)
            }
            Text(node.online ? "\(node.services ?? 0)" : "—")
                .ds(DS.Text.lead, .medium)
                .foregroundStyle(DS.fg)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel(node.online ? homePlural(node.services ?? 0, "service") : "")
            DSIcon(.chevronRight, size: 16).foregroundStyle(DS.fgSubtle).opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .background(hovering ? DS.surface2.opacity(0.6) : .clear)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
    }

    private func cell(_ label: String, _ pct: Double?, _ of: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(nodePercent(pct)).ds(DS.Text.caption, .medium).foregroundStyle((pct ?? 0) > 90 ? DS.danger : DS.fg).monospacedDigit()
                Spacer(minLength: 4)
                Text(of).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).lineLimit(1)
            }
            if let pct { HomeMeter(percent: pct, label: label) } else { Capsule().fill(DS.surface3.opacity(0.6)).frame(height: 6) }
        }
        .frame(maxWidth: .infinity)
    }
}
#endif
