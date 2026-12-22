import SwiftUI

/// The documents of a collection, read a page at a time, and what is open over them.
@MainActor
@Observable
final class CollectionDesk {
    /// A document by its place, or a new one that begins with this text.
    enum Opened: Equatable { case at(Int, edit: Bool = false), new(String) }

    @ObservationIgnored let desk: DataDesk
    let table: DBTable
    private(set) var filter = ""
    private(set) var sort = ""
    private(set) var docs: [DBJSON]?
    private(set) var look: [GridColumn] = []
    private(set) var rows: [DataRow] = []
    private(set) var total: Int64 = -1
    private(set) var exact = true
    private(set) var more = false
    private(set) var busy = false
    private(set) var waiting = false
    private(set) var failure: String?
    var opened: Opened?
    @ObservationIgnored let handle = GridHandle()
    @ObservationIgnored private var question = 0

    private static let page = 30

    init(_ desk: DataDesk, _ table: DBTable) {
        self.desk = desk
        self.table = table
    }

    var words: String? { docs != nil && total > 0 && !waiting ? (exact ? "" : "about ") + Format.plural(Int(total), "document") : nil }

    /// While another filter is asked, and when it is refused, the documents from before stay.
    func ask(filter: String? = nil, sort: String? = nil) {
        if let filter { self.filter = filter }
        if let sort { self.sort = sort }
        waiting = true
        opened = nil
        Task { await reload() }
    }

    func reload() async {
        question += 1
        await read(0)
    }

    func readOn() async {
        guard more, !busy else { return }
        await read(docs?.count ?? 0)
    }

    private func read(_ skip: Int) async {
        let mine = question
        busy = true
        do {
            var query = ["table": table.id, "skip": "\(skip)", "limit": "\(Self.page)"]
            if !filter.isEmpty { query["filter"] = filter }
            if !sort.isEmpty { query["sort"] = sort }
            let page = try DBJSON.parse(try await desk.raw("GET", "database/documents", query))
            guard mine == question else { return }
            let next = page["documents"]?.array ?? []
            put((skip == 0 ? [] : docs ?? []) + next)
            total = Int64(page["total"]?.number ?? -1)
            exact = page["exact"]?.bool ?? true
            more = next.count == Self.page
            failure = nil
            waiting = false
        } catch where dbCancelled(error) {} catch {
            guard mine == question else { return }
            failure = error.localizedDescription
        }
        if mine == question { busy = false }
    }

    /// A field keeps the width it first had while more documents arrive.
    private func put(_ next: [DBJSON]) {
        docs = next
        let made = DocumentTable.of(next)
        let known = look.reduce(into: [String: Int]()) { $0[$1.name] = $1.longest }
        look = made.0.map { column in
            var column = column
            if let was = known[column.name] { column.longest = was }
            return column
        }
        rows = made.1
    }

    private func write(_ op: String, id: String? = nil, _ document: String? = nil) async throws {
        struct Body: Encodable { let table: String; let op: String; let id: String?; let document: String? }
        _ = try await desk.raw("POST", "database/documents", body: JSONEncoder().encode(Body(table: table.id, op: op, id: id, document: document)))
    }

    /// A write shows at once, where the document stands, without reading everything again.
    func replace(_ doc: DBJSON, _ json: String) async throws {
        try await write("replace", id: doc.documentID, json)
        guard doc.tooLarge == nil, let next = try? DBJSON.parse(json), var all = docs, let at = all.firstIndex(where: { $0.documentID == doc.documentID }) else { return await reload() }
        all[at] = next["_id"] == nil ? .object([DBJSONField(key: "_id", value: doc["_id"] ?? .null)] + (next.fields ?? [])) : next
        put(all)
    }

    func add(_ json: String) async throws {
        try await write("insert", json)
        await reload()
    }

    func remove(_ doc: DBJSON) async throws {
        try await write("delete", id: doc.documentID)
        opened = nil
        if total > 0 { total -= 1 }
        put((docs ?? []).filter { $0.documentID != doc.documentID })
    }

    /// A document over the limit, whole.
    func whole(_ doc: DBJSON) async throws -> DBJSON {
        let read = try DBJSON.parse(try await desk.raw("GET", "database/document", ["table": table.id, "id": doc.documentID]))
        return read["document"] ?? read
    }

    func duplicate(_ doc: DBJSON) { opened = .new(doc.removing("_id").shell()) }
}

/// How a person reads documents here: kept on this device, for what is browsed and what is asked.
@MainActor
@Observable
final class DocumentShape {
    static let shared = DocumentShape()
    private var tables = Set(UserDefaults.standard.stringArray(forKey: "servera.db-shape") ?? [])

    func isTable(_ desk: DataDesk) -> Bool { tables.contains(desk.service.uuidString) }

    func turn(_ desk: DataDesk) {
        tables.formSymmetricDifference([desk.service.uuidString])
        UserDefaults.standard.set(Array(tables), forKey: "servera.db-shape")
    }
}

/// Documents as a tree or as a table: the button shows the other one.
struct ShapeButton: View {
    let desk: DataDesk

    var body: some View {
        let table = DocumentShape.shared.isTable(desk)
        IconButton(table ? .listTree : .table2, table ? "Show as Tree" : "Show as Table") { DocumentShape.shared.turn(desk) }
    }
}
