import SwiftUI

// Browse, for PostgreSQL, MySQL and MariaDB: the tables, and the rows of the one that is open.

extension DataScene {
    /// The table that shows: the one asked for, or on a laptop the last one, or the first that is not a view.
    func table(wide: Bool) -> DBTable? {
        func named(_ id: String?) -> DBTable? { desk.tables?.first { $0.id == id } }
        return named(open) ?? (wide ? named(desk.last) ?? desk.tables?.first { $0.kind == "table" } ?? desk.tables?.first : nil)
    }
}

struct TableControls: View {
    let scene: DataScene
    @Environment(\.isWide) private var wide

    var body: some View {
        if let table = scene.table(wide: wide), wide || scene.pushed {
            let rows = scene.desk.rows(table)
            if wide { FilterTokens(rows: rows) }
            Spacer(minLength: 0)
            if let words = rows.words, !rows.waiting {
                Text(words).type(.caption).foregroundStyle(.fgMuted).monospacedDigit().fixedSize().padding(.horizontal, 8).transition(.opacity)
            }
            ReloadButton(busy: rows.busy) { Task { await scene.desk.changed() } }
            if scene.admin, rows.takesRows, rows.columns != nil {
                Button("Add Row") { RowWork(scene: scene, rows: rows, wide: wide).begin([:]) }.buttonStyle(.pill()).padding(.leading, 4)
            }
        }
    }
}

struct TableBrowse: View {
    let scene: DataScene
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        let desk = scene.desk
        if desk.tables == nil, let failure = desk.tablesFailure {
            PageError(failure, title: "The tables could not be read") { await desk.loadTables() }.frame(maxHeight: .infinity)
        } else if desk.tables?.isEmpty == true {
            EmptyState("No tables yet") {
                if scene.admin {
                    Button("Create Table") {
                        let identity = desk.engine == "mysql" ? "bigint auto_increment primary key" : "bigint generated always as identity primary key"
                        let time = desk.engine == "mysql" ? "timestamp not null default current_timestamp" : "timestamptz not null default now()"
                        scene.ask("create table notes (\n  id \(identity),\n  text text not null,\n  created_at \(time)\n)", route)
                    }
                    .buttonStyle(.pill(.primary, .tall))
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            let table = scene.table(wide: wide)
            DataSplit(pushed: scene.pushed) {
                NamesList(label: "Tables", find: "Search tables", tables: desk.tables, open: wide ? table?.id : nil, edited: Set(desk.edits.keys), reload: desk.loadTables) { next in
                    if wide { route.settle { $0.section = DataPlace.browse.rawValue; $0.open = next.id } } else { route.go { $0.section = DataPlace.browse.rawValue; $0.open = next.id } }
                }
            } content: {
                if let table { TableRowsView(scene: scene, rows: desk.rows(table)).id(table.id) }
                else if desk.tables != nil { EmptyState("This table is gone").frame(maxHeight: .infinity) }
                else { WaitingRows() }
            }
        }
    }
}

/// The rows of a table, and what is done with them.
private struct TableRowsView: View {
    let scene: DataScene
    let rows: TableRows
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @Environment(\.foot) private var foot

    var body: some View {
        let _ = scene.desk.revision
        let work = RowWork(scene: scene, rows: rows, wide: wide, route: route, toasts: toasts)
        VStack(spacing: 0) {
            if !wide, !rows.filters.isEmpty { FilterTokens(rows: rows).padding(.leading, 20).padding(.bottom, 10) }
            if rows.columns != nil {
                DataGrid(work.content, handle: rows.handle, foot: wide ? 88 : foot + 88) { col, close in
                    ColumnMenu(name: rows.look[col].name, facts: rows.facts(col), kind: rows.look[col].kind, choices: rows.choices(col), sort: rows.sort) {
                        close()
                        rows.order(by: $0)
                    } filter: {
                        close()
                        rows.filter(rows.filters.with($0))
                    }
                }
                .overlay {
                    if rows.count + rows.added.count == 0 {
                        Group {
                            if rows.filters.isEmpty { EmptyState("No rows yet") } else {
                                EmptyState("No row matches") { Button("Clear Filters") { rows.filter([]) }.buttonStyle(.pill()) }
                            }
                        }
                        .padding(.top, 40)
                    }
                }
                .ignoresSafeArea(edges: .bottom)
            } else if let failure = rows.failure {
                PageError(failure, title: "\(rows.table.name) could not be read") { await rows.reload() }.frame(maxHeight: .infinity)
            } else {
                WaitingRows()
            }
        }
        .task {
            scene.desk.last = rows.table.id
            if rows.columns == nil || rows.busy { await rows.reload() }
        }
        #if os(iOS)
        .sheet(item: wide ? .constant(nil) : Binding { rows.reading.map(Reading.init) } set: { rows.reading = $0?.index }) { at in
            OpenRow(scene: scene, rows: rows, index: rows.reading ?? at.index).modifier(TallSheet(desk: scene.desk))
        }
        #endif
    }
}

/// A row that is open on a phone; going to the next one keeps the sheet.
struct Reading: Identifiable {
    let index: Int
    var id: Int { 0 }
}

/// A sheet as tall as a phone lets it be, for what is read whole.
struct TallSheet: ViewModifier {
    var desk: DataDesk?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { if let desk { HeldPill(desk: desk).padding(.bottom, 12) } }
            .environment(\.ground, .over)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
            .modifier(ToastLayer())
    }
}

/// The row that is open over the grid on a laptop.
struct RowOver: View {
    let scene: DataScene

    var body: some View {
        if let table = scene.table(wide: true) {
            let rows = scene.desk.rows(table)
            ZStack {
                if let index = rows.reading {
                    OpenRow(scene: scene, rows: rows, index: index).background(.bg).transition(.opacity)
                }
            }
            .animation(.surface, value: rows.reading == nil)
        }
    }
}

/// Everything that can be done with the rows of a table, said once for the grid, its menus and the
/// page of one row.
@MainActor
struct RowWork {
    let scene: DataScene
    let rows: TableRows
    let wide: Bool
    var route: Route?
    var toasts: Toasts?

    private var admin: Bool { scene.admin }
    private var canChange: Bool { admin && rows.takesRows && rows.keyed }

    var content: GridContent {
        GridContent(
            label: rows.table.name, columns: rows.look, count: rows.added.count + rows.count, row: rows.row,
            sort: rows.sort.flatMap { sort in rows.look.firstIndex { $0.name == sort.column }.map { ($0, sort.desc) } },
            dim: rows.waiting, top: AnyHashable([AnyHashable(rows.sort), AnyHashable(rows.filters)]), widthsKey: "\(scene.desk.key).\(rows.table.id)",
            editing: admin && rows.takesRows ? editing : nil, menu: menu, onRange: { range in
                let added = rows.added.count
                rows.show(max(0, range.lowerBound - added)..<max(1, range.upperBound - added))
            },
            onOpen: { rows.reading = $0 }, onCopy: copy, onUndo: scene.desk.canUndo ? { scene.desk.undo() } : nil)
    }

    private var editing: GridEditing {
        GridEditing(can: { rows.can($0, $1, admin: admin) }, set: { rows.set($0, $1, $2) }, nullable: { rows.columns?[$0].nullable == true }, choices: rows.choices, remove: { rows.remove($0) }, paste: paste)
    }

    private func paste(_ spot: GridSpot?, _ sheet: [[String]]) {
        guard sheet.count <= DataDesk.most else { toasts?.fail("Paste at most \(DataDesk.most) rows at once"); return }
        guard let over = rows.paste(sheet, at: spot, admin: admin) else { Task { rows.handle.select(GridSpot(row: 0, col: 0)) }; return }
        if over > 0 { toasts?.fail("\(Format.plural(over, "row")) did not fit") }
    }

    func begin(_ values: RowValues) {
        rows.add(values)
        if wide {
            rows.reading = nil
            Task { rows.handle.select(GridSpot(row: 0, col: rows.firstToFill), edit: true) }
        } else {
            rows.reading = 0
        }
    }

    /// Copies what these rows make; the values a page shortens are read whole first.
    private func copy(_ all: [Int], _ what: String, cut: Bool? = nil, _ write: @escaping @MainActor ([[GridValue]]) -> String?) {
        func said(_ text: String?) {
            guard let text else { return }
            Clipboard.copy(text)
            toasts?.show("\(what) copied")
        }
        guard cut ?? all.contains(where: rows.isCut) else { return said(write(all.compactMap { rows.row($0)?.cells })) }
        Task { do { said(write(try await rows.full(all))) } catch { toasts?.fail("Could not copy") } }
    }

    func copy(_ spot: GridSpot) {
        if spot.to != nil {
            let some = spot.span.filter { rows.row($0) != nil }
            copy(some, Format.plural(some.count, "row")) { RowText.sheet(rows.look.map(\.name), $0.map { $0.map(\.written) }) }
        } else { copy([spot.row], "Value", cut: rows.row(spot.row)?.cut.contains(spot.col)) { $0.first?[spot.col].written } }
    }

    private func again(_ index: Int) {
        guard let columns = rows.columns else { return }
        guard rows.isCut(index) else { return begin(TableRows.copy(columns, rows.row(index)?.cells ?? [])) }
        Task {
            do { if let cells = try await rows.full([index]).first { begin(TableRows.copy(columns, cells)) } } catch { toasts?.fail("The row could not be read") }
        }
    }

    func reference(_ col: Int, _ value: String) -> (label: String, open: () -> Void)? {
        guard let to = rows.reference(col), let table = scene.desk.tables?.first(where: { $0.id == to.table }), let route else { return nil }
        let own = rows.table.schema + "."
        return ("Open \(to.table.hasPrefix(own) ? String(to.table.dropFirst(own.count)) : to.table)", {
            rows.reading = nil
            scene.desk.rows(table).filter([DBFilter(c: to.column, op: "eq", v: value)])
            route.go { $0.section = DataPlace.browse.rawValue; $0.open = table.id }
        })
    }

    func menu(_ spot: GridSpot) -> [MenuEntry] {
        if spot.to != nil {
            // Rows that were never scrolled to are not here to copy or to delete.
            let some = spot.span.filter { rows.row($0) != nil }.count
            return [.item("Copy \(Format.plural(some, "Row"))") { copy(spot) }] + (canChange ? [.line, .item("Delete \(Format.plural(some, "Row"))", danger: true) { rows.remove(spot.span, true) }] : [])
        }
        guard let row = rows.row(spot.row), let column = rows.columns?[spot.col] else { return [] }
        let value = row.cells[spot.col], cut = row.cut.contains(spot.col)
        var entries: [MenuEntry] = []
        if let text = value.written, !text.isEmpty, let to = reference(spot.col, text) { entries.append(.item(to.label, run: to.open)) }
        if wide, !cut, rows.can(spot.row, spot.col, admin: admin) { entries.append(.item("Edit") { Task { rows.handle.select(spot, edit: true) } }) }
        if row.changed.contains(spot.col) { entries.append(.item("Put Back") { rows.reset(spot.row, spot.col) }) }
        if value.written != nil { entries.append(.item("Copy Value") { copy(spot) }) }
        if value != .none, row.state != .new, !cut { entries.append(.item("Filter by This Value") { rows.filter(rows.filters.with(.same(column.name, value.written))) }) }
        if value != .null, column.nullable == true, column.generated != true, row.state == .new ? admin : canChange && row.state != .removed {
            entries.append(.item("Set to NULL") { rows.set(spot.row, spot.col, nil) })
        }
        return entries + (entries.isEmpty ? [] : [.line]) + [.item("Open Row") { rows.reading = spot.row }] + rowMenu(spot.row)
    }

    /// What can be done with a whole row.
    func rowMenu(_ index: Int) -> [MenuEntry] {
        let state = rows.row(index)?.state
        var entries: [MenuEntry] = [.item("Copy as JSON") { copy([index], "Row") { $0.first.map { RowText.json(rows.look.map { ($0.name, $0.kind) }, $0) } } }]
        if admin, rows.takesRows { entries.append(.item("Duplicate") { again(index) }) }
        if state == .new || canChange {
            entries += [.line, state == .removed ? .item("Put Back") { rows.remove(index...index) } : .item("Delete Row", danger: true) { rows.remove(index...index) }]
        }
        return entries
    }
}

/// One row of the table, with the values the page shortened read whole first.
private struct OpenRow: View {
    let scene: DataScene
    let rows: TableRows
    let index: Int
    @State private var whole: (index: Int, cells: [String?]?)?
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    var body: some View {
        let _ = scene.desk.revision
        let work = RowWork(scene: scene, rows: rows, wide: wide, route: route, toasts: toasts)
        let row = rows.row(index), cut = !(row?.cut.isEmpty ?? true), added = rows.added.count
        let read = whole?.index == index ? whole : nil
        RowPage(context: rows.table.name, title: row?.state == .new ? "New Row" : rows.key(index)?.values.joined(separator: ", ") ?? Format.count(max(1, index - added + 1)),
                columns: rows.look, row: row, whole: cut ? read.map { $0.cells.map(RowPage.Whole.cells) ?? .failed } ?? .reading : .none,
                step: { by in
                    let to = index + by
                    return to >= 0 && to < added + rows.count ? { rows.reading = to; rows.show(max(0, to - added)..<max(1, to - added + 1)) } : nil
                },
                menu: work.rowMenu(index), edit: scene.admin && rows.takesRows ? RowEditing(
                    can: { col in rows.can(index, col, admin: true) }, set: { rows.set(index, $0, $1, was: read?.cells?[$0]) }, reset: { rows.reset(index, $0) },
                    nullable: { rows.columns?[$0].nullable == true }, choices: rows.choices) : nil,
                refers: { work.reference($0, $1) }) {
            rows.reading = nil
            if wide { rows.handle.select(GridSpot(row: index, col: 0)) }
        }
        .task(id: "\(index) \(cut)") {
            guard cut, whole?.index != index else { return }
            whole = (index, try? await rows.whole(index))
        }
    }
}
