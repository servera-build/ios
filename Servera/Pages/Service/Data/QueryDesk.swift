import SwiftUI

/// What was asked in Query, what it answered, and what was asked before.
@MainActor
@Observable
final class QueryDesk {
    enum Answer {
        case rows(DBResultSet)
        /// How a statement would run: a text of many lines, not rows.
        case plan(String)
        case documents([DBJSON], more: Bool)
        case value(DBJSON)
        case text(String)
        /// What a statement without rows to show did.
        case done(String)
    }

    @ObservationIgnored let desk: DataDesk
    /// Nil until something was typed, chosen or asked for.
    var text: String?
    /// Only what is selected runs.
    var selecting = false
    var write = false
    private(set) var running = false
    private(set) var answer: Answer?
    private(set) var took: Duration = .zero
    private(set) var problem: Refusal?
    /// Another run starts at the top again.
    private(set) var run = 0
    private(set) var history: [String]
    private(set) var databases: [String] = []
    private var chosen: String?
    /// The row or document of the answer that is open.
    var reading: Int?

    private(set) var look: [GridColumn] = []
    private(set) var rows: [DataRow] = []
    @ObservationIgnored let handle = GridHandle()
    @ObservationIgnored let editor = CodeHandle()

    private static let most = 50

    init(_ desk: DataDesk) {
        self.desk = desk
        history = UserDefaults.standard.stringArray(forKey: "servera.query.\(desk.service.uuidString).\(desk.environment["environment"] ?? "")") ?? []
        chosen = UserDefaults.standard.string(forKey: "servera.query-db.\(desk.service.uuidString).\(desk.environment["environment"] ?? "")")
    }

    private func key(_ what: String) -> String { "servera.\(what).\(desk.service.uuidString).\(desk.environment["environment"] ?? "")" }

    /// What the editor holds: what was typed, else what was asked last, else a first question.
    var shown: String {
        get { text ?? history.first ?? (desk.sql ? desk.last.map { "select * from \($0.withoutPublic) limit 100" } : nil) ?? "" }
        set { text = newValue; problem = nil }
    }

    var hint: String {
        switch desk.engine {
        case "mongo": "db.users.find({ active: true })"
        case "redis": "HGETALL user:1"
        default: "select * from users limit 100"
        }
    }

    var kind: CodeKind { desk.engine == "mongo" ? .shell : desk.engine == "redis" ? .redis : .sql }

    /// The MongoDB database it runs on: the one chosen here, else the one that was browsed last.
    var database: String? {
        guard desk.engine == "mongo" else { return nil }
        return [chosen, desk.last?.split(separator: ".").first.map(String.init)].compactMap { $0 }.first { databases.contains($0) } ?? databases.first ?? "test"
    }

    func choose(_ database: String) {
        chosen = database
        UserDefaults.standard.set(database, forKey: key("query-db"))
    }

    func loadDatabases() async {
        guard desk.engine == "mongo", let names: [String] = try? await desk.get("database/databases") else { return }
        databases = names
    }

    func take(_ next: String, run now: Bool) {
        text = next
        problem = nil
        if now { Task { await submit(all: true) } }
    }

    func submit(all: Bool = false) async {
        let source = shown, part = all ? nil : editor.selection
        let chosen = part ?? source, asked = chosen.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !running, !asked.isEmpty else { return }
        struct Ask: Encodable { let query: String; let write: Bool; let database: String? }
        let writes = write
        running = true
        defer { running = false }
        // Asked before the databases are known, it would run on an empty one.
        if databases.isEmpty { await loadDatabases() }
        let clock = ContinuousClock(), began = clock.now
        do {
            let data = try await desk.raw("POST", "database/query", body: JSONEncoder().encode(Ask(query: asked, write: writes, database: database)))
            took = clock.now - began
            try read(data, asked)
            problem = nil
            run += 1
            reading = nil
            history = Array(([asked] + history.filter { $0 != asked }).prefix(Self.most))
            UserDefaults.standard.set(history, forKey: key("query"))
            if writes { Task { await desk.changed(); await desk.keys.reload() } }
        } catch where dbCancelled(error) {} catch {
            var said = Refusal(error.localizedDescription, source: asked)
            // The server reads it without the space around it: places are counted from its first letter.
            let from = (source as NSString).range(of: asked).location
            if let at = said.at, from != NSNotFound { said.at = NSRange(location: at.location + from, length: at.length) }
            problem = said
            answer = nil
        }
    }

    private func read(_ data: Data, _ asked: String) throws {
        let json = try DBJSON.parse(data)
        look = []
        rows = []
        if json["columns"] != nil {
            let set = try APIClient.jsonDecoder.decode(DBResultSet.self, from: data)
            if set.columns.count == 1, set.columns[0].has("^(QUERY PLAN|EXPLAIN)$") { answer = .plan(set.rows.map { ($0.first ?? nil) ?? "" }.joined(separator: "\n")); return }
            guard !set.columns.isEmpty else { answer = .done(StatusWords.of(set.status, asked: asked)); return }
            show(set)
        } else if let reply = json["reply"] {
            if let table = Self.table(reply) { show(table) }
            else if let text = json["text"]?.string { answer = JSONText.parse(text).map(Answer.value) ?? .text(text) }
            else { answer = .value(reply) }
        } else if let result = json["result"] {
            if let items = result.array, !items.isEmpty, items.allSatisfy(\.isObject) { answer = .documents(items, more: json["more"]?.bool == true) }
            else if let text = result.string { answer = JSONText.parse(text).map(Answer.value) ?? .text(text) }
            else { answer = .value(result) }
        } else { answer = .done("Done") }
    }

    private func show(_ set: DBResultSet) {
        let cuts = (set.cut ?? []).reduce(into: [Int: Set<Int>]()) { if $1.count == 2 { $0[$1[0], default: []].insert($1[1]) } }
        look = set.columns.indices.map { i in
            let values = set.rows.map { $0.indices.contains(i) ? $0[i] : nil }, kind = ValueKind(values: values)
            return GridColumn(name: set.columns[i], kind: kind, longest: kind == .binary ? 22 : values.prefix(500).reduce(4) { max($0, $1?.count ?? 4) })
        }
        rows = set.rows.enumerated().map { DataRow(id: "\($0.offset)", cells: $0.element.map(GridValue.init), cut: cuts[$0.offset] ?? []) }
        answer = .rows(set)
    }

    /// A Redis answer that is a list of plain values, or of lists of them, reads as rows.
    private static func table(_ reply: DBJSON) -> DBResultSet? {
        func word(_ v: DBJSON) -> String?? {
            switch v {
            case .null: .some(nil)
            case .string(let s), .number(let s): .some(s)
            case .bool(let b): .some(b ? "true" : "false")
            default: nil
            }
        }
        if let fields = reply.fields, !fields.isEmpty {
            let rows = fields.compactMap { f in word(f.value).map { [f.key, $0] } }
            return rows.count == fields.count ? DBResultSet(columns: ["field", "value"], rows: rows, cut: nil, truncated: nil, status: nil) : nil
        }
        guard let items = reply.array, !items.isEmpty else { return nil }
        let plain = items.compactMap(word)
        if plain.count == items.count { return DBResultSet(columns: ["index", "value"], rows: plain.enumerated().map { ["\($0)", $1] }, cut: nil, truncated: nil, status: nil) }
        return nil
    }

    /// "first 1,000 rows · 12 ms", "3 rows changed · 12 ms"
    var words: String {
        var parts: [String] = []
        switch answer {
        case .rows(let set): parts.append((set.truncated == true ? "first " : "") + Format.plural(set.rows.count, "row"))
        case .documents(let docs, let more): parts.append((more ? "first " : "") + Format.plural(docs.count, "document"))
        case .done(let words): parts.append(words)
        default: break
        }
        parts.append(Format.latency(Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15))
        return parts.joined(separator: " · ")
    }

    var csv: String { RowText.csv(look.map(\.name), rows.map { $0.cells.map(\.written) }) }
    /// An answer has only the beginning of a long value, and there is no row to read it whole from.
    static let cut = "values are cut after 2,000 characters"
    var cutShort: Bool { rows.contains { !$0.cut.isEmpty } }
    func json(_ index: Int) -> String { RowText.json(look.map { ($0.name, $0.kind) }, rows[index].cells) }

    // MARK: Completing

    /// What could stand here, the database's own names first.
    func completions(_ before: String, _ typed: String) -> [String] {
        let word = typed.lowercased()
        func matching(_ all: [String]) -> [String] { all.filter { $0.lowercased().hasPrefix(word) && $0 != typed } }
        switch desk.engine {
        case "redis": return before.trimmingCharacters(in: .whitespaces).isEmpty ? matching(Self.commands).sorted() : []
        case "mongo":
            guard before.has(#"\bdb\.([\w$]+\.)?$"#) else { return [] }
            if before.has(#"\bdb\.[\w$]+\.$"#) { return matching(["find", "findOne", "aggregate", "countDocuments", "distinct", "getIndexes", "stats", "insertOne", "insertMany", "updateOne", "updateMany", "replaceOne", "deleteOne", "deleteMany", "createIndex", "dropIndex"]) }
            return matching((desk.tables ?? []).filter { $0.schema == database }.map(\.name) + ["getCollectionNames", "stats", "currentOp"])
        default:
            let tables = desk.catalog?.tables ?? desk.tables?.map(\.id) ?? []
            if let name = before.groups(#"([\w$]+)\.$"#)?[1] {
                let used = before.groups(#"(?i)\b(?:from|join|update|into)\s+([\w$.]+)\s+(?:as\s+)?"# + NSRegularExpression.escapedPattern(for: name) + #"\b"#)?[1] ?? name
                if let id = tables.first(where: { $0 == used || $0.hasSuffix(".\(used)") }) { return matching(desk.catalog?.columns[id] ?? []) }
                return matching(tables.filter { $0.hasPrefix("\(name).") }.map { String($0.dropFirst(name.count + 1)) })
            }
            if before.has(#"(?i)\b(from|join|into|update|table|truncate|describe|desc)\s+$"#) { return matching(tables.map(\.withoutPublic)) }
            guard !word.isEmpty else { return [] }
            let spoken = tables.filter { (before + shown).lowercased().contains($0.withoutPublic.lowercased()) }
            let columns = spoken.flatMap { desk.catalog?.columns[$0] ?? [] }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let loud = typed == typed.uppercased() && typed != word
            return matching(columns) + matching(tables.map(\.withoutPublic)) + CodeKind.sqlWords.filter { $0.hasPrefix(word) && $0 != word }.map { loud ? $0.uppercased() : $0 }
        }
    }

    private static let commands = """
        GET SET SETEX SETNX MGET MSET GETDEL INCR INCRBY DECR APPEND STRLEN KEYS SCAN EXISTS TYPE DEL UNLINK RENAME EXPIRE TTL PERSIST RANDOMKEY DBSIZE HGET HGETALL HSET HDEL HKEYS HVALS \
        HLEN HINCRBY HEXISTS LRANGE LLEN LPUSH RPUSH LPOP RPOP LINDEX LREM LTRIM SMEMBERS SCARD SADD SREM SISMEMBER ZRANGE ZREVRANGE ZSCORE ZCARD ZADD ZREM ZRANK ZCOUNT XRANGE XREVRANGE \
        XLEN XADD XINFO XDEL INFO MEMORY OBJECT SLOWLOG CLIENT CONFIG LASTSAVE PUBSUB FLUSHDB PING TIME
        """.split(separator: " ").map(String.init)
}
