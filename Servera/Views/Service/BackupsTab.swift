import SwiftUI

/// The service panel's Backups (BackupsTab.tsx): restore to a point in time where the database has it,
/// its backups with Back Up Now and Restore, the restore drills, and importing another server's data.
/// The list is read every few seconds while a backup runs or its off-site copy uploads.
struct BackupsTab: View {
    /// Changes made elsewhere wake the loop below (the Mac); without, it polls.
    @Environment(LiveChanges.self) private var live: LiveChanges?
    let context: ServiceContext
    @State private var model = DBServiceModel()
    @State private var config: JSONValue?
    @State private var backups: Loadable<[DBBackup]> = .loading
    @State private var recovery: DBRecovery?
    @State private var recoveryFailure: String?
    @State private var requested: (since: Date, kind: String)?
    @State private var announced: Set<UUID> = []
    @State private var creating: String?
    @State private var restoreTarget: DBBackup?
    @State private var restoring: UUID?
    @State private var nonce = 0
    @State private var toast: Toast?

    private var list: [DBBackup] { (backups.value ?? []).filter { $0.kind != "base" } }
    private var latestBase: DBBackup? { backups.value?.first { $0.kind == "base" } }
    private var schedule: String { config?["backup.schedule"].string ?? "" }

    /// The backup asked for, once it is listed with a final status.
    private var finished: DBBackup? {
        guard let requested, let all = backups.value else { return nil }
        return all.first { $0.kind == requested.kind && $0.createdAt >= requested.since.addingTimeInterval(-5) && ($0.status == "succeeded" || $0.status == "failed") }
    }

    private func busy(_ kind: String) -> Bool { creating == kind || (requested?.kind == kind && finished == nil) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KitInset.centered ? 40 : 32) {
                if model.support?.pointInTimeRecovery == true {
                    DBPitrCard(context: context, config: config, recovery: recovery, failure: recoveryFailure, latestBase: latestBase,
                               takingRestorePoint: busy("base"), takeRestorePoint: { Task { await take("base") } },
                               changed: { Task { await loadConfig(); await loadRecovery() } })
                }
                backupsSection
                DBDrillsCard(context: context, intervalDays: config?["backup.drillIntervalDays"].int)
                if model.support?.importFromUrl == true {
                    DBImportSection(context: context) { message, failed in
                        toast = Toast(text: message, failed: failed)
                        nonce += 1
                    }
                }
            }
            #if os(macOS)
            .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 40)
            #else
            .padding(20)
            #endif
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await loadBackups()
            await loadRecovery()
        }
        .confirmationDialog("Restore this backup?", isPresented: Binding(get: { restoreTarget != nil }, set: { if !$0 { restoreTarget = nil } }),
                            titleVisibility: .visible, presenting: restoreTarget) { b in
            Button("Restore Backup", role: .destructive) { Task { await restore(b) } }
        } message: { b in
            Text("\(context.service.name)'s data is replaced with the backup from \(Clock.dateTime(b.createdAt)). A safety backup is taken first.")
        }
        .task(id: context.service.id) {
            await model.load(context)
            await loadConfig()
        }
        .task(id: "\(context.service.id)-\(nonce)") {
            while !Task.isCancelled {
                await loadBackups()
                let all = backups.value ?? []
                let interval: Double? = (requested != nil && finished == nil) || all.contains(where: \.busy) ? 2
                    : all.contains { $0.offsiteStatus == "pending" } ? 5 : nil
                guard let interval else { return }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
        .task(id: "recovery-\(context.service.id)") {
            while !Task.isCancelled {
                await loadRecovery()
                await LiveChanges.wait(live, seconds: 15, project: context.projectID)
            }
        }
        .onChange(of: finished?.id) { announce() }
        .toast($toast)
    }

    @ViewBuilder
    private var backupsSection: some View {
        #if os(macOS)
        macBackupsSection
        #else
        iosBackupsSection
        #endif
    }

    #if os(macOS)
    @State private var hoveredBackup: UUID?

    /// BackupsTab.tsx: the title and the schedule's line beside Back Up Now, then the backups as
    /// plain rows with their dot, age and size, their off-site mark and Restore.
    private var macBackupsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Backups").ds(DS.Text.lead, .semibold, tracking: -0.01).foregroundStyle(DS.fg).accessibilityAddTraits(.isHeader)
                    HStack(spacing: 6) {
                        Text(schedule.isEmpty ? "No schedule" : "\(describeSchedule(schedule).capitalizedFirst) · kept \(config?["backup.retentionDays"].int ?? 14) days")
                        if let recovery {
                            HStack(spacing: 4) {
                                Text("·")
                                DSIcon(recovery.offsite ? .cloud : .cloudOff, size: 14)
                                Text(recovery.offsite ? "Off-site" : "This server only")
                            }
                            .foregroundStyle(recovery.offsite ? DS.fgMuted : DS.warning)
                            .hoverTip("If this server is lost, you can lose \(lossIfServerLost(recovery))")
                        }
                    }
                    .ds(DS.Text.body)
                    .foregroundStyle(DS.fgMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DSButton("Back Up Now", variant: .primary, icon: .archive, loading: busy("logical")) { Task { await take("logical") } }
            }
            switch backups {
            case .loading:
                OldSkeletonRows(rows: 3)
            case .failed(let reason):
                DBErrorBox(message: reason) { nonce += 1 }
            case .loaded:
                if list.isEmpty {
                    Text("No backups yet").ds(DS.Text.body).foregroundStyle(DS.fgMuted).padding(.vertical, 8)
                } else {
                    VStack(spacing: 0) { ForEach(list) { macRow($0) } }.padding(.horizontal, -10)
                }
            }
        }
    }

    private func macRow(_ b: DBBackup) -> some View {
        HStack(spacing: 12) {
            DSStatusDot(tone: b.status == "succeeded" ? .success : b.status == "failed" ? .danger : b.busy ? .warning : .neutral, busy: b.busy)
                .accessibilityLabel(statusLabel(b.status))
            VStack(alignment: .leading, spacing: 0) {
                Text("\(relativeTime(b.createdAt).capitalizedFirst)\(Text(detail(b)).foregroundStyle(DS.fgSubtle))")
                    .ds(DS.Text.body).foregroundStyle(DS.fg)
                    .hoverTip(Clock.dateTime(b.createdAt))
                if b.status == "failed" {
                    Text(b.statusDetail.isEmpty ? "Failed" : b.statusDetail).ds(DS.Text.xs).foregroundStyle(DS.danger).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            offsite(b)
            if b.status == "succeeded" {
                DSButton("Restore", variant: .ghost, size: .sm, loading: restoring == b.id) { restoreTarget = b }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(minHeight: 44)
        .background(hoveredBackup == b.id ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .onHover { hoveredBackup = $0 ? b.id : (hoveredBackup == b.id ? nil : hoveredBackup) }
        .animation(.dsHover, value: hoveredBackup)
        .contextMenu {
            Text(Clock.dateTime(b.createdAt))
            if b.status == "succeeded" {
                Button("Restore…", systemImage: "arrow.counterclockwise") { restoreTarget = b }
            }
        }
    }
    #endif

    private var iosBackupsSection: some View {
        PaneSection(title: "Backups") {
            SmallButton(title: "Back Up Now", systemImage: "archivebox", primary: true, busy: busy("logical")) { Task { await take("logical") } }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text(schedule.isEmpty ? "No schedule" : "\(describeSchedule(schedule).capitalizedFirst) · kept \(config?["backup.retentionDays"].int ?? 14) days")
                    if let recovery {
                        Text("·")
                        Label(recovery.offsite ? "Off-site" : "This server only", systemImage: recovery.offsite ? "cloud" : "icloud.slash")
                            .foregroundStyle(recovery.offsite ? Theme.fgMuted : Theme.warning)
                        DBInfoButton(text: "If this server is lost, you can lose \(lossIfServerLost(recovery))")
                    }
                }
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fgMuted)
                .padding(.top, -6)
                switch backups {
                case .loading:
                    OldSkeletonRows(rows: 3)
                case .failed(let reason):
                    DBErrorBox(message: reason) { nonce += 1 }
                case .loaded:
                    if list.isEmpty {
                        Text("No backups yet").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                    } else {
                        CardList { ForEach(list) { row($0) } }
                    }
                }
            }
        }
    }

    private func row(_ b: DBBackup) -> some View {
        HStack(spacing: 12) {
            StatusDot(tone: tone(b.status), pulsing: b.busy)
                .accessibilityLabel(statusLabel(b.status))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(relativeTime(b.createdAt).capitalizedFirst)\(Text(detail(b)).foregroundStyle(Theme.fgSubtle))")
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fg)
                if b.status == "failed" {
                    Text(b.statusDetail.isEmpty ? "Failed" : b.statusDetail).font(.ui.caption).foregroundStyle(Theme.danger).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            offsite(b)
            if b.status == "succeeded" {
                SmallButton(title: "Restore", busy: restoring == b.id) { restoreTarget = b }
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .contextMenu {
            Text(Clock.dateTime(b.createdAt))
            if b.status == "succeeded" {
                Button("Restore…", systemImage: "arrow.counterclockwise") { restoreTarget = b }
            }
        }
    }

    private func detail(_ b: DBBackup) -> String {
        var s = b.busy ? " · Backing up…" : b.sizeBytes > 0 ? " · \(DBFormat.bytes(b.sizeBytes))" : ""
        if b.trigger != "schedule" {
            let words = ["manual": "manual", "pre-restore": "before a restore", "pre-delete": "before a delete", "pre-import": "before an import"]
            s += " · \(words[b.trigger] ?? b.trigger)"
        }
        return s
    }

    /// Where a backup's copy is: off-site, on its way there, failed to get there, or here only.
    private func offsite(_ b: DBBackup) -> some View {
        let (icon, tone, words): (String, Color, String) = switch b.offsiteStatus {
        case "uploaded": ("cloud", Theme.fgSubtle, "Encrypted copy off-site\(b.offsiteAt.map { ", \(relativeTime($0))" } ?? "")")
        case "pending": ("icloud.and.arrow.up", Theme.fgSubtle, "Uploading the encrypted copy off-site")
        case "failed": ("exclamationmark.icloud", Theme.danger, b.offsiteDetail.isEmpty ? "The off-site upload failed; it is retried." : b.offsiteDetail)
        default: ("icloud.slash", Theme.fgSubtle, "On this server only")
        }
        return DBOffsiteIcon(icon: icon, tone: tone, words: words, pulsing: b.offsiteStatus == "pending")
    }

    private func tone(_ status: String) -> Color {
        switch status {
        case "succeeded": Theme.success
        case "failed": Theme.danger
        case "running": Theme.change
        default: Theme.fgSubtle
        }
    }

    private func statusLabel(_ status: String) -> String {
        ["succeeded": "Succeeded", "failed": "Failed", "running": "Running", "pending": "Pending"][status] ?? status
    }

    private func announce() {
        guard let done = finished, !announced.contains(done.id) else { return }
        announced.insert(done.id)
        let what = done.kind == "base" ? "Restore point" : "Backup"
        toast = done.status == "succeeded" ? Toast(text: "\(what) completed")
            : Toast(text: "\(what) failed: \(done.statusDetail.isEmpty ? "unknown error" : done.statusDetail)", failed: true)
        requested = nil
        Task { await loadRecovery() }
    }

    private func take(_ kind: String) async {
        creating = kind
        defer { creating = nil }
        do {
            try await context.client.post("\(context.dbPath)/\(kind == "base" ? "base-backups" : "backups")", query: context.query)
            requested = (Date(), kind)
            toast = Toast(text: kind == "base" ? "Taking a restore point" : "Backup started")
            nonce += 1
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func restore(_ b: DBBackup) async {
        guard await OwnerCheck.confirm("Restore the backup of \(context.service.name)") else { return }
        restoring = b.id
        defer { restoring = nil }
        do {
            try await context.client.post("/backups/\(b.id.uuidString)/restore")
            toast = Toast(text: "Backup restored")
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
        nonce += 1
    }

    private func loadConfig() async {
        if let c: JSONValue = try? await context.client.get("\(context.dbPath)/config", query: context.query) { config = c }
    }

    private func loadBackups() async {
        do {
            backups = .loaded(try await context.client.get("\(context.dbPath)/backups", query: context.query))
        } catch {
            if dbCancelled(error) { return }
            if backups.value == nil { backups = .failed(error.localizedDescription) }
        }
    }

    private func loadRecovery() async {
        do {
            recovery = try await context.client.get("\(context.dbPath)/recovery", query: context.query)
            recoveryFailure = nil
        } catch {
            if dbCancelled(error) { return }
            recoveryFailure = error.localizedDescription
        }
    }

    /// How much data losing the server can cost, in words (lib/backupSchedule.ts).
    private func lossIfServerLost(_ r: DBRecovery) -> String {
        if !r.offsite { return "everything: the backups are on this server too. An owner can keep copies elsewhere under Settings → Backups." }
        if r.pitr { return "about the last minute of writes (every change leaves the server within a minute)." }
        switch schedule.trimmingCharacters(in: .whitespaces) {
        case "17 * * * *": return "up to an hour of writes."
        case "17 */6 * * *": return "up to 6 hours of writes."
        case "17 3 * * *": return "up to a day of writes."
        case "": return "everything since the last manual backup: no backups are scheduled."
        default: return "the writes since the last scheduled backup."
        }
    }

    /// "every day", "every hour", or the expression itself.
    private func describeSchedule(_ cron: String) -> String {
        let presets = ["17 3 * * *": "every day", "17 */6 * * *": "every 6 hours", "17 * * * *": "every hour"]
        return presets[cron.trimmingCharacters(in: .whitespaces)] ?? "on \(cron)"
    }
}

/// A backup's off-site mark, its words in a popover on a tap.
private struct DBOffsiteIcon: View {
    let icon: String
    let tone: Color
    let words: String
    var pulsing = false
    @State private var shown = false

    var body: some View {
        #if os(macOS)
        // The dashboard's mark (Cloud, CloudUpload, CloudAlert, CloudOff), its words as a tooltip.
        DSIcon(icon == "cloud" ? .cloud : icon == "icloud.and.arrow.up" ? .cloudUpload : icon == "exclamationmark.icloud" ? .cloudExclamationPoint : .cloudOff,
               size: 16)
            .foregroundStyle(tone == Theme.danger ? DS.danger : DS.fgSubtle)
            .opacity(pulsing ? 0.6 : 1)
            .frame(width: 28, height: 28)
            .hoverTip(words)
            .accessibilityLabel(words)
        #else
        iosBody
        #endif
    }

    private var iosBody: some View {
        Button { shown = true } label: {
            Image(systemName: icon)
                .font(.ui.footnote)
                .foregroundStyle(tone)
                .symbolEffect(.pulse, isActive: pulsing)
                .frame(width: 28, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(words)
        .popover(isPresented: $shown) {
            Text(words).font(.ui.footnote).padding(14).presentationCompactAdaptation(.popover)
        }
    }
}

/// Restore drills (DrillsCard.tsx): the latest backup restored into a throwaway database and checked.
private struct DBDrillsCard: View {
    let context: ServiceContext
    let intervalDays: Int?
    @State private var drills: [DBDrill]?
    @State private var failure: String?
    @State private var starting = false
    @State private var nonce = 0
    @State private var toast: Toast?

    var body: some View {
        let last = drills?.first
        let every = intervalDays == -1 ? "Off" : "Every \((intervalDays ?? 0) > 0 ? intervalDays! : 7) days"
        let result = last?.status == "succeeded" ? "Passed" : last?.status == "running" ? "Running" : last != nil ? "Failed" : "No drill yet"
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Restore drills").font(.ui.headline).foregroundStyle(Theme.fg)
                    DBInfoButton(text: "The latest backup is restored into a throwaway database, from the off-site copy when there is one, and checked. A failure is sent to the project’s webhooks.")
                }
                Text("\(Text(result).foregroundStyle(last.map { $0.status != "succeeded" && $0.status != "running" } == true ? Theme.danger : Theme.fgMuted))\(last.map { " \(relativeTime($0.startedAt))" } ?? "") · \(every)")
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fgMuted)
                if last?.status == "failed", let detail = last?.detail, !detail.isEmpty {
                    Text(detail).font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(2)
                }
                if let failure { Text(failure).font(.ui.caption).foregroundStyle(Theme.danger) }
            }
            Spacer(minLength: 8)
            SmallButton(title: "Run Drill", busy: starting) { Task { await run() } }
                .disabled(last?.status == "running")
                .opacity(last?.status == "running" ? 0.4 : 1)
        }
        .task(id: "\(context.service.id)-\(nonce)") {
            while !Task.isCancelled {
                do {
                    drills = try await context.client.get("\(context.dbPath)/backups/drills", query: context.query)
                    failure = nil
                } catch {
                    if dbCancelled(error) { return }
                    failure = error.localizedDescription
                }
                guard drills?.contains(where: { $0.status == "running" }) == true else { return }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .toast($toast)
    }

    private func run() async {
        starting = true
        defer { starting = false }
        do {
            try await context.client.post("\(context.dbPath)/backups/drills", query: context.query)
            toast = Toast(text: "Restore drill started")
            try? await Task.sleep(for: .milliseconds(500))
            nonce += 1
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// Import data from URL (ImportDataSection): a whole database of the same engine copied into this one,
/// after a safety backup. The URL is used once and never stored.
private struct DBImportSection: View {
    let context: ServiceContext
    let done: (String, Bool) -> Void
    @State private var url = ""
    @State private var confirming = false
    @State private var importing = false

    private var source: (placeholder: String, railway: String?) {
        switch context.service.template {
        case "postgres": ("postgresql://user:password@host:port/db", "DATABASE_PUBLIC_URL")
        case "mysql": ("mysql://root:password@host:port", "MYSQL_PUBLIC_URL")
        case "mariadb": ("mysql://root:password@host:port", nil)
        case "mongo": ("mongodb://user:password@host:port", "MONGO_PUBLIC_URL")
        default: ("redis://default:password@host:port", "REDIS_PUBLIC_URL")
        }
    }

    var body: some View {
        let engine = serviceKindLabel(context.item)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Import data from URL").font(.ui.headline).foregroundStyle(Theme.fg)
                    DBInfoButton(text: "Copies a whole \(engine) database into this one. The URL is used once and never stored.\(source.railway.map { " On Railway it is the source database’s \($0)." } ?? "")")
                }
                Text("Replaces this database’s data.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Connection URL").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
                SecureField(source.placeholder, text: $url)
                    .textContentType(.none)
                    .keyboardType(.URL)
                    .dbField()
                    .disabled(importing)
                    .submitLabel(.go)
                    .onSubmit { if !url.trimmingCharacters(in: .whitespaces).isEmpty { confirming = true } }
                    .accessibilityLabel("Connection URL")
            }
            SmallButton(title: "Import Data", busy: importing) { confirming = true }
                .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(url.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
            if importing {
                Text("Importing… keep this panel open.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
            }
        }
        .confirmationDialog("Replace this database's data?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Import and Replace", role: .destructive) { Task { await run() } }
        } message: {
            Text("All current data in \(context.service.name) is replaced with the data from the source database. A safety backup is taken first.")
        }
    }

    private func run() async {
        struct Body: Encodable, Sendable { let sourceUrl: String }
        guard await OwnerCheck.confirm("Replace the data of \(context.service.name)") else { return }
        importing = true
        defer { importing = false }
        do {
            try await context.client.send("POST", "\(context.dbPath)/import-data", query: context.query,
                                          body: Body(sourceUrl: url.trimmingCharacters(in: .whitespaces)))
            url = ""
            done("Data imported", false)
        } catch {
            done("Import failed: \(error.localizedDescription)", true)
        }
    }
}
