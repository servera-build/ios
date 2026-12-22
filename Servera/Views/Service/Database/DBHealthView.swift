import SwiftUI

/// Health (HealthView.tsx): what the numbers mean first, in words, each with its fix; then the numbers.
/// A healthy database says so and stays quiet. It reads again every 30 seconds.
struct DBHealthView: View {
    let context: ServiceContext
    let engine: String
    let canEdit: Bool
    @State private var health: DBHealth?
    @State private var failure: String?
    @State private var fetching = false
    @State private var busy: String?
    @State private var toast: Toast?

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 8)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let failure, health == nil {
                    DBErrorBox(message: failure) { Task { await load() } }
                } else if let health {
                    findings(health.findings)
                    switch health {
                    case .postgres(let h): DBPGDetails(h: h, canEdit: canEdit, columns: columns) { table in act("vacuum", table: table) }
                    case .redis(let h): DBRedisDetails(h: h, columns: columns)
                    case .engine(let h): DBEngineDetails(h: h, columns: columns)
                    }
                } else {
                    OldSkeletonRows(rows: 8)
                }
            }
            .padding(16)
        }
        .refreshable { await load() }
        .task(id: context.service.id) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .toast($toast)
    }

    private func findings(_ items: [DBFinding]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Findings").font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                Spacer()
                DBIconButton(systemImage: "arrow.clockwise", label: "Check again", spinning: fetching) { Task { await load() } }
            }
            .padding(.leading, 4)
            if items.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                    Text("Nothing needs attention.").font(.ui.subheadline).foregroundStyle(Theme.fg)
                    Spacer()
                }
                .padding(16)
                .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.panel))
            } else {
                CardList {
                    ForEach(items, id: \.self) { f in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: icon(f.level))
                                .foregroundStyle(tone(f.level))
                                .padding(.top, 1)
                                .accessibilityLabel(f.level)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.title).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                                if let detail = f.detail, !detail.isEmpty {
                                    Text(detail).font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(3)
                                }
                            }
                            Spacer(minLength: 4)
                            if let action = f.action, canEdit, engine != "redis" {
                                SmallButton(title: label(action), busy: busy == action) { act(action) }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                    }
                }
            }
        }
    }

    private func icon(_ level: String) -> String {
        switch level {
        case "critical": "exclamationmark.circle.fill"
        case "warning": "exclamationmark.triangle.fill"
        case "good": "checkmark.circle.fill"
        default: "info.circle"
        }
    }

    private func tone(_ level: String) -> Color {
        switch level {
        case "critical": Theme.danger
        case "warning": Theme.warning
        case "good": Theme.success
        default: Theme.fgMuted
        }
    }

    private func label(_ action: String) -> String {
        if action == "vacuum" { return "Vacuum" }
        if action == "enable-statements" { return "Turn On" }
        if action.hasPrefix("cancel:") { return "Cancel Query" }
        return action
    }

    private func act(_ action: String, table: String? = nil) {
        struct Body: Encodable, Sendable { let action: String; let table: String? }
        Task {
            busy = action
            defer { busy = nil }
            do {
                let r: DBActionResult = try await context.client.call("POST", "\(context.dbPath)/database/actions", query: context.query,
                                                                      body: Body(action: action, table: table))
                toast = Toast(text: r.message)
                if r.pendingDeploy { await context.reload() }
                await load()
            } catch {
                toast = Toast(text: error.localizedDescription, failed: true)
            }
        }
    }

    private func load() async {
        fetching = true
        defer { fetching = false }
        do {
            health = try await context.client.get("\(context.dbPath)/database/health", query: context.query)
            failure = nil
        } catch {
            if dbCancelled(error) { return }
            failure = error.localizedDescription
        }
    }
}

/// A list's "Show all" foot.
private struct DBShowAll: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Show all \(count)").font(.ui.footnote).foregroundStyle(Theme.fgMuted)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .padding(.horizontal, 16)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct DBPGDetails: View {
    let h: DBPGHealth
    let canEdit: Bool
    let columns: [GridItem]
    let vacuum: (String) -> Void
    @State private var allTables = false

    var body: some View {
        let reads = h.cache.hit + h.cache.read
        let hit: Double? = reads > 0 ? Double(h.cache.hit) / Double(reads) * 100 : nil
        let started = DBFormat.date(h.startedAt)
        VStack(alignment: .leading, spacing: 28) {
            LazyVGrid(columns: columns, spacing: 8) {
                DBTile(label: "Version", value: "PostgreSQL \(h.version.split(separator: " ").first.map(String.init) ?? h.version)",
                       sub: started.map { "running \(relativeTime($0).replacingOccurrences(of: " ago", with: ""))" })
                DBTile(label: "Size", value: DBFormat.bytes(h.databaseBytes), sub: h.database)
                DBTile(label: "Connections", value: "\(h.connections.total) / \(h.maxConnections)",
                       sub: "\(h.connections.active) active · \(h.connections.idle) idle")
                DBTile(label: "Reads from memory", value: hit.map { String(format: "%.1f%%", $0) } ?? "—", sub: "\(DBFormat.compact(reads)) reads",
                       tone: (hit ?? 100) < 99 && reads > 100_000 ? Theme.warning : Theme.fg)
                DBTile(label: "Transactions", value: DBFormat.compact(h.cache.commits), sub: "\(DBFormat.compact(h.cache.rollbacks)) rolled back")
            }

            if let statements = h.statements, !statements.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    DBSectionTitle("Slowest queries", aside: "by total time")
                    CardList {
                        ForEach(Array(statements.enumerated()), id: \.offset) { _, s in
                            HStack(alignment: .top, spacing: 12) {
                                Text(s.query).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg).lineLimit(2)
                                Spacer(minLength: 4)
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("\(String(format: s.meanMs < 10 ? "%.2f" : "%.0f", s.meanMs)) ms avg").font(.ui.caption.weight(.medium)).foregroundStyle(Theme.fg)
                                    Text("\(DBFormat.compact(s.calls)) calls · \(String(format: "%.1f", s.totalMs / 1000)) s").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                                }
                                .monospacedDigit()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                DBSectionTitle("Tables", aside: "\(h.tables.count) · largest first")
                CardList {
                    ForEach(Array((allTables ? h.tables : Array(h.tables.prefix(8))).enumerated()), id: \.offset) { _, t in table(t) }
                    if h.tables.count > 8, !allTables { DBShowAll(count: h.tables.count) { allTables = true } }
                }
            }

            if let unused = h.unusedIndexes, !unused.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    DBSectionTitle("Indexes never used", aside: DBFormat.bytes(unused.reduce(0) { $0 + $1.bytes }))
                    CardList {
                        ForEach(Array(unused.prefix(12).enumerated()), id: \.offset) { _, i in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(i.name).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg).lineLimit(1)
                                    Text("on \(i.table) · \(DBFormat.bytes(i.bytes))").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                                }
                                Spacer(minLength: 4)
                                DBCopyButton(value: "drop index concurrently \(i.schema == "public" ? "" : "\"\(i.schema)\".")\"\(i.name)\";",
                                             label: "Copy the DROP statement")
                            }
                            .padding(.leading, 16)
                            .padding(.trailing, 8)
                            .padding(.vertical, 8)
                        }
                    }
                    Text("Counted since the statistics were last reset. Copy a DROP statement and run it in Query once you are sure.")
                        .font(.ui.caption)
                        .foregroundStyle(Theme.fgMuted)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    private func table(_ t: DBPGHealth.Table) -> some View {
        let bloated = t.dead > 1000 && t.dead * 5 > t.rows
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(t.schema != "public" ? Text("\(t.schema).").foregroundStyle(Theme.fgSubtle) : Text(""))\(t.name)")
                    .font(.ui.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                Text("\(DBFormat.compact(t.rows)) rows · \(DBFormat.bytes(t.dataBytes)) data · \(DBFormat.bytes(t.indexBytes)) indexes")
                    .font(.ui.caption.monospacedDigit())
                    .foregroundStyle(Theme.fgMuted)
                Text("\(Text("\(DBFormat.compact(t.dead)) dead rows").foregroundStyle(bloated ? Theme.warning : Theme.fgMuted)) · vacuumed \(DBFormat.date(t.lastVacuum).map { relativeTime($0) } ?? "never")")
                    .font(.ui.caption.monospacedDigit())
                    .foregroundStyle(Theme.fgMuted)
            }
            Spacer(minLength: 4)
            if canEdit, bloated {
                SmallButton(title: "Vacuum") { vacuum("\(t.schema).\(t.name)") }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct DBRedisDetails: View {
    let h: DBRedisHealth
    let columns: [GridItem]

    private func n(_ section: String, _ key: String) -> Double { Double(h.info[section]?[key] ?? "") ?? 0 }

    private struct Space: Hashable { let db: String; let keys: Int64; let expires: Int64 }
    private struct Command: Hashable { let name: String; let calls: Int64; let usec: Double }

    private func fields(_ v: String) -> [String: String] {
        Dictionary(v.split(separator: ",").compactMap { part -> (String, String)? in
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            return kv.count == 2 ? (kv[0], kv[1]) : nil
        }, uniquingKeysWith: { $1 })
    }

    var body: some View {
        let info = h.info
        let hits = n("stats", "keyspace_hits")
        let misses = n("stats", "keyspace_misses")
        let maxmem = n("memory", "maxmemory")
        let spaces = (info["keyspace"] ?? [:]).sorted { $0.key < $1.key }.map { db, v in
            let f = fields(v)
            return Space(db: db, keys: Int64(f["keys"] ?? "") ?? 0, expires: Int64(f["expires"] ?? "") ?? 0)
        }
        let commands = (info["commandstats"] ?? [:]).map { k, v in
            let f = fields(v)
            return Command(name: k.replacingOccurrences(of: "cmdstat_", with: "").uppercased(), calls: Int64(f["calls"] ?? "") ?? 0,
                           usec: Double(f["usec_per_call"] ?? "") ?? 0)
        }
        .sorted { $0.calls > $1.calls }
        .prefix(8)
        let lastSave = n("persistence", "rdb_last_save_time")
        let server = info["server"]
        VStack(alignment: .leading, spacing: 28) {
            LazyVGrid(columns: columns, spacing: 8) {
                DBTile(label: "Version", value: "\(server?["server_name"] == "valkey" ? "Valkey" : "Redis") \(server?["valkey_version"] ?? server?["redis_version"] ?? "")",
                       sub: "running \(formatDuration(n("server", "uptime_in_seconds")))")
                DBTile(label: "Memory", value: info["memory"]?["used_memory_human"] ?? "—",
                       sub: maxmem > 0 ? "of \(info["memory"]?["maxmemory_human"] ?? "") · \(info["memory"]?["maxmemory_policy"] ?? "")"
                           : "no limit · \(info["memory"]?["maxmemory_policy"] ?? "")")
                DBTile(label: "Keys", value: DBFormat.count(spaces.reduce(0) { $0 + $1.keys }),
                       sub: "\(DBFormat.count(spaces.reduce(0) { $0 + $1.expires })) expire")
                DBTile(label: "Key reads found", value: hits + misses > 0 ? String(format: "%.1f%%", hits / (hits + misses) * 100) : "—",
                       sub: "\(DBFormat.compact(Int64(hits))) hits · \(DBFormat.compact(Int64(misses))) misses")
                DBTile(label: "Clients", value: DBFormat.count(Int64(n("clients", "connected_clients"))),
                       sub: "\(info["stats"]?["instantaneous_ops_per_sec"] ?? "0") ops/s now")
            }
            VStack(alignment: .leading, spacing: 10) {
                DBSectionTitle("Persistence")
                CardList {
                    FormRow(label: "Last snapshot") {
                        Text("\(lastSave > 0 ? relativeTime(Date(timeIntervalSince1970: lastSave)) : "Never") · \(info["persistence"]?["rdb_last_bgsave_status"] ?? "")")
                            .font(.ui.subheadline)
                            .foregroundStyle(info["persistence"]?["rdb_last_bgsave_status"] == "ok" ? Theme.fgMuted : Theme.danger)
                    }
                    FormRow(label: "Append-only file") {
                        Text(info["persistence"]?["aof_enabled"] == "1" ? "On: every write is kept" : "Off: up to the last snapshot is kept")
                            .font(.ui.subheadline)
                            .foregroundStyle(Theme.fgMuted)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            if !commands.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    DBSectionTitle("Commands", aside: "most called since the start")
                    CardList {
                        ForEach(Array(commands), id: \.self) { c in
                            HStack(spacing: 12) {
                                Text(c.name).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg)
                                Spacer()
                                Text(DBFormat.compact(c.calls)).font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fg).frame(width: 80, alignment: .trailing)
                                Text(String(format: "%.1f µs", c.usec)).font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fgMuted).frame(width: 80, alignment: .trailing)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                        }
                    }
                }
            }
            if !spaces.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    DBSectionTitle("Databases")
                    CardList {
                        ForEach(spaces, id: \.self) { s in
                            HStack(spacing: 12) {
                                Text(s.db).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg)
                                Spacer()
                                Text("\(DBFormat.count(s.keys)) keys").font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fg)
                                Text("\(DBFormat.count(s.expires)) expire").font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fgMuted)
                                    .frame(minWidth: 90, alignment: .trailing)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                        }
                    }
                }
            }
        }
    }
}

/// MySQL, MariaDB and MongoDB: the server's numbers, then its largest tables or collections.
private struct DBEngineDetails: View {
    let h: DBEngineHealth
    let columns: [GridItem]
    @State private var all = false

    var body: some View {
        let mongo = h.engine == "mongo"
        let product = mongo ? "MongoDB" : h.version.range(of: "mariadb", options: .caseInsensitive) != nil ? "MariaDB" : "MySQL"
        let full = h.connections.max > 0 && Double(h.connections.current) / Double(h.connections.max) >= 0.8
        VStack(alignment: .leading, spacing: 28) {
            LazyVGrid(columns: columns, spacing: 8) {
                DBTile(label: "Version", value: "\(product) \(h.version.split(separator: "-").first.map(String.init) ?? h.version)",
                       sub: h.uptimeSeconds > 0 ? "running \(formatDuration(Double(h.uptimeSeconds)))" : nil)
                DBTile(label: "Size", value: DBFormat.bytes(h.sizeBytes), sub: mongo ? "on disk, every database" : "data and indexes")
                DBTile(label: "Connections", value: DBFormat.count(h.connections.current),
                       sub: h.connections.max > 0 ? "open, of \(DBFormat.count(h.connections.max)) allowed" : "open",
                       tone: full ? Theme.warning : Theme.fg)
                ForEach(h.numbers, id: \.label) { n in
                    DBTile(label: n.label, value: n.value.isEmpty ? "—" : n.value, sub: n.hint)
                }
            }
            if !h.objects.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    DBSectionTitle(mongo ? "Collections" : "Tables", aside: "\(h.objects.count) · largest first")
                    CardList {
                        ForEach(Array((all ? h.objects : Array(h.objects.prefix(8))).enumerated()), id: \.offset) { _, o in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text("\(Text("\(o.schema).").foregroundStyle(Theme.fgSubtle))\(o.name)")
                                        .font(.ui.subheadline.weight(.medium))
                                        .foregroundStyle(Theme.fg)
                                        .lineLimit(1)
                                    if !mongo, !o.hasPk { Text("no primary key").font(.ui.caption2).foregroundStyle(Theme.fgSubtle) }
                                }
                                Text("\(mongo ? "" : "~")\(DBFormat.compact(o.rows)) \(mongo ? "documents" : "rows") · \(DBFormat.bytes(o.bytes)) · \(DBFormat.bytes(o.indexBytes)) indexes")
                                    .font(.ui.caption.monospacedDigit())
                                    .foregroundStyle(Theme.fgMuted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                        if h.objects.count > 8, !all { DBShowAll(count: h.objects.count) { all = true } }
                    }
                }
            }
        }
    }
}
