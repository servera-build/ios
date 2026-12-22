import SwiftUI

// What a hash, a list, a set or a sorted set holds is changed like a table's rows, and held with the
// same edits until it is applied (web/src/features/database/redisEdits.ts).

/// What one part of a collection is called, the columns that say which one it is, and the one that can
/// be changed.
struct KeyShape {
    let part: String
    let names: [String]
    let value: String

    /// Nil for a string and for a stream, whose entries stay as they were written.
    static func of(_ type: String) -> KeyShape? {
        switch type {
        case "hash": KeyShape(part: "Field", names: ["field"], value: "value")
        // An index alone would name another item once somebody else changed the list.
        case "list": KeyShape(part: "Item", names: ["index", "value"], value: "value")
        case "set": KeyShape(part: "Member", names: ["member"], value: "member")
        case "zset": KeyShape(part: "Member", names: ["member"], value: "score")
        default: nil
        }
    }
}

/// One change as the server writes it.
struct KeyChange: Encodable, Sendable {
    let op: String
    var name: String?
    /// What a list's item held, to tell whether it still stands there.
    var was: String?
    var value: String?

    /// A collection's changes, in one step: all of them, or none.
    static func of(_ type: String, _ edits: TableEdits) throws -> [KeyChange] {
        guard let shape = KeyShape.of(type) else { return [] }
        let name = shape.names[0], list = type == "list"
        let changed = edits.rows.map { key, row in
            KeyChange(op: row.removed ? "remove" : "set", name: key.fields[name], was: list ? key.fields["value"] : nil, value: row.removed ? nil : (row.values[shape.value] ?? nil) ?? "")
        }
        let added = edits.added.reversed().map { new in
            KeyChange(op: "add", name: list ? nil : (new.values[name] ?? nil) ?? "", value: (new.values[shape.value] ?? nil) ?? "")
        }
        if added.contains(where: { $0.name == "" }) { throw APIError(status: 400, message: "A new \(shape.part.lowercased()) needs a name.") }
        if type == "zset", added.contains(where: { $0.value == "" }) { throw APIError(status: 400, message: "A new member needs a score.") }
        return changed + added
    }
}

extension KeyDesk {
    var shape: KeyShape? { detail.flatMap { KeyShape.of($0.type) } }
    /// The key's name among the held edits.
    private var id: String { "\(detail?.type ?? "") \(hex)" }
    private var edits: TableEdits { desk.edits[id] ?? TableEdits() }
    var added: [TableEdits.New] { edits.added }
    /// What is new comes first.
    var count: Int { edits.added.count + rows.count }

    /// What names a part; nil when that is bytes, which nobody can type.
    private func name(_ index: Int) -> RowKey? {
        let at = index - added.count
        guard let shape, rows.indices.contains(at) else { return nil }
        let values = shape.names.compactMap { name in look.firstIndex { $0.name == name }.flatMap { rows[at].cells[$0].written } }
        return values.count == shape.names.count ? RowKey(columns: shape.names, values: values) : nil
    }

    /// A part as the grid shows it, with the changes that wait.
    func row(_ index: Int) -> DataRow? {
        let edits = edits, at = index - edits.added.count
        if edits.added.indices.contains(index) {
            let new = edits.added[index]
            // An item goes to the end of its list; a value may be empty, a name and a score may not.
            return DataRow(id: "new-\(new.id)", cells: look.map { new.values[$0.name].map(GridValue.init) ?? .none }, state: .new,
                           blank: look.map { $0.name == "index" ? "end" : $0.name == "value" ? "empty" : "required" })
        }
        guard rows.indices.contains(at) else { return nil }
        var row = rows[at]
        if let key = name(index), let edit = edits.rows[key] {
            for (i, column) in look.enumerated() {
                guard let value = edit.values[column.name] else { continue }
                row.cells[i] = GridValue(value)
                row.changed.insert(i)
            }
            if edit.removed { row.state = .removed }
        }
        return row
    }

    func can(_ index: Int, _ col: Int) -> Bool {
        guard let shape, let row = row(index), row.state != .removed, look[col].name != "index" else { return false }
        return row.state == .new || (look[col].name == shape.value && name(index) != nil && row.cells[col] != .none)
    }

    func canRemove(_ index: Int) -> Bool { index < added.count || name(index) != nil }

    private func put(_ edits: inout TableEdits, _ index: Int, _ col: Int, _ value: String) {
        if index < added.count { edits.set(new: added[index].id, look[col].name, to: .some(value)) }
        else if let key = name(index) { edits.set(key, look[col].name, to: value, was: rows[index - added.count].cells[col].written) }
    }

    func set(_ index: Int, _ col: Int, _ value: String?) { desk.edit(id) { put(&$0, index, col, value ?? "") } }

    func reset(_ index: Int, _ col: Int) {
        desk.edit(id) { edits in
            if index < added.count { edits.set(new: added[index].id, look[col].name, to: nil) }
            else if let key = name(index) { edits.putBack(key, look[col].name) }
        }
    }

    func remove(_ span: ClosedRange<Int>, _ out: Bool? = nil) {
        let news = span.filter { $0 < added.count }.map { added[$0].id }
        desk.edit(id) { $0.remove(new: news, span.filter { $0 >= added.count }.compactMap(name), out) }
        if !news.isEmpty { reading = nil }
    }

    /// The new ones went to their places.
    func lost(_ new: Int) {
        handle.lost(new)
        reading = reading.flatMap { GridHandle.after(new, $0) }
    }

    func add() { desk.edit(id) { $0.add([:]) } }
    /// After the key itself is gone.
    func forget() { desk.edit(id) { $0 = TableEdits() } }

    /// Rows copied with their names are new ones; other values go over the cells from there on.
    func paste(_ sheet: [[String]], at spot: GridSpot?) -> Int? {
        let columns = look.map { DBColumn(name: $0.name, type: "text", nullable: false, default: nil, pk: false, generated: $0.name == "index") }
        if let new = TableRows.new(columns, sheet) {
            desk.edit(id) { edits in for values in new.reversed() { edits.add(values) } }
            return nil
        }
        guard let spot else { return 0 }
        desk.edit(id) { edits in
            for (i, line) in sheet.enumerated() {
                for (j, value) in line.enumerated() where look.indices.contains(spot.col + j) && can(spot.row + i, spot.col + j) { put(&edits, spot.row + i, spot.col + j, value) }
            }
        }
        return max(0, spot.row + sheet.count - count)
    }
}

/// Everything that can be done with what a key holds, said once for the grid, its menus and the page
/// of one part.
@MainActor
struct KeyWork {
    let key: KeyDesk
    let admin: Bool
    let wide: Bool
    let toasts: Toasts

    private var part: String? { admin ? key.shape?.part : nil }

    var content: GridContent {
        GridContent(label: key.address, columns: key.look, count: key.count, row: key.row, editing: part == nil ? nil : GridEditing(
                        can: key.can, set: key.set, nullable: { _ in false }, choices: { _ in nil }, remove: { key.remove($0) }, paste: paste),
                    menu: menu, onOpen: { key.reading = $0 }, onCopy: copy, onUndo: key.desk.canUndo ? { key.desk.undo() } : nil)
    }

    var editing: RowEditing? {
        guard part != nil, let index = key.reading else { return nil }
        return RowEditing(can: { key.can(index, $0) }, set: { key.set(index, $0, $1) }, reset: { key.reset(index, $0) }, nullable: { _ in false }, choices: { _ in nil })
    }

    func add() {
        key.add()
        if wide {
            key.reading = nil
            Task { key.handle.select(GridSpot(row: 0, col: key.look.firstIndex { $0.name != "index" } ?? 0), edit: true) }
        } else { key.reading = 0 }
    }

    private func paste(_ spot: GridSpot?, _ sheet: [[String]]) {
        guard sheet.count <= DataDesk.most else { return toasts.fail("Paste at most \(DataDesk.most) rows at once") }
        guard let over = key.paste(sheet, at: spot) else { Task { key.handle.select(GridSpot(row: 0, col: 0)) }; return }
        if over > 0 { toasts.fail("\(Format.plural(over, "row")) did not fit") }
    }

    private func said(_ text: String, _ what: String) {
        Clipboard.copy(text)
        toasts.show("\(what) copied")
    }

    private func copy(_ spot: GridSpot) {
        if spot.to != nil { said(RowText.sheet(key.look.map(\.name), spot.span.compactMap { key.row($0)?.cells.map(\.written) }), Format.plural(spot.span.count, "row")) }
        else if let value = key.row(spot.row)?.cells[spot.col].written { said(value, "Value") }
    }

    private func menu(_ spot: GridSpot) -> [MenuEntry] {
        if spot.to != nil {
            let copies = MenuEntry.item("Copy \(Format.plural(spot.span.count, "Row"))") { copy(spot) }
            guard let part else { return [copies] }
            return [copies, .line, .item("Delete \(Format.plural(spot.span.count, part))", danger: true) { key.remove(spot.span, true) }]
        }
        guard let row = key.row(spot.row) else { return [] }
        var entries: [MenuEntry] = []
        if wide, part != nil, key.can(spot.row, spot.col) { entries.append(.item("Edit") { Task { key.handle.select(spot, edit: true) } }) }
        if row.changed.contains(spot.col) { entries.append(.item("Put Back") { key.reset(spot.row, spot.col) }) }
        if row.cells[spot.col].written != nil { entries.append(.item("Copy Value") { copy(spot) }) }
        return entries + (entries.isEmpty ? [] : [.line]) + [.item("Open Row") { key.reading = spot.row }] + rowMenu(spot.row)
    }

    /// What can be done with a whole part.
    func rowMenu(_ index: Int) -> [MenuEntry] {
        guard let row = key.row(index) else { return [] }
        let copies = MenuEntry.item("Copy as JSON") { said(RowText.json(key.look.map { ($0.name, $0.kind) }, row.cells), "Row") }
        guard let part, key.canRemove(index) else { return [copies] }
        return [copies, .line, row.state == .removed ? .item("Put Back") { key.remove(index...index) } : .item("Delete \(part)", danger: true) { key.remove(index...index) }]
    }
}

/// A field, an item or an entry, read whole.
struct KeyDetail: View {
    let key: KeyDesk
    let admin: Bool
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    var body: some View {
        let _ = key.desk.revision
        if let index = key.reading, let row = key.row(index) {
            let work = KeyWork(key: key, admin: admin, wide: wide, toasts: toasts)
            let named = key.look.firstIndex { $0.name == key.shape?.names[0] } ?? 0
            RowPage(context: key.address, title: row.state == .new ? "New \(key.shape?.part ?? "Row")" : row.cells[named].written ?? Format.count(index + 1), columns: key.look, row: row,
                    step: { by in key.row(index + by) == nil ? nil : { key.reading = index + by } }, menu: work.rowMenu(index), edit: work.editing) {
                key.reading = nil
                if wide { key.handle.select(GridSpot(row: index, col: 0)) }
            }
        }
    }
}
