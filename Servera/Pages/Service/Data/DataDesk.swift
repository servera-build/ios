import SwiftUI

/// The three views of a database's data, and what an address calls them.
enum DataPlace: String, CaseIterable, Sendable {
    case browse, query, health
    var label: String { rawValue.capitalized }

    /// The lists that open out of Health.
    enum List: String { case tables, queries, commands, indexes
        var label: String {
            switch self {
            case .tables: "Tables"
            case .queries: "Slowest Queries"
            case .commands: "Commands"
            case .indexes: "Unused Indexes"
            }
        }
    }

    /// What a phone's bar calls the thing that is open.
    @MainActor
    static func title(_ open: String, in section: String?, of template: String?) -> String {
        if section == health.rawValue { return List(rawValue: open)?.label ?? open }
        if open.hasPrefix(newDocument) { return "New Document" }
        return template.flatMap(DataDesk.engine(of:)) != "redis" && open.contains(".") ? String(open.split(separator: ".", maxSplits: 1).last ?? "") : open
    }

    static let newDocument = "new:"
}

/// Everything the Data place of one database holds while the app runs: what was read, what is open,
/// and the changes that wait to be applied. Going to another view, or a page back, loses none of it.
@MainActor
@Observable
final class DataDesk {
    let client: APIClient
    let service: UUID
    let project: UUID
    let environment: [String: String]
    /// For what is kept on this device.
    let key: String

    var engine: String?
    private(set) var asked = false
    private(set) var failure: String?

    private(set) var tables: [DBTable]?
    private(set) var tablesFailure: String?
    private(set) var catalog: DataCatalog?

    /// Changes by table, until they are applied.
    private(set) var edits: [String: TableEdits] = [:]
    private var before: [[String: TableEdits]] = []
    /// Raised by every change a grid must draw.
    private(set) var revision = 0
    private(set) var applying = false
    /// How many were applied a moment ago, said where Apply was pressed.
    private(set) var applied: Int?
    var refused: Refusal? { didSet { if refused == nil { met = nil } } }
    /// Refused because somebody changed the same rows since they were read.
    private(set) var met: (table: String, rows: [TableEdits.Met])?

    var view = DataPlace.browse
    /// The table, key or collection seen last.
    var last: String? { didSet { if engine != nil, engine != "redis", last != oldValue { UserDefaults.standard.set(last, forKey: Self.lastKey(service)) } } }
    @ObservationIgnored private var rows: [String: TableRows] = [:]
    @ObservationIgnored lazy var query = QueryDesk(self)
    @ObservationIgnored lazy var health = HealthDesk(self)
    @ObservationIgnored lazy var keys = KeysDesk(self)
    @ObservationIgnored private var collections: [String: CollectionDesk] = [:]

    private static var all: [String: DataDesk] = [:]

    static func of(_ project: ProjectModel, _ item: CanvasService) -> DataDesk {
        let key = "\(project.installation.id)/\(item.id)/\(project.environmentID?.uuidString ?? "")"
        // Whoever signs in again starts anew: another person may read less.
        if let desk = all[key], desk.client.token == project.client.token { return desk }
        let desk = DataDesk(client: project.client, project: project.id, service: item.id, environment: project.query)
        all[key] = desk
        return desk
    }

    private init(client: APIClient, project: UUID, service: UUID, environment: [String: String]) {
        self.client = client
        self.project = project
        self.service = service
        self.environment = environment
        key = "\(service.uuidString).\(environment["environment"] ?? "")"
        last = UserDefaults.standard.string(forKey: Self.lastKey(service))
    }

    /// A table is remembered for the next visit; a key, which may not live as long, only while the app runs.
    private static func lastKey(_ service: UUID) -> String { "servera.db-open.\(service.uuidString.lowercased())" }

    /// The table a first visit opens: not a tool's own, which begin with an underscore and come first.
    static func first(of tables: [DBTable]?) -> DBTable? { tables?.first { !$0.name.hasPrefix("_") } ?? tables?.first }

    /// How many changes wait in all databases: they are lost when the app ends.
    static var waiting: Int { all.values.reduce(0) { $0 + $1.changes } }

    /// A service, environment, project or installation is gone, and what waited to be applied there with it.
    static func drop(_ gone: UUID) {
        all = all.filter { key, desk in desk.project != gone && !key.localizedCaseInsensitiveContains(gone.uuidString) }
    }

    var path: String { "/services/\(service.uuidString.lowercased())" }
    var sql: Bool { engine == "postgres" || engine == "mysql" }

    func get<T: Decodable & Sendable>(_ what: String, _ query: [String: String] = [:]) async throws -> T {
        try await client.dbGet("\(path)/\(what)", query: query.merging(environment) { a, _ in a })
    }

    func raw(_ method: String, _ what: String, _ query: [String: String] = [:], body: Data? = nil) async throws -> Data {
        try await client.dbRaw(method, "\(path)/\(what)", query: query.merging(environment) { a, _ in a }, body: body)
    }

    // MARK: Reading

    func start() async {
        if engine == nil {
            do {
                let info: DBServiceInfo = try await client.get(path)
                engine = info.database?.engine
                asked = true
                failure = nil
            } catch where dbCancelled(error) { return } catch { failure = error.localizedDescription; return }
        }
        guard sql || engine == "mongo" else { return }
        await loadTables()
        if catalog == nil, let engine, let text = DataCatalog.query(engine) {
            struct Ask: Encodable { let query: String; let write = false }
            if let data = try? await raw("POST", "database/query", body: JSONEncoder().encode(Ask(query: text))),
               let answer = try? APIClient.jsonDecoder.decode(DBResultSet.self, from: data) {
                catalog = DataCatalog(answer.rows)
                revision += 1
            }
        }
    }

    func loadTables() async {
        do {
            let read: [DBTable] = try await get("database/tables")
            tables = engine == "mongo" ? read.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : read
            tablesFailure = nil
        } catch where dbCancelled(error) {} catch { tablesFailure = error.localizedDescription }
    }

    func rows(_ table: DBTable) -> TableRows {
        if let known = rows[table.id] { return known }
        let made = TableRows(self, table)
        rows[table.id] = made
        return made
    }

    func collection(_ table: DBTable) -> CollectionDesk {
        if let known = collections[table.id] { return known }
        let made = CollectionDesk(self, table)
        collections[table.id] = made
        return made
    }

    func redraw() { revision += 1 }

    /// After something changed what is in the database: everything that was read may be old.
    func changed() async {
        await loadTables()
        await withTaskGroup(of: Void.self) { group in
            for rows in rows.values where rows.columns != nil { group.addTask { await rows.reload() } }
        }
    }

    // MARK: Changes that wait

    var changes: Int { edits.values.reduce(0) { $0 + $1.count } }
    var canUndo: Bool { !before.isEmpty }

    func edit(_ table: String, _ change: (inout TableEdits) -> Void) {
        var next = edits[table] ?? TableEdits()
        change(&next)
        guard next != edits[table] ?? TableEdits() else { return }
        remember()
        edits[table] = next.count == 0 ? nil : next
        refused = nil
        revision += 1
    }

    private func remember() {
        before.append(edits)
        if before.count > 100 { before.removeFirst() }
    }

    func undo() {
        guard !applying, let last = before.popLast() else { return }
        edits = last
        refused = nil
        revision += 1
    }

    func discard() {
        remember()
        edits = [:]
        refused = nil
        revision += 1
    }

    /// The server takes this many changes in one transaction.
    static let most = 500

    /// The changes to one table, or to what one key holds: all of them, or none.
    private func write(_ id: String, _ held: TableEdits) async throws -> Int {
        if engine == "redis" {
            try await keys.write(id, held)
            return held.count
        }
        struct Body: Encodable { let table: String; let changes: [DBRowChange] }
        let sent = held.changes
        do {
            let data = try await raw("POST", "database/rows", body: JSONEncoder().encode(Body(table: id, changes: sent)))
            return try JSONDecoder().decode(DBApplied.self, from: data).applied
        } catch let error as APIError where error.code == "row_changed" {
            struct Answer: Decodable { let rows: [DBChangedRow] }
            let rows = error.body.flatMap { try? JSONDecoder().decode(Answer.self, from: $0) }?.rows ?? []
            throw Meanwhile(table: id, met: held.met(rows, sent: sent), error: error)
        }
    }

    private struct Meanwhile: Error {
        let table: String
        let met: [TableEdits.Met]
        let error: APIError
    }

    /// Leaves what others wrote meanwhile, or writes over it.
    func settle(mine: Bool) async {
        guard let met, !applying else { return }
        edit(met.table) { if mine { $0.overwrite(met.rows) } else { $0.keepTheirs(met.rows) } }
        if mine { await apply() }
    }

    func apply() async {
        GridHandle.letGo()
        guard !applying, changes > 0 else { return }
        applying = true
        refused = nil
        defer { applying = false }
        var done = 0
        do {
            for (id, held) in edits.sorted(by: { $0.key < $1.key }) {
                guard held.count <= Self.most else {
                    throw APIError(status: 400, message: sql ? "Apply at most \(Self.most) changes to a table at once: \(id.withoutPublic) has \(held.count)." : "Apply at most \(Self.most) changes to a key at once.")
                }
                done += try await write(id, held)
                // Until its new values are here these stay: the old ones would show in between.
                if sql { await rows[id]?.reload() } else { await keys.reread(id) }
                let left = edits[id]?.without(held)
                if sql { rows[id]?.lost(held.added.count) } else { keys.named(id)?.lost(held.added.count) }
                edits[id] = left?.count == 0 ? nil : left
                before = []
                revision += 1
            }
            say(done)
        } catch let meanwhile as Meanwhile {
            refused = Refusal(meanwhile.error.localizedDescription)
            if !meanwhile.met.isEmpty { met = (meanwhile.table, meanwhile.met) }
        } catch {
            refused = Refusal(error.localizedDescription)
        }
        // Then what else a change may reach: other tables, the counts and the sizes.
        Task { if sql { await changed() } else { await keys.reload() } }
    }

    private func say(_ done: Int) {
        applied = done
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            applied = nil
        }
    }
}

extension String {
    /// A table's name as people say it: "orders" for "public.orders".
    var withoutPublic: String { hasPrefix("public.") ? String(dropFirst(7)) : self }
}

/// The rows of a table, read a page at a time for the part of it that is on the screen.
@MainActor
@Observable
final class TableRows {
    static let page = 100
    /// Scrolling rests for this long before rows that were not read yet are asked for.
    private static let rest = Duration.milliseconds(90)

    @ObservationIgnored let desk: DataDesk
    let table: DBTable
    @ObservationIgnored let handle = GridHandle()

    private(set) var sort: DataSort?
    private(set) var filters: [DBFilter] = []
    private(set) var columns: [DBColumn]?
    /// How the grid shows them; the widths are those of the first rows it had.
    private(set) var look: [GridColumn] = []
    private(set) var failure: String?
    /// The rows shown are the ones from before.
    private(set) var waiting = false
    private(set) var busy = false
    /// How many rows the scrollbar stands for, and whether that is their number.
    private(set) var count = 0
    private(set) var sure = true
    private(set) var unknown = false
    /// The row that is open.
    var reading: Int?

    @ObservationIgnored private var pages: [Int: DBRowsPage] = [:]
    @ObservationIgnored private var cuts: [Int: [Int: Set<Int>]] = [:]
    @ObservationIgnored private var asking: Set<Int> = []
    @ObservationIgnored private var question = 0
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var end: Int?

    init(_ desk: DataDesk, _ table: DBTable) {
        self.desk = desk
        self.table = table
    }

    // MARK: Asking

    func order(by next: DataSort?) { sort = next; ask() }
    func filter(_ next: [DBFilter]) { filters = next; ask() }

    /// Another order or filter shows the rows from before until its own arrive.
    private func ask() {
        waiting = true
        reading = nil
        Task { await reload() }
    }

    func reload() async {
        question += 1
        let mine = question
        resting?.cancel()
        asking = []
        busy = true
        do {
            let first = try await read(0)
            guard mine == question else { return }
            pages = [0: first]
            cuts = [:]
            end = nil
            if columns != first.columns {
                columns = first.columns
                look = first.columns.enumerated().map { i, c in
                    let kind = ValueKind(type: c.type)
                    return GridColumn(name: c.name, type: c.type.map(ColumnType.short), kind: kind,
                                      longest: kind == .binary ? 22 : first.rows.reduce(4) { max($0, $1.indices.contains(i) ? $1[i]?.count ?? 4 : 4) })
                }
            }
            failure = nil
            measure()
        } catch where dbCancelled(error) { if mine == question { busy = false }; return } catch {
            guard mine == question else { return }
            failure = error.localizedDescription
        }
        waiting = false
        busy = false
        desk.redraw()
    }

    private func read(_ n: Int) async throws -> DBRowsPage {
        var query = ["table": table.id, "offset": "\(n * Self.page)", "limit": "\(Self.page)"]
        if let sort { query["sort"] = sort.column; if sort.desc { query["desc"] = "true" } }
        if !filters.isEmpty { query["filters"] = try Self.text(filters) }
        if n > 0 { query["count"] = "false" }
        return Self.plain(try await desk.get("database/rows", query))
    }

    private static func text(_ filters: [DBFilter]) throws -> String { String(decoding: try JSONEncoder().encode(filters), as: UTF8.self) }

    /// PostgreSQL writes a boolean as t and f; true and false is what it reads, too.
    private static func plain(_ page: DBRowsPage) -> DBRowsPage {
        let at = page.columns.indices.filter { page.columns[$0].type?.hasPrefix("bool") == true }
        guard !at.isEmpty else { return page }
        let rows = page.rows.map { row in
            var row = row
            for i in at where row.indices.contains(i) { if row[i] == "t" { row[i] = "true" } else if row[i] == "f" { row[i] = "false" } }
            return row
        }
        return DBRowsPage(columns: page.columns, rows: rows, cut: page.cut, total: page.total, exact: page.exact)
    }

    /// A count that took too long comes back as the planner's estimate for the whole table: near
    /// enough to scroll by, unless a filter leaves a part of it. Then the end moves on while rows
    /// keep coming, until a page comes back short.
    private func measure() {
        guard let first = pages[0] else { return }
        var reached = 0
        for (n, page) in pages {
            if page.rows.count == Self.page { reached = max(reached, (n + 1) * Self.page) } else if !page.rows.isEmpty || n == 0 { end = min(end ?? .max, n * Self.page + page.rows.count) }
        }
        let total = Int(first.total)
        if first.exact { (count, sure) = (total, true) }
        else if let end { (count, sure) = (end, true) }
        else {
            unknown = !filters.isEmpty || total < 0
            (count, sure) = (unknown ? reached + Self.page : max(total, reached + Self.page), false)
        }
    }

    /// The rows in view, by their place in the table.
    func show(_ range: Range<Int>) {
        guard let first = pages[0], first.rows.count == Self.page, !waiting, !range.isEmpty else { return }
        let wanted = (max(1, range.lowerBound / Self.page)...max(1, (range.upperBound - 1) / Self.page)).filter { pages[$0] == nil && !asking.contains($0) && $0 * Self.page < count }
        resting?.cancel()
        guard !wanted.isEmpty else { return }
        let mine = question
        resting = Task {
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled else { return }
            for n in wanted {
                asking.insert(n)
                Task {
                    let page = try? await read(n)
                    guard mine == question else { return }
                    asking.remove(n)
                    guard let page else { return }
                    pages[n] = page
                    // Pages far from what is seen are read again when they are needed.
                    if pages.count > 60 { for far in pages.keys.filter({ $0 != 0 && abs($0 - n) > 20 }) { pages[far] = nil; cuts[far] = nil } }
                    measure()
                    desk.redraw()
                }
            }
        }
    }

    var words: String? {
        guard columns != nil, count > 0 else { return nil }
        let number = count < 100_000 || sure ? Format.count(count) : Format.short(Double(count))
        return (sure ? "" : unknown ? "more than " : "about ") + number + (count == 1 ? " row" : " rows")
    }

    // MARK: Rows

    var added: [TableEdits.New] { desk.edits[table.id]?.added ?? [] }

    /// The row as the database has it.
    func stored(_ index: Int) -> (cells: [String?], cut: Set<Int>)? {
        let at = index - added.count, n = at / Self.page
        guard at >= 0, let page = pages[n], page.rows.indices.contains(at % Self.page) else { return nil }
        if cuts[n] == nil {
            var by: [Int: Set<Int>] = [:]
            for pair in page.cut ?? [] where pair.count == 2 { by[pair[0], default: []].insert(pair[1]) }
            cuts[n] = by
        }
        return (page.rows[at % Self.page], cuts[n]?[at % Self.page] ?? [])
    }

    func key(_ index: Int) -> RowKey? { columns.flatMap { columns in stored(index).flatMap { RowKey(columns, $0.cells) } } }

    /// The row as the grid shows it, with its held changes.
    func row(_ index: Int) -> DataRow? {
        guard let columns else { return nil }
        let added = added
        if index < added.count {
            let new = added[index]
            return DataRow(id: "new-\(new.id)", cells: columns.map { c in new.values[c.name].map(GridValue.init) ?? .none }, state: .new, blank: columns.map(Self.blank))
        }
        guard let (cells, cut) = stored(index) else { return nil }
        var row = DataRow(id: "\(index - added.count)", cells: cells.map(GridValue.init), cut: cut)
        if let key = RowKey(columns, cells), let edit = desk.edits[table.id]?.rows[key] {
            for (i, c) in columns.enumerated() {
                guard let value = edit.values[c.name] else { continue }
                row.cells[i] = GridValue(value)
                row.changed.insert(i)
                row.cut.remove(i)
            }
            if edit.removed { row.state = .removed }
        }
        return row
    }

    /// What the database puts where a new row says nothing.
    private static func blank(_ c: DBColumn) -> String {
        c.generated == true ? "generated" : c.default != nil ? "default" : c.nullable == true ? "NULL" : "required"
    }

    /// One row with the values the page shortened, read whole. Without a key it is read again by its
    /// place, where another one may stand by now: then nothing is returned.
    func whole(_ index: Int) async throws -> [String?]? {
        guard let stored = stored(index) else { return nil }
        var query = ["table": table.id, "limit": "1", "full": "true", "count": "false"]
        if let key = key(index) {
            query["filters"] = try Self.text(zip(key.columns, key.values).map { DBFilter(c: $0, op: "eq", v: $1) })
        } else {
            query["offset"] = "\(index - added.count)"
            if let sort { query["sort"] = sort.column; if sort.desc { query["desc"] = "true" } }
            if !filters.isEmpty { query["filters"] = try Self.text(filters) }
        }
        let read = Self.plain(try await desk.get("database/rows", query))
        guard let cells = read.rows.first, cells.count == stored.cells.count,
              zip(stored.cells, cells).allSatisfy({ short, long in short == long || (short != nil && long?.hasPrefix(short!) == true) }) else { return nil }
        return cells
    }

    // MARK: Changing

    var keyed: Bool { columns?.contains { $0.pk == true } == true }
    /// Rows can be added to any table; one without a primary key has no way to name the row to change.
    var takesRows: Bool { table.kind == "table" || table.kind == "partitioned" }

    /// The values there are to choose from in a column.
    func choices(_ col: Int) -> [String]? {
        guard let c = columns?[col] else { return nil }
        if look[col].kind == .boolean { return ["true", "false"] }
        return ColumnType.choices(c.type) ?? c.type.flatMap { desk.catalog?.choices[$0] }
    }

    func can(_ index: Int, _ col: Int, admin: Bool) -> Bool {
        guard admin, takesRows, let c = columns?[col], c.generated != true, let row = row(index) else { return false }
        if row.state == .new { return true }
        guard keyed, row.state != .removed else { return false }
        if case .text(let value) = row.cells[col], look[col].kind == .binary, BinaryValue(value, cut: row.cut.contains(col)) != nil { return false }
        return true
    }

    /// Changes one value: of a new row, or of a stored one, whose shortened values `read` holds whole.
    func set(_ index: Int, _ col: Int, _ typed: String?, read: [String?]? = nil) {
        guard let c = columns?[col] else { return }
        // Nothing typed into a number or a date is no value; into a text it is an empty one.
        let value = typed == "" && c.nullable == true && look[col].kind != .text ? nil : typed
        desk.edit(table.id) { put(&$0, index, col, value, read: read) }
    }

    /// What a stored value is known to be, nil where only a part of it was read.
    static func held(_ col: Int, _ stored: (cells: [String?], cut: Set<Int>), _ read: [String?]?) -> String?? {
        if let read { return .some(read[col]) }
        return stored.cut.contains(col) ? nil : .some(stored.cells[col])
    }

    private func put(_ edits: inout TableEdits, _ index: Int, _ col: Int, _ value: String?, read: [String?]? = nil) {
        guard let c = columns?[col] else { return }
        if index < added.count { edits.set(new: added[index].id, c.name, to: .some(value)) }
        else if let key = key(index), let stored = stored(index) { edits.set(key, c.name, to: value, was: Self.held(col, stored, read)) }
    }

    /// A sheet's values go over the cells from `spot` on; rows that came with their names are new
    /// ones. Answers how many of its rows found no place, or nil when they are new.
    func paste(_ sheet: [[String]], at spot: GridSpot?, admin: Bool) -> Int? {
        guard let columns else { return 0 }
        if let new = Self.new(columns, sheet) {
            desk.edit(table.id) { edits in for values in new.reversed() { edits.add(values) } }
            return nil
        }
        guard let spot else { return 0 }
        desk.edit(table.id) { edits in
            for (i, line) in sheet.enumerated() {
                for (j, value) in line.enumerated() where columns.indices.contains(spot.col + j) && can(spot.row + i, spot.col + j, admin: admin) {
                    put(&edits, spot.row + i, spot.col + j, value.isEmpty && columns[spot.col + j].nullable == true ? nil : value)
                }
            }
        }
        return sheet.indices.filter { row(spot.row + $0) == nil }.count
    }

    /// Copied rows whose first line has the names of columns, as new rows; nil when it has not.
    static func new(_ columns: [DBColumn], _ sheet: [[String]]) -> [RowValues]? {
        guard let names = sheet.first, sheet.count > 1, names.allSatisfy({ name in columns.contains { $0.name == name } }) else { return nil }
        return sheet.dropFirst().map { line in
            copy(columns, columns.map { c in
                guard let at = names.firstIndex(of: c.name) else { return c.nullable == true ? .null : c.default == nil ? .text("") : .none }
                return !line[at].isEmpty ? .text(line[at]) : c.nullable == true ? .null : c.default == nil ? .text("") : .none
            })
        }
    }

    /// Puts back what the database holds, or leaves a new row's value to it.
    func reset(_ index: Int, _ col: Int) {
        guard let c = columns?[col] else { return }
        if index < added.count {
            let id = added[index].id
            desk.edit(table.id) { $0.set(new: id, c.name, to: nil) }
        } else if let key = key(index) { desk.edit(table.id) { $0.putBack(key, c.name) } }
    }

    /// Takes rows out, or puts them back when every one of them was to go.
    func remove(_ span: ClosedRange<Int>, _ out: Bool? = nil) {
        let news = span.filter { $0 < added.count }.map { added[$0].id }
        let keys = keyed ? span.filter { $0 >= added.count }.compactMap(key) : []
        desk.edit(table.id) { $0.remove(new: news, keys, out) }
        if !news.isEmpty { reading = nil }
    }

    func add(_ values: RowValues = [:]) { desk.edit(table.id) { $0.add(values) } }

    /// The new rows went to their places, wherever those are.
    func lost(_ new: Int) {
        handle.lost(new)
        reading = reading.flatMap { GridHandle.after(new, $0) }
    }

    /// The first column a person fills in.
    var firstToFill: Int { columns?.firstIndex { $0.generated != true && $0.default == nil } ?? 0 }

    /// The values a copy of a row starts with: all but its key and what the database works out.
    static func copy(_ columns: [DBColumn], _ cells: [GridValue]) -> RowValues {
        var values: RowValues = [:]
        for (c, cell) in zip(columns, cells) where c.generated != true && cell != .none && !(c.pk == true && c.default != nil) { values[c.name] = .some(cell.written) }
        return values
    }

    func isCut(_ index: Int) -> Bool { row(index)?.cut.isEmpty == false }

    /// The values of rows, the ones a page shortens read whole.
    func full(_ all: [Int]) async throws -> [[GridValue]] {
        var found: [Int: [GridValue]] = [:]
        for start in stride(from: 0, to: all.count, by: 8) {
            try await withThrowingTaskGroup(of: (Int, [GridValue]).self) { group in
                for index in all[start..<min(all.count, start + 8)] {
                    guard let row = row(index) else { continue }
                    if row.cut.isEmpty { found[index] = row.cells; continue }
                    group.addTask {
                        guard let read = try await self.whole(index) else { throw APIError(status: 409, message: "Another row stands there by now") }
                        return (index, row.cells.enumerated().map { row.cut.contains($0.offset) ? GridValue(read[$0.offset]) : $0.element })
                    }
                }
                for try await (index, cells) in group { found[index] = cells }
            }
        }
        return all.compactMap { found[$0] }
    }

    /// The row a value stands for in another table.
    func reference(_ col: Int) -> DataCatalog.Reference? { columns.flatMap { desk.catalog?.references["\(table.id).\($0[col].name)"] } }

    /// What holds for a column, besides the name and the type over it: "Not NULL · default now()".
    func facts(_ col: Int) -> String {
        guard let c = columns?[col] else { return "" }
        return [c.pk == true ? "primary key" : c.nullable == false ? "not NULL" : nil, c.generated == true ? "generated" : c.default.map { "default \($0)" }]
            .compactMap { $0 }.joined(separator: " · ").sentence
    }
}
