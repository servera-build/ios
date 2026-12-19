import SwiftUI

/// VolumePanel.tsx on the Mac: the volume beside the canvas, in the service panel's frame: the
/// drive, its name and whose volume it is (a link to that service), the underlined tabs, Metrics,
/// Backups (an app's volume) and Settings.
struct MacVolumePanel: View {
    let context: ServiceContext
    let volume: SvcVolume
    let onClose: () -> Void
    let openService: () -> Void
    @Environment(Session.self) private var session: Session?
    @State private var tab = Tab.metrics
    @State private var nodes: [SvcNode] = []
    @State private var toast: Toast?

    enum Tab: String { case metrics = "Metrics", backups = "Backups", settings = "Settings" }

    private var isDatabase: Bool { context.service.kind == "database" }
    private var server: SvcNode? { nodes.first { $0.id == volume.nodeId } }
    private var tabs: [Tab] { isDatabase ? [.metrics, .settings] : [.metrics, .backups, .settings] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            DSUnderlineTabs(selection: $tab, options: tabs.map { ($0, $0.rawValue) }, size: DS.Text.lead, height: 44, spacing: 24)
                .padding(.horizontal, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsHairline(.bottom)
            ScrollView {
                switch tab {
                case .metrics:
                    MacVolumeMetrics(context: context, volume: volume, server: server)
                        .padding(.horizontal, 28).padding(.vertical, 24)
                case .backups:
                    SvcVolumeBackups(context: context, volume: volume)
                        .padding(.horizontal, 28).padding(.vertical, 24)
                case .settings:
                    MacVolumeSettings(context: context, volume: volume, server: server, multi: nodes.count > 1,
                                      isOwner: session?.isAdmin == true, deleted: onClose, openService: openService)
                        .frame(maxWidth: 720, alignment: .leading)
                        .padding(.horizontal, 32).padding(.top, 32).padding(.bottom, 24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .scrollIndicators(.automatic)
        }
        .background(DS.surface)
        .environment(\.svcToast, $toast)
        .toast($toast)
        .task { nodes = (try? await context.client.get("/nodes")) ?? [] }
        .onChange(of: volume.id) { tab = .metrics }
    }

    private var header: some View {
        HStack(spacing: 14) {
            DSIcon(.hardDrive, size: 40, stroke: 1.5).foregroundStyle(DS.fg)
            VStack(alignment: .leading, spacing: 2) {
                Text(volume.name)
                    .ds(DS.Text.heading, .bold, design: .display, leading: .tight, tracking: -0.025)
                    .foregroundStyle(DS.fg)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("Volume of").fixedSize()
                    MacServiceLink(name: context.service.name, action: openService)
                    if nodes.count > 1, let server {
                        Text("·")
                        Text("on \(server.name)").lineLimit(1)
                    }
                }
                .ds(DS.Text.body)
                .foregroundStyle(DS.fgMuted)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                DSIcon(.x, size: 24, stroke: 1.75)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(MacMutedHoverStyle())
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close (Esc)")
            .dsTooltip("Close (Esc)", side: .bottom)
            .padding(.trailing, -6)
        }
        .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 16)
    }
}

/// A service named in a line of text that opens it: the text colour, underlined on hover, a ↗.
private struct MacServiceLink: View {
    let name: String
    var arrow = true
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 2) {
                Text(name).underline(hovering).foregroundStyle(DS.fg).lineLimit(1)
                if arrow { DSIcon(.arrowUpRight, size: 12).foregroundStyle(DS.fgMuted) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open \(name)")
    }
}

/// Muted until the pointer is over it, then the text colour (the panel's ×).
private struct MacMutedHoverStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MacMutedHoverBody(configuration: configuration)
    }
}

private struct MacMutedHoverBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false

    var body: some View {
        configuration.label
            .foregroundStyle(hovering ? DS.fg : DS.fgMuted)
            .onHover { hovering = $0 }
    }
}

/// VolumeMetrics: Usage and its range, the size now and how it moved in a card with the step
/// chart, the server's disk it grows into under it.
private struct MacVolumeMetrics: View {
    let context: ServiceContext
    let volume: SvcVolume
    let server: SvcNode?
    @State private var range = "24h"
    @State private var result: Loadable<SvcSeriesResult> = .loading

    private static let ranges = [("1h", "1H", "1h"), ("6h", "6H", "6h"), ("24h", "24H", "24h"), ("7d", "7D", "168h")]
    /// VOLUME_SLOT: the volume's colour, series 7.
    private static let slot = 6

    var body: some View {
        let values = result.value?.series.first { $0.id == volume.id }?.values ?? []
        let latest = values.last { $0 != nil }.flatMap { $0 } ?? Double(volume.usedBytes ?? 0)
        let first = values.first { $0 != nil }.flatMap { $0 }
        let growth = first.map { latest - $0 }
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Usage").ds(DS.Text.body, .semibold).foregroundStyle(DS.fgMuted)
                Spacer()
                DSSegmented(selection: $range, options: Self.ranges.map { ($0.0, $0.1) })
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(formatBytes(latest))
                        .ds(DS.Text.display, .semibold, leading: .tight, tracking: -0.025)
                        .monospacedDigit()
                        .foregroundStyle(DS.fg)
                        .contentTransition(.numericText())
                    Spacer()
                    if let growth, abs(growth) >= 1_048_576 {
                        Text("\(growth > 0 ? "+" : "−")\(formatBytes(abs(growth))) in \(Self.ranges.first { $0.0 == range }?.1 ?? "")")
                            .ds(DS.Text.caption)
                            .monospacedDigit()
                            .foregroundStyle(growth > 0 ? DS.fgMuted : DS.success)
                    }
                }
                switch result {
                case .loading:
                    DSMarkLoader().frame(height: 220)
                case .failed(let reason):
                    SvcFailure(text: reason)
                case .loaded(let data):
                    ProjTimeChart(times: data.times ?? [], series: [.init(id: volume.id.uuidString, name: "Used", slot: Self.slot, values: values)],
                                  format: { formatBytes($0) }, height: 220)
                        .padding(.top, 8)
                }
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 8)
            .background(DS.surface2.opacity(0.5), in: .rect(cornerRadius: DS.Radius.panel, style: .continuous))
            diskBar(used: latest)
        }
        .task(id: range) { await load() }
    }

    @ViewBuilder
    private func diskBar(used: Double) -> some View {
        if let total = server?.capacity?.diskBytes, let free = server?.capacity?.diskFree, total > 0 {
            let others = max(0, total - free - used)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(server.map { "\($0.name)'s disk" } ?? "The server's disk").ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
                    Spacer()
                    Text("\(formatBytes(free)) free of \(formatBytes(total))").ds(DS.Text.caption).monospacedDigit().foregroundStyle(DS.fgMuted)
                }
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        // A few points at least: a volume of megabytes on a disk of terabytes is still there.
                        Rectangle().fill(DS.series7).frame(width: max(used > 0 ? 4 : 0, geo.size.width * used / total))
                        Rectangle().fill(DS.fgSubtle.opacity(0.6)).frame(width: geo.size.width * others / total)
                        Spacer(minLength: 0)
                    }
                    .background(DS.surface3)
                    .clipShape(.capsule)
                }
                .frame(height: 8)
                .padding(.top, 12)
                .accessibilityHidden(true)
                HStack(spacing: 16) {
                    legend(DS.series7, "This volume")
                    legend(DS.fgSubtle.opacity(0.6), "Everything else on the server")
                }
                .padding(.top, 10)
                Text("A volume has no size of its own: it grows into the free space of its server's disk, and Servera warns when that runs low.")
                    .ds(DS.Text.caption, leading: .relaxed)
                    .foregroundStyle(DS.fgMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .background(DS.surface2.opacity(0.5), in: .rect(cornerRadius: DS.Radius.panel, style: .continuous))
        }
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
        }
    }

    private func load() async {
        let since = Self.ranges.first { $0.0 == range }?.2 ?? "24h"
        do {
            result = .loaded(try await context.client.get(
                "/projects/\(context.projectID.uuidString)/observability",
                query: context.query.merging(["metric": "disk", "since": since, "services": context.service.id.uuidString]) { $1 }))
        } catch {
            if result.value == nil { result = .failed(error.localizedDescription) }
        }
    }
}

/// VolumeSettings: Mount, Server and Danger Zone as the service's settings draw their sections.
private struct MacVolumeSettings: View {
    let context: ServiceContext
    let volume: SvcVolume
    let server: SvcNode?
    let multi: Bool
    let isOwner: Bool
    let deleted: () -> Void
    let openService: () -> Void
    @Environment(\.svcToast) private var toast
    @State private var confirming = false
    @State private var busy = false

    private var needed: Bool { context.service.kind == "database" }
    private var running: Bool { context.item.deployment?.status == .active }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MacVolumeSection(title: "Mount", icon: .folderInput) {
                SvcSetting("Mount path", detail: "Where \(context.service.name) sees this volume. Set when the volume was created.") {
                    row(icon: .hardDrive) {
                        Text(volume.mountPath).ds(DS.Text.lead, design: .mono).foregroundStyle(DS.fg).lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 4) {
                            Text("in")
                            MacServiceLink(name: context.service.name, arrow: false, action: openService)
                            Text("· created \(relativeTime(volume.createdAt))")
                        }
                        .ds(DS.Text.caption)
                        .foregroundStyle(DS.fgMuted)
                    }
                }
            }
            MacVolumeSection(title: "Server", icon: .server) {
                SvcSetting("Stored on", detail: multi
                           ? "A volume stays on its server. Moving \(context.service.name) to another server copies its data there, checked before it starts (Settings → Scale)."
                           : "The disk of the server Servera runs on.") {
                    row(icon: .server) {
                        Text(server?.name ?? "This server").ds(DS.Text.lead, .medium).foregroundStyle(DS.fg).lineLimit(1)
                        if let total = server?.capacity?.diskBytes, let free = server?.capacity?.diskFree {
                            Text("\(formatBytes(Double(volume.usedBytes ?? 0))) used by this volume · \(formatBytes(free)) free of \(formatBytes(total))")
                                .ds(DS.Text.caption)
                                .monospacedDigit()
                                .foregroundStyle(DS.fgMuted)
                        }
                    }
                }
            }
            MacVolumeSection(title: "Danger Zone", icon: .trash, danger: true, last: true) {
                SvcSetting("Delete volume", detail: needed ? nil : "\(context.service.name) loses everything on it. It must be stopped first.") {
                    if needed {
                        HStack(alignment: .top, spacing: 12) {
                            DSIcon(.info, size: 16).foregroundStyle(DS.change).padding(.top, 2)
                            Text("\(context.service.name) keeps its data on this volume and needs it. To remove the volume, delete the database (Settings → Danger Zone); its backups stay where they are.")
                                .ds(DS.Text.body, leading: .relaxed)
                                .foregroundStyle(DS.fg)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DS.changeSoft, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            DSButton("Delete Volume", variant: .danger, size: .sm, icon: .trash, loading: busy) { confirming = true }
                                .disabled(!isOwner || running || busy)
                                .help(running ? "Stop \(context.service.name) first" : "")
                            if running {
                                Text("Stop \(context.service.name) first: a running service keeps writing to it.")
                                    .ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                            }
                        }
                    }
                }
            }
        }
        .dsConfirm(isPresented: $confirming, title: "Delete \(volume.name)?",
                   description: "Everything \(context.service.name) stored at \(volume.mountPath) goes with it. The next deploy starts without it.",
                   confirmLabel: "Delete Volume", danger: true, loading: busy) { Task { await delete() } }
    }

    /// The setting's value as a row on surface-2: its mark, then two lines.
    private func row<Lines: View>(icon: DSIcons, @ViewBuilder lines: () -> Lines) -> some View {
        HStack(spacing: 14) {
            DSIcon(icon, size: 18).foregroundStyle(DS.fgMuted)
            VStack(alignment: .leading, spacing: 2) { lines() }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
    }

    private func delete() async {
        busy = true
        defer { busy = false }
        if await svcRun(toast, success: "\(volume.name) deleted", {
            try await context.client.send("DELETE", "/services/\(context.service.id.uuidString)/volumes/\(volume.id.uuidString)", query: context.query)
        }) {
            await context.reload()
            deleted()
        }
    }
}

/// SettingsSection for the volume's own sections: the mark in a 40-point ring on a line down to
/// the next section, the title beside it, the settings under it.
private struct MacVolumeSection<Content: View>: View {
    let title: String
    let icon: DSIcons
    var danger = false
    var last = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .ds(DS.Text.title, .semibold, leading: .none, tracking: -0.025)
                .foregroundStyle(danger ? DS.danger : DS.fg)
                .frame(height: 40)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 36) { content }
                .padding(.top, 20)
                .padding(.bottom, last ? 0 : 56)
        }
        .padding(.leading, 56)
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .top) {
                if !last { Rectangle().fill(DS.border).frame(width: 1).padding(.top, 40) }
                DSIcon(icon, size: 17, stroke: 1.75)
                    .foregroundStyle(danger ? DS.danger : DS.fgMuted)
                    .frame(width: 40, height: 40)
                    .background(DS.surface, in: .circle)
                    .overlay(Circle().strokeBorder(danger ? DS.danger.opacity(0.45) : DS.borderStrong, lineWidth: 1))
            }
            .frame(width: 40)
            .frame(maxHeight: .infinity, alignment: .top)
            .accessibilityHidden(true)
        }
    }
}
