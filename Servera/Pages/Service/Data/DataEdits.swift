import Foundation

/// The values of a row by their columns; nil is NULL.
typealias RowValues = [String: String?]

/// A table's primary key in one row, in the key's order.
struct RowKey: Hashable, Sendable {
    let columns: [String]
    let values: [String]
    var fields: [String: String] { Dictionary(uniqueKeysWithValues: zip(columns, values)) }

    /// Nil when the table has none, or the row came without a part of it.
    init?(_ all: [DBColumn], _ cells: [String?]) {
        var columns: [String] = [], values: [String] = []
        for (column, value) in zip(all, cells) where column.pk == true {
            guard let value else { return nil }
            columns.append(column.name)
            values.append(value)
        }
        guard !columns.isEmpty else { return nil }
        self.init(columns: columns, values: values)
    }

    init(columns: [String], values: [String]) {
        self.columns = columns
        self.values = values
    }
}

/// Changes to one table's rows, held until they are applied together.
struct TableEdits: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        var values: RowValues = [:]
        /// What the changed columns held: a change to that is none, and is not saved over anything else.
        /// One that is missing is not known, for only a part of it was read.
        var was: RowValues = [:]
        var removed = false
        var isNone: Bool { values.isEmpty && !removed }
    }

    struct New: Equatable, Sendable, Identifiable {
        let id: Int
        /// Only what was typed: the database fills in the rest.
        var values: RowValues
    }

    /// Newest first, as they stand in the grid.
    var added: [New] = []
    var rows: [RowKey: Row] = [:]

    var count: Int { added.count + rows.count }

    /// `was` is nil where it is not known, and `.some(nil)` where it was NULL.
    mutating func set(_ key: RowKey, _ column: String, to value: String?, was: String??) {
        var row = rows[key] ?? Row()
        let before: String?? = row.was[column] ?? was
        row.values[column] = nil
        row.was[column] = nil
        if before != .some(value) {
            row.values[column] = .some(value)
            row.was[column] = before
        }
        rows[key] = row.isNone ? nil : row
    }

    /// Takes the change of one value back.
    mutating func putBack(_ key: RowKey, _ column: String) {
        guard var row = rows[key] else { return }
        row.values[column] = nil
        row.was[column] = nil
        rows[key] = row.isNone ? nil : row
    }

    /// Takes rows out, the new ones at once; asked for ones that are all taken out already, puts them back.
    mutating func remove(new: [Int], _ keys: [RowKey], _ out: Bool? = nil) {
        let out = out ?? !keys.allSatisfy { rows[$0]?.removed == true }
        added.removeAll { new.contains($0.id) }
        for key in keys { remove(key, out) }
    }

    mutating func remove(_ key: RowKey, _ removed: Bool) {
        var row = rows[key] ?? Row()
        row.removed = removed
        rows[key] = row.isNone ? nil : row
    }

    mutating func add(_ values: RowValues) { added.insert(New(id: (added.map(\.id).max() ?? 0) + 1, values: values), at: 0) }

    /// `.some(nil)` is NULL; nil leaves the value to the database again.
    mutating func set(new id: Int, _ column: String, to value: String??) {
        guard let at = added.firstIndex(where: { $0.id == id }) else { return }
        if let value { added[at].values[column] = .some(value) } else { added[at].values[column] = nil }
    }

    /// What is left once `done` is in the database: only what was changed while it was being written.
    func without(_ done: TableEdits) -> TableEdits {
        var left = TableEdits(added: added.filter { new in !done.added.contains { $0.id == new.id } })
        for (key, held) in rows {
            guard let last = done.rows[key] else { left.rows[key] = held; continue }
            var row = held
            for (column, value) in last.values {
                if row.values[column] == .some(value) {
                    row.values[column] = nil
                    row.was[column] = nil
                } else if row.values[column] != nil { row.was[column] = .some(value) }
            }
            if !last.removed, !row.isNone { left.rows[key] = row }
        }
        return left
    }

    /// As the server applies them, in one transaction: what is freed comes before what takes its place.
    var changes: [DBRowChange] {
        rows.filter(\.value.removed).map { DBRowChange(op: "delete", key: $0.key.fields) }
            + rows.filter { !$0.value.removed }.map { DBRowChange(op: "update", key: $0.key.fields, values: $0.value.values, was: $0.value.was) }
            + added.reversed().map { DBRowChange(op: "insert", values: $0.values) }
    }

    // MARK: Changed meanwhile

    /// A row whose change was refused, for somebody changed it since: what it holds now, or that it is gone.
    struct Met: Equatable, Sendable {
        struct Value: Equatable, Sendable { let column: String; let theirs, mine: String? }
        let key: RowKey
        var gone = false
        /// One for each changed value that is another by now.
        var values: [Value] = []
    }

    /// Reads the server's answer to `sent`, the changes these were sent as.
    func met(_ answer: [DBChangedRow], sent: [DBRowChange]) -> [Met] {
        answer.compactMap { a in
            guard sent.indices.contains(a.change), let (key, row) = rows.first(where: { $0.key.fields == sent[a.change].key }) else { return nil }
            return Met(key: key, gone: a.gone == true, values: (a.values ?? [:]).sorted { $0.key < $1.key }.map { column, theirs in
                // A boolean is read as true and false, and answered as t and f.
                let boolean = ["true", "false"].contains((row.was[column] ?? nil) ?? "")
                return Met.Value(column: column, theirs: boolean ? ["t": "true", "f": "false"][theirs ?? ""] ?? theirs : theirs, mine: row.values[column] ?? nil)
            })
        }
        .sorted { $0.key.values.lexicographicallyPrecedes($1.key.values) { $0.localizedStandardCompare($1) == .orderedAscending } }
    }

    /// Leaves what others wrote; a change to a row that is gone goes with it.
    mutating func keepTheirs(_ met: [Met]) {
        for m in met { if m.gone { rows[m.key] = nil } else { for v in m.values { putBack(m.key, v.column) } } }
    }

    /// Changes what others wrote: the next try is made over that.
    mutating func overwrite(_ met: [Met]) {
        for m in met {
            if m.gone { rows[m.key] = nil; continue }
            for v in m.values {
                putBack(m.key, v.column)
                set(m.key, v.column, to: v.mine, was: .some(v.theirs))
            }
        }
    }
}

struct DataSort: Hashable, Sendable {
    let column: String
    let desc: Bool
}

extension DBFilter {
    /// What can be asked of a column, the likeliest first.
    static func conditions(_ kind: ValueKind) -> [String] {
        let empty = ["null", "notnull"]
        return switch kind {
        case .binary: empty
        case .number: ["eq", "gt", "lt", "neq", "contains"] + empty
        case .time: ["gt", "lt", "contains", "eq", "neq"] + empty
        case .boolean, .choice: ["eq", "neq"] + empty
        case .other: ["eq", "contains", "neq", "gt", "lt"] + empty
        default: ["contains", "eq", "neq", "gt", "lt"] + empty
        }
    }

    static func word(_ op: String, _ kind: ValueKind) -> String {
        switch op {
        case "eq": "is"
        case "neq": "is not"
        case "contains": "contains"
        case "gt": kind == .time ? "is after" : "is more than"
        case "lt": kind == .time ? "is before" : "is less than"
        case "null": "is NULL"
        default: "is not NULL"
        }
    }

    static func needsValue(_ op: String) -> Bool { op != "null" && op != "notnull" }

    static func same(_ column: String, _ value: String?) -> DBFilter { DBFilter(c: column, op: value == nil ? "null" : "eq", v: value) }
}

extension [DBFilter] {
    /// Another condition on the same column and of the same kind takes the first one's place.
    func with(_ next: DBFilter) -> [DBFilter] {
        guard let at = firstIndex(where: { $0.c == next.c && $0.op == next.op }) else { return self + [next] }
        var all = self
        all[at] = next
        return all
    }
}

/// What a database's tables are made of, read once from its own catalog: the names the editor
/// completes, the values an enum takes, and which column holds another table's key.
struct DataCatalog: Sendable {
    struct Reference: Sendable, Equatable { let table: String; let column: String }
    private(set) var tables: [String] = []
    /// Column names by table ("public.orders"), in the table's order.
    private(set) var columns: [String: [String]] = [:]
    /// An enum's values by its type's name.
    private(set) var choices: [String: [String]] = [:]
    /// Where a column leads, by "public.orders.customer_id".
    private(set) var references: [String: Reference] = [:]

    init(_ rows: [[String?]]) {
        for row in rows where row.count == 5 {
            guard let kind = row[0], let a = row[1], let b = row[2] else { continue }
            switch kind {
            case "column":
                if columns[a] == nil { tables.append(a) }
                columns[a, default: []].append(b)
            case "choice": choices[a, default: []].append(b)
            case "ref": if let c = row[3], let d = row[4], !c.isEmpty { references["\(a).\(b)"] = Reference(table: c, column: d) }
            default: break
            }
        }
    }

    static func query(_ engine: String) -> String? { engine == "postgres" ? postgres : engine == "mysql" ? mysql : nil }

    private static let postgres = """
        select kind, a, b, c, d from (
          select 'column' kind, n.nspname || '.' || t.relname a, x.attname::text b, '' c, '' d, x.attnum::float8 pos
          from pg_attribute x join pg_class t on t.oid = x.attrelid join pg_namespace n on n.oid = t.relnamespace
          where x.attnum > 0 and not x.attisdropped and t.relkind in ('r', 'p', 'v', 'm', 'f')
            and n.nspname <> 'information_schema' and n.nspname !~ '^pg_'
          union all
          select 'choice', format_type(e.enumtypid, null), e.enumlabel::text, '', '', e.enumsortorder from pg_enum e
          union all
          select 'ref', n.nspname || '.' || t.relname, x.attname::text, rn.nspname || '.' || rt.relname, rx.attname::text, 0
          from pg_constraint k
          join pg_class t on t.oid = k.conrelid join pg_namespace n on n.oid = t.relnamespace
          join pg_attribute x on x.attrelid = k.conrelid and x.attnum = k.conkey[1]
          join pg_class rt on rt.oid = k.confrelid join pg_namespace rn on rn.oid = rt.relnamespace
          join pg_attribute rx on rx.attrelid = k.confrelid and rx.attnum = k.confkey[1]
          where k.contype = 'f' and cardinality(k.conkey) = 1
        ) found order by kind, a, pos
        """

    private static let mysql = """
        select kind, a, b, c, d from (
          select 'column' kind, concat(table_schema, '.', table_name) a, column_name b, '' c, '' d, ordinal_position pos
          from information_schema.columns
          where table_schema not in ('mysql', 'sys', 'performance_schema', 'information_schema')
          union all
          select 'ref', concat(k.table_schema, '.', k.table_name), k.column_name, concat(k.referenced_table_schema, '.', k.referenced_table_name), k.referenced_column_name, 0
          from information_schema.key_column_usage k
          where k.referenced_table_name is not null and not exists (
            select 1 from information_schema.key_column_usage o
            where o.constraint_schema = k.constraint_schema and o.constraint_name = k.constraint_name and o.table_name = k.table_name and o.ordinal_position > 1)
        ) found order by kind, a, pos
        """
}
