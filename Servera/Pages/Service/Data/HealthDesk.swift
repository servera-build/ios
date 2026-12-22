import SwiftUI

/// The health of a database, read again while its page shows, and the lists that open out of it.
@MainActor
@Observable
final class HealthDesk {
    @ObservationIgnored let desk: DataDesk
    private(set) var health: DBHealth?
    private(set) var failure: String?
    private(set) var busy = false
    var sort: [String: DataSort] = [:]
    var reading: Int?
    @ObservationIgnored let handle = GridHandle()

    init(_ desk: DataDesk) { self.desk = desk }

    func load(asked: Bool = false) async {
        if asked { busy = true }
        defer { busy = false }
        do {
            health = try await desk.get("database/health")
            failure = nil
        } catch where dbCancelled(error) {} catch { failure = error.localizedDescription }
    }

    func act(_ action: String, table: String? = nil) async throws -> DBActionResult {
        struct Body: Encodable { let action: String; let table: String? }
        let data = try await desk.raw("POST", "database/actions", body: JSONEncoder().encode(Body(action: action, table: table)))
        await load()
        return try JSONDecoder().decode(DBActionResult.self, from: data)
    }
}

/// One line of the numbers.
struct HealthFact: Identifiable {
    let name: String
    var value: String?
    /// What the number means, for whoever points at it.
    var hint: String?
    var opens: DataPlace.List?
    var id: String { name }
}

/// Tables, queries or commands with all their numbers.
struct HealthTable {
    enum By { case text(String), number(Double) }
    struct Line { let id: String; let cells: [String]; let by: [By] }
    let columns: [GridColumn]
    /// The order it opens in.
    let sort: DataSort
    let rows: [Line]

    init(_ columns: [(name: String, number: Bool)], sort: String, rows: [(String, [(String, By)])]) {
        self.rows = rows.map { Line(id: $0.0, cells: $0.1.map(\.0), by: $0.1.map(\.1)) }
        self.sort = DataSort(column: sort, desc: true)
        let lines = self.rows
        self.columns = columns.enumerated().map { i, c in GridColumn(name: c.name, kind: c.number ? .number : .text, longest: lines.reduce(4) { max($0, $1.cells[i].count) }) }
    }

    /// The rows by one of their columns; equal ones keep their order.
    func ordered(_ sort: DataSort) -> [Line] {
        guard let i = columns.firstIndex(where: { $0.name == sort.column }) else { return rows }
        return rows.enumerated().sorted { a, b in
            let less: Bool, more: Bool
            switch (a.element.by[i], b.element.by[i]) {
            case (.number(let x), .number(let y)): (less, more) = (x < y, x > y)
            case (.text(let x), .text(let y)): (less, more) = (x.localizedStandardCompare(y) == .orderedAscending, x.localizedStandardCompare(y) == .orderedDescending)
            default: (less, more) = (false, false)
            }
            return less == more ? a.offset < b.offset : sort.desc ? more : less
        }.map(\.element)
    }
}

extension DBHealth {
    /// What a person should see to, the worst first. What is well needs no word.
    var toSee: [DBFinding] {
        let weight = ["critical": 0, "warning": 1, "info": 2]
        return findings.enumerated().filter { $0.element.level != "good" }.sorted { (weight[$0.element.level] ?? 2, $0.offset) < (weight[$1.element.level] ?? 2, $1.offset) }.map(\.element)
    }

    private static func share(_ part: Int64, _ whole: Int64) -> String { Format.percent(Double(part) / Double(whole) * 100) }
    private static func total(_ ms: Double) -> String { ms < 1000 ? Format.latency(ms) : Format.duration(ms / 1000) }
    private static func bytes(_ n: Int64) -> String { Format.bytes(Double(n)) }
    private static func count(_ n: Int64) -> String { Format.count(Int(n)) }

    var facts: [HealthFact] {
        switch self {
        case .postgres(let h):
            var facts: [HealthFact] = h.statements?.isEmpty == false ? [HealthFact(name: "Slowest queries", opens: .queries)] : []
            facts.append(HealthFact(name: "Tables", value: "\(h.tables.count) · \(Self.bytes(h.databaseBytes))", opens: h.tables.isEmpty ? nil : .tables))
            facts.append(HealthFact(name: "Connections", value: "\(h.connections.total) of \(Format.count(h.maxConnections))", hint: "\(h.connections.active) active, \(h.connections.idle) idle"))
            // What is not in memory: close to the end a share of 99.x % would only say "100%".
            let reads = h.cache.hit + h.cache.read, ends = h.cache.commits + h.cache.rollbacks
            if reads > 0 { facts.append(HealthFact(name: "Read from disk", value: Self.share(h.cache.read, reads), hint: "Of \(Format.short(Double(reads))) reads since the statistics were reset, the others came from memory")) }
            if h.cache.rollbacks > 0 { facts.append(HealthFact(name: "Rolled back", value: Self.share(h.cache.rollbacks, ends), hint: "Of \(Format.short(Double(ends))) transactions since the statistics were reset")) }
            return facts
        case .engine(let h):
            let mongo = h.engine == "mongo"
            return [
                HealthFact(name: mongo ? "Collections" : "Tables", value: "\(h.objects.count) · \(Self.bytes(h.sizeBytes))", opens: h.objects.isEmpty ? nil : .tables),
                // MongoDB allows as many as the system does, which says nothing.
                HealthFact(name: "Connections", value: h.connections.max > 0 && !mongo ? "\(Self.count(h.connections.current)) of \(Self.count(h.connections.max))" : Self.count(h.connections.current)),
            ] + h.numbers.map { HealthFact(name: $0.label, value: $0.value, hint: $0.hint?.sentence) }
        case .redis(let h): return Self.redis(h.info)
        }
    }

    /// A line of INFO that holds several numbers: "keys=954,expires=804".
    private static func numbers(_ line: String) -> [String: Double] {
        line.split(separator: ",").reduce(into: [:]) { all, part in
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { all[String(pair[0])] = Double(pair[1]) }
        }
    }

    private static func redis(_ info: [String: [String: String]]) -> [HealthFact] {
        func n(_ section: String, _ name: String) -> Double { Double(info[section]?[name] ?? "") ?? 0 }
        let hits = n("stats", "keyspace_hits"), reads = hits + n("stats", "keyspace_misses"), used = n("memory", "used_memory"), most = n("memory", "maxmemory")
        let saved = n("persistence", "rdb_last_save_time"), policy = info["memory"]?["maxmemory_policy"] ?? "", appends = info["persistence"]?["aof_enabled"] == "1"
        func keys(_ name: String, _ of: [String: Double]) -> HealthFact {
            let all = Format.count(Int(of["keys"] ?? 0)), expire = Int(of["expires"] ?? 0)
            return HealthFact(name: name, value: expire > 0 ? "\(all) · \(Format.count(expire)) expire" : all)
        }
        let databases = (info["keyspace"] ?? [:]).sorted { $0.key < $1.key }
        var facts = [most > 0 ? HealthFact(name: "Memory", value: "\(Format.bytes(used)) of \(Format.bytes(most))",
                                           hint: policy == "noeviction" ? "At the limit new writes fail (noeviction)" : "At the limit keys are evicted (\(policy))") : HealthFact(name: "Memory", value: Format.bytes(used))]
        facts += databases.count > 1 ? databases.map { keys("Keys in \($0.key)", numbers($0.value)) } : [keys("Keys", numbers(databases.first?.value ?? ""))]
        facts.append(HealthFact(name: "Clients", value: Format.count(Int(n("clients", "connected_clients")))))
        facts.append(HealthFact(name: "Commands", value: "\(Format.count(Int(n("stats", "instantaneous_ops_per_sec"))))/s", opens: info["commandstats"] == nil ? nil : .commands))
        if reads > 0 { facts.append(HealthFact(name: "Hit rate", value: Format.percent(hits / reads * 100), hint: "Of \(Format.short(reads)) reads since it started, how many found their key")) }
        facts.append(HealthFact(name: "Last snapshot", value: saved > 0 ? Format.ago(Date(timeIntervalSince1970: saved)) : "Never"))
        facts.append(HealthFact(name: "Append-only file", value: appends ? "On" : "Off", hint: appends ? "Every write is kept" : "After a crash it goes back to the last snapshot"))
        return facts
    }

    func table(_ list: DataPlace.List) -> HealthTable? {
        switch (self, list) {
        case (.postgres(let h), .tables):
            return HealthTable([("Table", false), ("Rows", true), ("Data", true), ("Indexes", true), ("Dead rows", true), ("Vacuumed", false)], sort: "Data", rows: h.tables.map { t in
                let id = "\(t.schema).\(t.name)", vacuumed = DBFormat.date(t.lastVacuum)
                return (id, [(id.withoutPublic, .text(id.withoutPublic)), (Self.count(t.rows), .number(Double(t.rows))), (Self.bytes(t.dataBytes), .number(Double(t.dataBytes))),
                             (Self.bytes(t.indexBytes), .number(Double(t.indexBytes))), (Self.count(t.dead), .number(Double(t.dead))),
                             (vacuumed.map { Format.ago($0) } ?? "never", .number(vacuumed?.timeIntervalSince1970 ?? 0))])
            })
        case (.postgres(let h), .queries):
            return HealthTable([("Query", false), ("Average", true), ("Calls", true), ("Total", true)], sort: "Total", rows: (h.statements ?? []).map { s in
                (s.query, [(s.query, .text(s.query)), (Format.latency(s.meanMs), .number(s.meanMs)), (Self.count(s.calls), .number(Double(s.calls))), (Self.total(s.totalMs), .number(s.totalMs))])
            })
        case (.engine(let h), .tables):
            let mongo = h.engine == "mongo", keys = h.objects.contains { !$0.hasPk } && !mongo
            // Only where a table has none is it worth a column.
            return HealthTable([(mongo ? "Collection" : "Table", false), (mongo ? "Documents" : "Rows", true), ("Size", true), ("Indexes", true)] + (keys ? [("Primary key", false)] : []), sort: "Size", rows: h.objects.map { o in
                let id = "\(o.schema).\(o.name)"
                // InnoDB only estimates how many there are.
                return (id, [(id, .text(id)), ((mongo ? "" : "~") + Self.count(o.rows), .number(Double(o.rows))), (Self.bytes(o.bytes), .number(Double(o.bytes))), (Self.bytes(o.indexBytes), .number(Double(o.indexBytes)))]
                    + (keys ? [(o.hasPk ? "yes" : "none", .number(o.hasPk ? 1 : 0))] : []))
            })
        case (.redis(let h), .commands):
            return HealthTable([("Command", false), ("Calls", true), ("Average", true), ("Total", true)], sort: "Calls", rows: (h.info["commandstats"] ?? [:]).sorted { $0.key < $1.key }.map { key, line in
                let n = Self.numbers(line), each = n["usec_per_call"] ?? 0
                // INFO writes a command and its part as "config|get".
                let name = key.replacing("cmdstat_", with: "").replacing("|", with: " ").uppercased()
                return (name, [(name, .text(name)), (Format.count(Int(n["calls"] ?? 0)), .number(n["calls"] ?? 0)),
                               (each < 1000 ? "\(Format.short(max(each, 0.1))) µs" : Format.latency(each / 1000), .number(each)), (Self.total((n["usec"] ?? 0) / 1000), .number(n["usec"] ?? 0))])
            })
        default: return nil
        }
    }
}

extension DBPGHealth.Index {
    var tableName: String { "\(schema).\(table)".withoutPublic }
    /// The statement that takes it away without holding up whoever reads or writes the table.
    var drop: String {
        func quoted(_ name: String) -> String { "\"\(name.replacing("\"", with: "\"\""))\"" }
        return "drop index concurrently \(quoted(schema)).\(quoted(name))"
    }
}
