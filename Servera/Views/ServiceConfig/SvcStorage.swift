import Charts
import SwiftUI

/// Storage: the service's volume, which opens in a sheet of its own, or a way to add one.
struct SvcVolumeSettings: View {
    let context: ServiceContext
    /// After the volume's sheet closes: its backup settings may have changed the configuration.
    let onClosed: () async -> Void
    @Environment(\.svcToast) private var toast
    @State private var volumes: [SvcVolume]?
    @State private var adding = false
    @State private var mountPath = ""
    @State private var busy = false
    @State private var open: SvcVolume?

    private var path: String { "/services/\(context.service.id.uuidString)/volumes" }

    var body: some View {
        SvcSetting("Volume", detail: "Storage that survives deploys and restarts.", keywords: "disk persistent data mount") {
            if let volumes {
                if let volume = volumes.first {
                    Button { open = volume } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "externaldrive").foregroundStyle(Theme.fgMuted)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(volume.mountPath).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg)
                                Text("\(volume.name) · \(used(volume)) · created \(relativeTime(volume.createdAt))")
                                    .font(.ui.caption)
                                    .foregroundStyle(Theme.fgMuted)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 6)
                            Text("Open").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                            Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                        }
                        .padding(14)
                        .svcCard(padding: 0)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("volume-card")
                } else if adding {
                    VStack(alignment: .leading, spacing: 10) {
                        SvcTextField(placeholder: "/data", text: $mountPath, mono: true).accessibilityLabel("Mount path")
                        HStack(spacing: 8) {
                            Spacer()
                            SmallButton(title: "Cancel") { adding = false }
                            SmallButton(title: "Add", primary: true, busy: busy) { Task { await create() } }
                                .disabled(!mountPath.hasPrefix("/"))
                                .opacity(mountPath.hasPrefix("/") ? 1 : 0.45)
                        }
                    }
                    .svcCard(padding: 12)
                } else {
                    SmallButton(title: "Volume", systemImage: "plus") { adding = true }
                }
            } else {
                SkeletonBlock(radius: Theme.card).frame(height: 56)
            }
        }
        .task(id: context.service.id) { await load() }
        .sheet(item: $open, onDismiss: { Task { await load(); await onClosed() } }) { volume in
            SvcVolumeSheet(context: context, volume: volume)
        }
    }

    private func used(_ volume: SvcVolume) -> String {
        guard let bytes = volume.usedBytes, bytes > 0 else { return "size not measured yet" }
        return "\(formatBytes(Double(bytes))) used"
    }

    private func load() async {
        volumes = (try? await context.client.get(path, query: context.query)) ?? volumes ?? []
    }

    private struct Payload: Encodable, Sendable { let mountPath: String }

    private func create() async {
        busy = true
        defer { busy = false }
        if await svcRun(toast, success: "Volume added", {
            let _: SvcVolume = try await context.client.call("POST", path, query: context.query,
                                                             body: Payload(mountPath: mountPath.trimmingCharacters(in: .whitespaces)))
        }) {
            adding = false
            await load()
            SvcEvents.post()
            await context.reload()
        }
    }
}

/// A volume in a sheet of its own (VolumePanel.tsx): how full it has been, its backups (an app's),
/// where it is mounted and on which server, and its removal.
struct SvcVolumeSheet: View {
    let context: ServiceContext
    let volume: SvcVolume
    /// Opens the service the volume belongs to; the Mac's canvas passes it.
    var openService: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(Session.self) private var session: Session?
    @State private var tab = "metrics"
    @State private var nodes: [SvcNode] = []
    @State private var toast: Toast?

    private var isDatabase: Bool { context.service.kind == "database" }
    private var server: SvcNode? { nodes.first { $0.id == volume.nodeId } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    #if os(macOS)
                    // A Mac sheet shows no principal toolbar item: the title sits on the page.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(volume.name).font(.ui.title3.weight(.semibold)).foregroundStyle(Theme.fg)
                        heading
                    }
                    #endif
                    Picker("Volume sections", selection: $tab) {
                        Text("Metrics").tag("metrics")
                        if !isDatabase { Text("Backups").tag("backups") }
                        Text("Settings").tag("settings")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    switch tab {
                    case "backups": SvcVolumeBackups(context: context, volume: volume)
                    case "settings": settings
                    default: SvcVolumeMetrics(context: context, volume: volume, server: server)
                    }
                }
                .padding(20)
            }
            .background(Theme.bg)
            .environment(\.svcToast, $toast)
            .toast($toast)
            .toolbar {
                #if !os(macOS)
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(volume.name).font(.ui.headline).foregroundStyle(Theme.fg)
                        heading
                    }
                }
                #endif
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        #if os(macOS)
        .onExitCommand { dismiss() }
        #endif
        .presentationDetents([.large])
        .task { nodes = (try? await context.client.get("/nodes")) ?? [] }
    }

    @ViewBuilder private var heading: some View {
        if let openService {
            Button { openService() } label: { subtitle.underline() }
                .buttonStyle(.plain)
                .help("Open \(context.service.name)")
        } else {
            subtitle
        }
    }

    private var subtitle: some View {
        Text("Volume of \(context.service.name)\(nodes.count > 1 && server != nil ? " · on \(server!.name)" : "")")
            .font(.ui.caption)
            .foregroundStyle(Theme.fgMuted)
    }

    private var settings: some View {
        SvcVolumeSettingsPane(context: context, volume: volume, server: server, multi: nodes.count > 1,
                              isOwner: session?.isAdmin == true, deleted: { dismiss() })
    }
}

/// How full the volume has been over a range, and the server's disk it grows into.
private struct SvcVolumeMetrics: View {
    let context: ServiceContext
    let volume: SvcVolume
    let server: SvcNode?
    @State private var range = "24h"
    @State private var series: Loadable<[(Date, Double)]> = .loading
    @State private var selected: Date?

    private static let ranges = [("1h", "1H", "1h"), ("6h", "6H", "6h"), ("24h", "24H", "24h"), ("7d", "7D", "168h")]

    var body: some View {
        let values = series.value ?? []
        let latest = values.last?.1 ?? Double(volume.usedBytes ?? 0)
        let growth = values.first.map { latest - $0.1 }
        let point = selected.flatMap { s in values.min { abs($0.0.timeIntervalSince(s)) < abs($1.0.timeIntervalSince(s)) } }
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Usage").font(.ui.headline).foregroundStyle(Theme.fgMuted)
                Spacer()
                Picker("Time range", selection: $range) {
                    ForEach(Self.ranges, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(formatBytes(point?.1 ?? latest))
                        .font(.ui.largeTitle.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.fg)
                        .contentTransition(.numericText())
                    Spacer()
                    if let point {
                        Text(Clock.time(point.0, seconds: false) + (Calendar.current.isDateInToday(point.0) ? "" : " · " + point.0.formatted(.dateTime.day().month(.abbreviated))))
                            .font(.ui.caption.monospacedDigit())
                            .foregroundStyle(Theme.fgMuted)
                    } else if let growth, abs(growth) >= 1_048_576 {
                        Text("\(growth > 0 ? "+" : "−")\(formatBytes(abs(growth))) in \(Self.ranges.first { $0.0 == range }?.1 ?? "")")
                            .font(.ui.caption.monospacedDigit())
                            .foregroundStyle(growth > 0 ? Theme.fgMuted : Theme.success)
                    }
                }
                switch series {
                case .loading:
                    SkeletonBlock().frame(height: 200)
                case .failed(let reason):
                    SvcFailure(text: reason)
                case .loaded(let values):
                    Chart {
                        ForEach(Array(values.enumerated()), id: \.offset) { _, p in
                            AreaMark(x: .value("Time", p.0), y: .value("Used", p.1))
                                .foregroundStyle(Theme.series7.opacity(0.18))
                                .interpolationMethod(.monotone)
                            LineMark(x: .value("Time", p.0), y: .value("Used", p.1))
                                .foregroundStyle(Theme.series7)
                                .lineStyle(StrokeStyle(lineWidth: 1.5))
                                .interpolationMethod(.monotone)
                        }
                        if let point {
                            RuleMark(x: .value("Time", point.0)).foregroundStyle(Theme.fgSubtle).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            PointMark(x: .value("Time", point.0), y: .value("Used", point.1)).foregroundStyle(Theme.series7).symbolSize(40)
                        }
                    }
                    .chartXAxis {
                        AxisMarks { value in
                            AxisGridLine().foregroundStyle(Theme.border)
                            AxisValueLabel { if let d = value.as(Date.self) { Text(Clock.time(d, seconds: false)).font(.ui.caption2) } }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .trailing) { value in
                            AxisGridLine().foregroundStyle(Theme.border)
                            AxisValueLabel { if let v = value.as(Double.self) { Text(formatBytes(v)).font(.ui.caption2) } }
                        }
                    }
                    .chartXSelection(value: $selected)
                    .frame(height: 200)
                    .overlay {
                        if values.isEmpty {
                            Text("No usage measured yet").font(.ui.footnote).foregroundStyle(Theme.fgSubtle)
                        }
                    }
                    .sensoryFeedback(.selection, trigger: point?.0)
                    .accessibilityLabel("Usage over \(range)")
                }
            }
            .svcCard()
            diskBar(used: latest)
        }
        .task(id: range) { await load() }
    }

    @ViewBuilder
    private func diskBar(used: Double) -> some View {
        if let total = server?.capacity?.diskBytes, let free = server?.capacity?.diskFree, total > 0 {
            let others = max(0, total - free - used)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(server.map { "\($0.name)'s disk" } ?? "The server's disk").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                    Spacer()
                    Text("\(formatBytes(free)) free of \(formatBytes(total))").font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fgMuted)
                }
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        // A few points at least: a volume of megabytes on a disk of terabytes is still there.
                        Rectangle().fill(Theme.series7).frame(width: max(used > 0 ? 4 : 0, geo.size.width * used / total))
                        Rectangle().fill(Theme.fgSubtle.opacity(0.6)).frame(width: geo.size.width * others / total)
                        Spacer(minLength: 0)
                    }
                    .background(Theme.surface3)
                    .clipShape(.capsule)
                }
                .frame(height: 8)
                .accessibilityHidden(true)
                HStack(spacing: 14) {
                    Label { Text("This volume") } icon: { Circle().fill(Theme.series7).frame(width: 8, height: 8) }
                    Label { Text("Everything else on the server") } icon: { Circle().fill(Theme.fgSubtle.opacity(0.6)).frame(width: 8, height: 8) }
                }
                .font(.ui.caption)
                .foregroundStyle(Theme.fgMuted)
                Text("A volume has no size of its own: it grows into the free space of its server's disk, and Servera warns when that runs low.")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
            }
            .svcCard()
        }
    }

    private func load() async {
        let since = Self.ranges.first { $0.0 == range }?.2 ?? "24h"
        do {
            let result: SvcSeriesResult = try await context.client.get(
                "/projects/\(context.projectID.uuidString)/observability",
                query: context.query.merging(["metric": "disk", "since": since, "services": context.service.id.uuidString]) { $1 })
            let line = result.series.first { $0.id == volume.id }
            let times = result.times ?? []
            series = .loaded(zip(times, line?.values ?? []).compactMap { t, v in v.map { (t, $0) } })
        } catch {
            series = .failed(error.localizedDescription)
        }
    }
}

/// Where the volume is mounted and stored, and its removal (a database's volume is the database).
private struct SvcVolumeSettingsPane: View {
    let context: ServiceContext
    let volume: SvcVolume
    let server: SvcNode?
    let multi: Bool
    let isOwner: Bool
    let deleted: () -> Void
    @Environment(\.svcToast) private var toast
    @State private var confirming = false
    @State private var busy = false

    private var needed: Bool { context.service.kind == "database" }
    private var running: Bool { context.item.deployment?.status == .active }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            SvcSetting("Mount path", detail: "Where \(context.service.name) sees this volume. Set when the volume was created.") {
                HStack(spacing: 12) {
                    Image(systemName: "externaldrive").foregroundStyle(Theme.fgMuted)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(volume.mountPath).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg)
                        Text("in \(context.service.name) · created \(relativeTime(volume.createdAt))").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                    }
                }
                .svcCard(padding: 14)
            }
            SvcSetting("Stored on", detail: multi
                       ? "A volume stays on its server. Moving \(context.service.name) to another server copies its data there, checked before it starts (Settings → Scale)."
                       : "The disk of the server Servera runs on.") {
                HStack(spacing: 12) {
                    Image(systemName: "server.rack").foregroundStyle(Theme.fgMuted)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(server?.name ?? "This server").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                        if let total = server?.capacity?.diskBytes, let free = server?.capacity?.diskFree {
                            Text("\(formatBytes(Double(volume.usedBytes ?? 0))) used by this volume · \(formatBytes(free)) free of \(formatBytes(total))")
                                .font(.ui.caption.monospacedDigit())
                                .foregroundStyle(Theme.fgMuted)
                        }
                    }
                }
                .svcCard(padding: 14)
            }
            SvcSetting("Delete volume", detail: needed ? nil : "\(context.service.name) loses everything on it. It must be stopped first.") {
                if needed {
                    Label {
                        Text("\(context.service.name) keeps its data on this volume and needs it. To remove the volume, delete the database (Settings → Danger Zone); its backups stay where they are.")
                    } icon: {
                        Image(systemName: "info.circle").foregroundStyle(Theme.change)
                    }
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fg)
                    .svcCard(padding: 14)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Button(role: .destructive) { confirming = true } label: {
                            Label("Delete Volume", systemImage: "trash")
                                .font(.ui.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(Theme.danger.opacity(!isOwner || running ? 0.4 : 1), in: .rect(cornerRadius: Theme.control))
                        }
                        .disabled(!isOwner || running || busy)
                        if running {
                            Text("Stop \(context.service.name) first: a running service keeps writing to it.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                        }
                    }
                }
            }
        }
        .confirmationDialog("Delete \(volume.name)?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete Volume", role: .destructive) { Task { await delete() } }
        } message: {
            Text("Everything \(context.service.name) stored at \(volume.mountPath) goes with it. The next deploy starts without it.")
        }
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

/// An app volume's backups (ADR 0035): whether and how often it is backed up, how the copy treats
/// the running app, the backups, and Restore.
private struct SvcVolumeBackups: View {
    let context: ServiceContext
    let volume: SvcVolume
    @Environment(\.svcToast) private var toast
    @Environment(Session.self) private var session: Session?
    @State private var config: JSONValue?
    @State private var backups: Loadable<[SvcBackup]> = .loading
    @State private var offsite = false
    @State private var saving = false
    @State private var requested: Date?
    @State private var restoring: SvcBackup?

    private static let keepDays = [3, 7, 14, 30, 90]
    private static let triggers = ["schedule": "Scheduled", "manual": "By hand", "pre-restore": "Before a restore", "pre-delete": "Before deletion"]

    private var path: String { "/services/\(context.service.id.uuidString)" }
    private var canEdit: Bool { session?.isAdmin == true }

    var body: some View {
        let schedule = config?["backup.schedule"].string ?? ""
        let on = !schedule.isEmpty
        let keep = config?["backup.retentionDays"].int ?? 14
        let pause = config?["backup.pause"] == .bool(true)
        VStack(alignment: .leading, spacing: 24) {
            CardList {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: on ? "checkmark.shield" : "exclamationmark.shield")
                        .font(.ui.title3)
                        .foregroundStyle(on ? Theme.success : Theme.warning)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(on ? "Backed up \(svcDescribeBackup(schedule)), kept \(keep) days" : "Not backed up")
                            .font(.ui.headline)
                            .foregroundStyle(Theme.fg)
                        Text(!on ? "If this server is lost or a file is deleted by mistake, what is on this volume is gone. Backups copy it every day."
                             : offsite ? "Each copy is encrypted and leaves this server, so it survives losing the machine."
                             : "Copies stay on this server: they help with a mistake, not with losing the machine. An owner can send them off-site in Settings → Backups.")
                            .font(.ui.footnote)
                            .foregroundStyle(Theme.fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if !on, canEdit, config != nil {
                        SmallButton(title: "Turn On", primary: true, busy: saving) {
                            Task { await save(["schedule": .string(svcBackupPresets[0].cron), "retentionDays": .number(7)]) }
                        }
                    }
                }
                .padding(16)
                if on, canEdit {
                    VStack(alignment: .leading, spacing: 4) {
                        PickerRow(label: "How often", selection: Binding(get: { svcBackupPreset(schedule) }, set: { id in
                            if let p = svcBackupPresets.first(where: { $0.id == id }) { Task { await save(["schedule": .text(p.cron)]) } }
                        }), options: svcBackupPresets.map { ($0.id, $0.label) } + (svcBackupPreset(schedule) == "custom" ? [("custom", schedule)] : []))
                        PickerRow(label: "Keep for", selection: Binding(get: { keep }, set: { d in Task { await save(["retentionDays": .number(Double(d))]) } }),
                                  options: Array(Set(Self.keepDays + [keep])).sorted().map { ($0, "\($0) days") })
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("While the volume is copied").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                        SvcChoiceList(selection: Binding(get: { pause }, set: { p in Task { await save(["pause": .bool(p)]) } }), options: [
                            (false, "Keep the app running", "No interruption. A file written during the copy may be copied half-written; the backup names any that changed."),
                            (true, "Pause the app", "Every file copied whole, as at one moment. Requests wait while it is copied. For SQLite and other database files."),
                        ])
                    }
                    .padding(16)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Backups").font(.ui.headline).foregroundStyle(Theme.fgMuted)
                    Spacer()
                    // One backup now, scheduled or not (before a risky change, say): an extra, not a duty.
                    SmallButton(title: "Back Up Now", systemImage: "archivebox", busy: running) { Task { await backUp() } }
                }
                switch backups {
                case .loading:
                    SkeletonRows(rows: 3)
                case .failed(let reason):
                    SvcFailure(text: reason)
                case .loaded(let list) where list.isEmpty:
                    Text(on ? "The first backup runs on the schedule, or now with Back Up Now." : "No backups yet.")
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                        .frame(maxWidth: .infinity)
                        .svcCard(padding: 20)
                case .loaded(let list):
                    CardList {
                        ForEach(list) { b in row(b) }
                    }
                }
            }
        }
        .task { await load() }
        .task(id: requested) {
            while requested != nil, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                await loadBackups()
            }
        }
        .confirmationDialog("Restore this backup?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                            titleVisibility: .visible, presenting: restoring) { b in
            Button("Restore") { Task { await restore(b) } }
        } message: { b in
            Text("\(volume.name) gets the files from \(Clock.dateTime(b.createdAt)). \(context.service.name) stops while they are put back and starts again after. What the volume holds now is backed up first, so this can be undone.")
        }
    }

    private var running: Bool { requested != nil }

    private func row(_ b: SvcBackup) -> some View {
        let failed = b.status == "failed"
        let tone: Color = b.status == "succeeded" ? Theme.success : failed ? Theme.danger : Theme.warning
        return HStack(spacing: 12) {
            Circle().fill(tone).frame(width: 8, height: 8).accessibilityLabel(b.status)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(relativeTime(b.createdAt))\((b.sizeBytes ?? 0) > 0 ? " · \(formatBytes(Double(b.sizeBytes ?? 0)))" : "") · \(Self.triggers[b.trigger] ?? b.trigger)")
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fg)
                if let note = b.statusDetail, !note.isEmpty {
                    Text(note).font(.ui.caption).foregroundStyle(failed ? Theme.danger : Theme.warning).lineLimit(2)
                }
            }
            Spacer(minLength: 6)
            if b.offsiteStatus == "uploaded" {
                Image(systemName: "icloud.and.arrow.up").font(.ui.footnote).foregroundStyle(Theme.success).accessibilityLabel("Off-site")
            } else if b.status == "succeeded" {
                Image(systemName: "icloud.slash").font(.ui.footnote)
                    .foregroundStyle(b.offsiteStatus == "failed" ? Theme.danger : Theme.fgSubtle)
                    .accessibilityLabel(b.offsiteStatus == "failed" ? "Off-site copy failed (retried): \(b.offsiteDetail ?? "")" : "On this server only")
            }
            if canEdit {
                SmallButton(title: "Restore", systemImage: "arrow.uturn.backward") { restoring = b }
                    .disabled(b.status != "succeeded")
                    .opacity(b.status == "succeeded" ? 1 : 0.45)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func load() async {
        config = try? await context.client.get("\(path)/config", query: context.query)
        struct Recovery: Decodable, Sendable { let offsite: Bool? }
        let recovery: Recovery? = try? await context.client.get("\(path)/recovery", query: context.query)
        offsite = recovery?.offsite == true
        await loadBackups()
    }

    private func loadBackups() async {
        do {
            let list: [SvcBackup] = try await context.client.get("\(path)/backups", query: context.query)
            backups = .loaded(list)
            if let since = requested, let done = list.first(where: { $0.kind == "volume" && $0.createdAt >= since.addingTimeInterval(-5)
                && ($0.status == "succeeded" || $0.status == "failed") }) {
                requested = nil
                toast.wrappedValue = done.status == "succeeded"
                    ? Toast(text: "\(volume.name) backed up (\(formatBytes(Double(done.sizeBytes ?? 0))))")
                    : Toast(text: "The backup failed: \(done.statusDetail.flatMap { $0.isEmpty ? nil : $0 } ?? "unknown error")", failed: true)
            }
        } catch {
            if backups.value == nil { backups = .failed(error.localizedDescription) }
        }
    }

    /// Writes the backup settings into the whole configuration at once.
    private func save(_ changes: [String: JSONValue]) async {
        guard var c = config else { return }
        for (k, v) in changes { c["backup.\(k)"] = v }
        saving = true
        defer { saving = false }
        if await svcRun(toast, {
            let _: JSONValue = try await context.client.call("PUT", "\(path)/config", query: context.query, body: c)
        }) {
            config = c
        }
    }

    private func backUp() async {
        if await svcRun(toast, { try await context.client.post("\(path)/backups", query: context.query) }) {
            requested = .now
        }
    }

    private func restore(_ b: SvcBackup) async {
        if await svcRun(toast, success: "Restored. The app started again on the restored files.", {
            try await context.client.post("/backups/\(b.id.uuidString)/restore")
        }) {
            await loadBackups()
        }
    }
}
