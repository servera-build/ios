import SwiftUI

/// Restore to a point in time (PitrCard.tsx, ADR 0047): the latest restore point (a Postgres base
/// backup, a MySQL or MariaDB dump with its log position) before the chosen moment, with the WAL or
/// binary log replayed up to it, into a NEW service. The database itself is never touched. Turning it
/// on or off, and its window, are written into the service's configuration as it is, so nothing else
/// in it changes.
struct DBPitrCard: View {
    let context: ServiceContext
    let config: JSONValue?
    let recovery: DBRecovery?
    let failure: String?
    let latestBase: DBBackup?
    let takingRestorePoint: Bool
    let takeRestorePoint: () -> Void
    let changed: () -> Void
    @State private var target = Date()
    @State private var confirming = false
    @State private var restoring = false
    @State private var saving = false
    @State private var confirmOff = false
    @State private var enabling = false
    @State private var toast: Toast?

    private static let windows = [1, 3, 7, 14, 30]
    private var mysql: Bool { ["mysql", "mariadb"].contains(context.service.template ?? "") }

    var body: some View {
        Group {
            if let failure, recovery == nil {
                DBErrorBox(message: failure)
            } else if let r = recovery {
                card(r)
            } else {
                SkeletonBlock(radius: Theme.card).frame(height: 96)
            }
        }
        .confirmationDialog("Restore to a new database?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Restore") { Task { await restore() } }
        } message: {
            Text("A new database with \(context.service.name)'s data as of \(Clock.dateTime(target)).")
        }
        .confirmationDialog("Turn off point-in-time recovery?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Turn Off", role: .destructive) {
                Task { await save(pitrChanged: true) { $0["backup.pitr"] = .bool(false) } }
            }
        } message: {
            let size = recovery?.walShipping?.archiveBytes
            Text("\(context.service.name) restarts with its next deploy and its archive\(size.map { " (\(DBFormat.bytes($0)))" } ?? "") is deleted. Daily backups go on.")
        }
        .toast($toast)
    }

    @ViewBuilder
    private func card(_ r: DBRecovery) -> some View {
        #if os(macOS)
        macCard(r)
        #else
        iosCard(r)
        #endif
    }

    #if os(macOS)
    /// PitrCard.tsx: the title, what can be restored and the action beside it; the moment and
    /// Restore to New Database on one line; the facts under them.
    private func macCard(_ r: DBRecovery) -> some View {
        let earliest = r.earliest
        let off = !mysql && r.pitrSetting == false
        let restorable = r.pitr && !off && earliest != nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Restore to a point in time").ds(DS.Text.lead, .semibold, tracking: -0.01).foregroundStyle(DS.fg)
                            .accessibilityAddTraits(.isHeader)
                        DSInfoTip("The data as it was at the second you choose, in a new database next to this one. \(context.service.name) keeps running unchanged.")
                    }
                    summary(r, off: off).ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                macAction(r, off: off)
            }
            if restorable, let earliest {
                let upper = max(earliest, Date())
                HStack(alignment: .top, spacing: 8) {
                    HStack(spacing: 8) {
                        DSIcon(.calendarClock, size: 16).foregroundStyle(DS.fgSubtle)
                        MacDateTimeField(selection: $target, range: earliest...upper, plain: true)
                            .disabled(restoring)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Menu {
                            ForEach([("5 minutes ago", 300.0), ("1 hour ago", 3600.0), ("1 day ago", 86_400.0)], id: \.0) { label, seconds in
                                if Date().addingTimeInterval(-seconds) >= earliest {
                                    Button(label) { target = Date().addingTimeInterval(-seconds) }
                                }
                            }
                            Button("Now") { target = Date() }
                        } label: {
                            DSIcon(.rotateCcwClock, size: 16).foregroundStyle(DS.fgMuted)
                        }
                        .menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("Moments")
                        .help("Moments")
                    }
                    .padding(.horizontal, 12)
                    .frame(height: DS.Control.field)
                    .dsFieldChrome(focused: false)
                    DSButton("Restore to New Database", variant: .primary, loading: restoring) {
                        target = min(max(target, earliest), Date())
                        confirming = true
                    }
                    .fixedSize()
                }
                .onAppear { target = min(max(target, earliest), Date()) }
            }
            if restoring {
                Text("Restoring… this can take a few minutes; keep this panel open.").ds(DS.Text.xs).foregroundStyle(DS.fgMuted)
            }
            if r.pitr, !off {
                if mysql { mysqlFacts(r) } else { pgFacts(r) }
            }
        }
    }

    @ViewBuilder
    private func macAction(_ r: DBRecovery, off: Bool) -> some View {
        if off {
            DSButton("Turn On", variant: .outline, size: .sm, loading: saving) {
                Task { await save(pitrChanged: true) { $0["backup.pitr"] = .null } }
            }
        } else if !mysql, r.pitr, r.earliest == nil {
            DSButton("Take One Now", variant: .outline, size: .sm, loading: takingRestorePoint, action: takeRestorePoint)
        } else if !mysql, r.pitr {
            DSButton("Turn Off", variant: .ghost, size: .sm) { confirmOff = true }
        }
    }
    #endif

    private func iosCard(_ r: DBRecovery) -> some View {
        let earliest = r.earliest
        let off = !mysql && r.pitrSetting == false
        let restorable = r.pitr && !off && earliest != nil
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Restore to a point in time").font(.ui.headline).foregroundStyle(Theme.fg)
                        DBInfoButton(text: "The data as it was at the second you choose, in a new database next to this one. \(context.service.name) keeps running unchanged.")
                    }
                    summary(r, off: off)
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                }
                Spacer(minLength: 8)
                action(r, off: off)
            }
            if restorable, let earliest {
                let upper = max(earliest, Date())
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        #if os(macOS)
                        // The Mac's field steps through each part, seconds included, and keeps to the window.
                        MacDateTimeField(selection: $target, range: earliest...upper)
                            .fixedSize()
                            .disabled(restoring)
                        #else
                        DatePicker("Point in time", selection: $target, in: earliest...upper)
                            .labelsHidden()
                            .datePickerStyle(.compact)
                            .disabled(restoring)
                        #endif
                        Menu {
                            ForEach([("5 minutes ago", 300.0), ("1 hour ago", 3600.0), ("1 day ago", 86_400.0)], id: \.0) { label, seconds in
                                if Date().addingTimeInterval(-seconds) >= earliest {
                                    Button(label) { target = Date().addingTimeInterval(-seconds) }
                                }
                            }
                            Button("Now") { target = Date() }
                        } label: {
                            Image(systemName: "clock.arrow.circlepath").font(.ui.subheadline).foregroundStyle(Theme.fgMuted).frame(width: 34, height: 34)
                        }
                        .accessibilityLabel("Moments")
                    }
                    SmallButton(title: "Restore to New Database", busy: restoring) {
                        target = min(max(target, earliest), Date())
                        confirming = true
                    }
                }
                .onAppear { target = min(max(target, earliest), Date()) }
            }
            if restoring {
                Text("Restoring… this can take a few minutes; keep this panel open.").font(.ui.caption).foregroundStyle(Theme.fgMuted)
            }
            if r.pitr, !off {
                if mysql { mysqlFacts(r) } else { pgFacts(r) }
            }
        }
    }

    @ViewBuilder
    private func summary(_ r: DBRecovery, off: Bool) -> some View {
        if off {
            Text(r.archiving == true ? "Turns off with the next deploy" : "Off · daily backups only")
        } else if mysql, !r.pitr {
            mysqlLogState(r)
        } else if !r.pitr {
            HStack(spacing: 6) {
                Text("Not available for this database")
                DBInfoButton(text: "It was created before WAL archiving existed. Create a new PostgreSQL service and import the data into it (Import data from URL, below) to have it.")
            }
        } else if let earliest = r.earliest {
            Text("Any second from \(Clock.dateTime(earliest)) to now")
        } else {
            Text("Starts with the first restore point")
        }
    }

    @ViewBuilder
    private func action(_ r: DBRecovery, off: Bool) -> some View {
        if off {
            SmallButton(title: "Turn On", busy: saving) {
                Task { await save(pitrChanged: true) { $0["backup.pitr"] = .null } }
            }
        } else if !mysql, r.pitr, r.earliest == nil {
            SmallButton(title: "Take One Now", busy: takingRestorePoint, action: takeRestorePoint)
        } else if !mysql, r.pitr {
            Button("Turn Off") { confirmOff = true }
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(Theme.fgMuted)
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
        }
    }

    /// MySQL and MariaDB before recovery is ready: the binary log's state, and turning it on for MariaDB.
    @ViewBuilder
    private func mysqlLogState(_ r: DBRecovery) -> some View {
        let staged = context.service.template == "mariadb" && (config?["deploy.startCommand"].string ?? "").contains("--log-bin")
        if context.service.template == "mariadb", r.binlog?.enabled != true {
            if staged {
                Text("Turns on with the next deploy")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Needs the binary log, which restarts the database")
                    SmallButton(title: "Turn On", primary: false, busy: enabling) { Task { await enableBinlog() } }
                }
            }
        } else if let error = r.binlog?.error, !error.isEmpty {
            Text("The binary log could not be copied: \(error)").foregroundStyle(Theme.danger)
        } else {
            Text("Starts with the first copy of the binary log")
        }
    }

    /// One quiet line of facts: the window, the archive's size, the restore points, off-site shipping.
    private func pgFacts(_ r: DBRecovery) -> some View {
        let days = r.pitrDays ?? 7
        return DBFactsFlow {
            Menu {
                Picker("Recovery window", selection: Binding(get: { days }, set: { d in
                    Task { await save(pitrChanged: false) { $0["backup.pitrDays"] = d == 7 ? .null : .number(Double(d)) } }
                })) {
                    ForEach(Self.windows, id: \.self) { d in Text(d == 1 ? "Last day" : "Last \(d) days").tag(d) }
                }
            } label: {
                #if os(macOS)
                HStack(spacing: 4) {
                    Text(days == 1 ? "Last day" : "Last \(days) days").foregroundStyle(DS.fg)
                    DSIcon(.chevronDown, size: 12).foregroundStyle(DS.fgMuted)
                }
                #else
                HStack(spacing: 3) {
                    Text(days == 1 ? "Last day" : "Last \(days) days").foregroundStyle(Theme.fg)
                    Image(systemName: "chevron.up.chevron.down").font(.ui.caption2).foregroundStyle(Theme.fgSubtle)
                }
                #endif
            }
            #if os(macOS)
            .menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            #endif
            .disabled(saving)
            .accessibilityLabel("Recovery window")
            if let size = r.walShipping?.archiveBytes { Text("· \(DBFormat.bytes(size)) archived") }
            if let base = latestBase {
                if base.status == "failed" {
                    DBTipText(text: "· Last restore point failed", tip: base.statusDetail.isEmpty ? "The restore point failed" : base.statusDetail, tone: Theme.danger)
                } else {
                    Text("· Restore point \(relativeTime(base.createdAt))")
                }
            }
            if r.offsite {
                if let error = r.walShipping?.lastError, !error.isEmpty {
                    DBTipText(text: "· Off-site shipping failing", tip: error, tone: Theme.danger)
                } else if let shipped = r.walShipping?.lastShippedAt {
                    Text("· Shipped off-site \(relativeTime(shipped))")
                }
            }
            if r.archiving == false { Text("· Turns on with the next deploy") }
        }
    }

    private func mysqlFacts(_ r: DBRecovery) -> some View {
        DBFactsFlow {
            Text(r.binlog?.shippedAt.map { "Binary log copied \(relativeTime($0))" } ?? "Binary log not copied yet")
            if r.offsite { Text("· also off-site") }
            if let error = r.binlog?.error, !error.isEmpty { DBTipText(text: "· Copying failing", tip: error, tone: Theme.danger) }
        }
    }

    private func save(pitrChanged: Bool, _ edit: (inout JSONValue) -> Void) async {
        guard var c = config else { return }
        edit(&c)
        saving = true
        defer { saving = false }
        do {
            try await context.client.send("PUT", "\(context.dbPath)/config", query: context.query, body: c)
            confirmOff = false
            // On and off restart the database with its next deploy; the window applies within minutes.
            if pitrChanged { await context.reload() }
            changed()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func restore() async {
        struct Body: Encodable, Sendable { let targetTime: String }
        struct Created: Decodable, Sendable { let id: UUID; let name: String }
        guard await OwnerCheck.confirm("Restore \(context.service.name) to a new database") else { return }
        restoring = true
        defer { restoring = false }
        do {
            let created: Created = try await context.client.call("POST", "\(context.dbPath)/pitr", query: context.query,
                                                                 body: Body(targetTime: ISO8601DateFormatter.withFraction.string(from: target)))
            toast = Toast(text: "\(created.name) created. \(context.service.name) was not changed.")
            // The new database opens, as the dashboard opens it.
            context.select(created.id)
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func enableBinlog() async {
        struct Body: Encodable, Sendable { let action: String }
        enabling = true
        defer { enabling = false }
        do {
            let r: DBActionResult = try await context.client.call("POST", "\(context.dbPath)/database/actions", query: context.query,
                                                                  body: Body(action: "enable-binlog"))
            toast = Toast(text: r.message)
            await context.reload()
            changed()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// Short facts in a row that wraps, as the dashboard's dotted fact lines.
private struct DBFactsFlow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        DBWrap(spacing: 6, lineSpacing: 4) { content }
            #if os(macOS)
            .ds(DS.Text.xs)
            .foregroundStyle(DS.fgMuted)
            #else
            .font(.ui.caption)
            .foregroundStyle(Theme.fgMuted)
            #endif
    }
}

/// A fact whose reason opens in a popover on a tap.
private struct DBTipText: View {
    let text: String
    let tip: String
    var tone: Color = Theme.fgMuted
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: { Text(text).foregroundStyle(tone) }
            .buttonStyle(.plain)
            .popover(isPresented: $shown) {
                Text(tip).font(.ui.footnote).padding(14).frame(idealWidth: 280).presentationCompactAdaptation(.popover)
            }
    }
}

/// Lays its children out left to right, starting a new line when one does not fit.
struct DBWrap: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += line + lineSpacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += line + lineSpacing
                x = bounds.minX
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}
