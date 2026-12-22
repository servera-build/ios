import SwiftUI

struct HealthControls: View {
    let scene: DataScene
    @Environment(\.isWide) private var wide

    var body: some View {
        let desk = scene.desk.health, list = DataPlace.List.queries
        if !wide, scene.open == list.rawValue, let table = desk.health?.table(list) {
            // The list has no header to sort it by.
            PickerButton("Order", selection: Binding { (desk.sort[list.rawValue] ?? table.sort).column } set: { desk.sort[list.rawValue] = DataSort(column: $0, desc: true) },
                         options: table.columns.dropFirst().map { ($0.name, $0.name == "Total" ? "Total time" : $0.name == "Average" ? "Average time" : $0.name) })
        }
        Spacer(minLength: 0)
        ReloadButton(busy: scene.desk.health.busy) { Task { await scene.desk.health.load(asked: true) } }
    }
}

/// Health: what the numbers mean first, in words, each with what mends it; then the numbers. A
/// database that is well says so in a word. A phone's page of one list shows that instead.
struct HealthPage: View {
    let scene: DataScene
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    private var desk: HealthDesk { scene.desk.health }

    var body: some View {
        Group {
            if scene.pushed, !wide {
                HealthList(scene: scene)
            } else if let health = desk.health {
                Page {
                    Groups {
                        findings(health.toSee)
                        Pane {
                            ForEach(health.facts) { fact in
                                Row(fact.name, value: fact.value, action: fact.opens.map { list in { open(list) } }).help(fact.hint ?? "")
                            }
                        }
                    }
                }
            } else if let failure = desk.failure {
                PageError(failure, title: "The health could not be read") { await desk.load() }.frame(maxHeight: .infinity)
            } else {
                Page { Groups { Skeleton(width: 144, height: 32).padding(.bottom, -16); SkeletonRows(5) } }
            }
        }
        .task {
            while !Task.isCancelled {
                await desk.load()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func open(_ list: DataPlace.List) { route.go { $0.section = DataPlace.health.rawValue; $0.open = list.rawValue } }

    @ViewBuilder
    private func findings(_ all: [DBFinding]) -> some View {
        if all.allSatisfy({ $0.level == "info" }) {
            HStack(spacing: 12) {
                DrawnCheck(size: 24).foregroundStyle(.success)
                Text("Healthy").type(.heading, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
            }
            .padding(.bottom, -16)
        }
        if !all.isEmpty { Pane { ForEach(all, id: \.self) { finding($0) } } }
    }

    private func finding(_ f: DBFinding) -> some View {
        // The library is loaded when the database starts, so what was turned on may wait for a deploy.
        let waits = f.action == "enable-statements" && scene.item.pending > 0 && scene.item.config?.database?.extensions?.contains("pg_stat_statements") == true
        let tone: Tone = waits ? .change : f.level == "critical" ? .danger : f.level == "warning" ? .warning : .neutral
        let query = f.action?.hasPrefix("cancel:") == true
        let to = leads(f)
        return FindingRow(tone: tone, word: f.level == "critical" ? "Urgent" : f.level == "warning" ? "Warning" : nil, title: f.title,
                          detail: waits ? "Waiting for a deploy" : f.detail, mono: query && !waits, waits: waits, pane: f.place.flatMap { Self.panes[$0] }, open: to) {
            if let action = f.action, scene.admin, scene.desk.engine != "redis", !waits {
                WorkButton(action == "vacuum" ? "Vacuum" : action == "enable-statements" ? "Turn On" : query ? "Cancel Query" : action, .secondary, .small) {
                    let done = try await desk.act(action)
                    if done.pendingDeploy { await scene.project.loadServices() } else { toasts.show(done.message) }
                }
            }
        }
    }

    /// The panes of the service's settings a finding leads to.
    private static let panes = ["scale": "Scale", "storage": "Storage", "database": "Settings"]

    private func leads(_ f: DBFinding) -> (() -> Void)? {
        switch f.place {
        case nil: nil
        case "indexes": { open(.indexes) }
        case "slow-log": { scene.ask("SLOWLOG GET 20", run: true, route) }
        case let pane?: { route.go { $0.servicePlace = .settings; $0.section = pane; $0.open = nil } }
        }
    }
}

/// What the numbers mean, one thing to a row: how grave, what, why, and what mends it.
private struct FindingRow<Action: View>: View {
    let tone: Tone
    let word: String?
    let title: String
    let detail: String?
    let mono: Bool
    let waits: Bool
    let pane: String?
    let open: (() -> Void)?
    @ViewBuilder var action: Action
    @Environment(\.isWide) private var wide

    var body: some View {
        if let open {
            HStack(spacing: 0) {
                Button(action: open) { line(chevron: true) }.buttonStyle(RowPressStyle())
                action.padding(.trailing, 20)
            }
        } else if wide {
            HStack(spacing: 16) { line(chevron: false); action }.padding(.trailing, 20)
        } else {
            VStack(alignment: .leading, spacing: 4) { line(chevron: false); action.padding(.leading, 44).padding(.bottom, 10) }
        }
    }

    private func line(chevron: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Dot(tone, label: word).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(.body, .medium).foregroundStyle(.fg)
                if let detail { Text(detail).type(.caption, mono: mono).foregroundStyle(waits ? .change : .fgMuted).lineLimit(mono ? 5 : nil).textSelection(.enabled) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let pane, wide { Text(pane).type(.body).foregroundStyle(.fgMuted) }
            if chevron { Chevron().alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 } }
        }
        .padding(.leading, 20)
        .padding(.trailing, chevron ? 20 : 0)
        .padding(.vertical, 12)
        .frame(minHeight: Size.row)
        .contentShape(.rect)
    }
}

/// What opens out of the numbers: tables, queries or commands in the grid the rows have, by any of
/// their columns; the indexes nothing used as rows.
struct HealthList: View {
    let scene: DataScene
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @Environment(\.foot) private var foot

    private var desk: HealthDesk { scene.desk.health }
    private var list: DataPlace.List { scene.open.flatMap(DataPlace.List.init(rawValue:)) ?? .tables }

    var body: some View {
        VStack(spacing: 0) {
            if wide, desk.reading == nil { OverLine(title: list.label, back: close) { EmptyView() } }
            if let health = desk.health {
                if list == .indexes, case .postgres(let h) = health { UnusedIndexes(scene: scene, indexes: h.unusedIndexes ?? []) }
                else if let table = health.table(list) { grid(table) }
                else { EmptyState("Nothing here").frame(maxHeight: .infinity) }
            } else { WaitingRows() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear { desk.reading = nil }
        .task { if desk.health == nil { await desk.load() } }
    }

    private func close() { route.settle { $0.open = nil } }

    @ViewBuilder
    private func grid(_ table: HealthTable) -> some View {
        let sort = desk.sort[list.rawValue] ?? table.sort, rows = table.ordered(sort)
        let row: (Int) -> DataRow? = { rows.indices.contains($0) ? DataRow(id: rows[$0].id, cells: rows[$0].cells.map(GridValue.text)) : nil }
        let content = GridContent(
            label: list.label, columns: table.columns, count: rows.count, row: row, sort: table.columns.firstIndex { $0.name == sort.column }.map { ($0, sort.desc) }, top: AnyHashable([AnyHashable(sort), AnyHashable(list.rawValue)]),
            menu: { menu(table, rows, $0) }, onOpen: list == .commands ? nil : { open(rows[$0].id, $0) }, onCopy: { copy(table, rows, $0) })
        ZStack {
            if !wide, list == .queries { statements(table, rows) } else {
            DataGrid(content, handle: desk.handle, foot: wide ? 24 : foot + 60) { col, close in
                VStack(spacing: 0) { SortItems(name: table.columns[col].name, sort: sort) { desk.sort[list.rawValue] = $0; close() } }.padding(.horizontal, wide ? 0 : -10)
            }
            .ignoresSafeArea(edges: .bottom)
            }
            if wide, let reading = desk.reading, rows.indices.contains(reading) { statement(table, rows, reading, row).background(.bg).transition(.opacity) }
        }
        #if os(iOS)
        .sheet(item: wide ? .constant(nil) : Binding { desk.reading.map(Reading.init) } set: { desk.reading = $0?.index }) { at in
            statement(table, rows, desk.reading ?? at.index, row).modifier(TallSheet())
        }
        #endif
    }

    /// On a phone a query is a line of its own, with its numbers under it.
    private func statements(_ table: HealthTable, _ rows: [HealthTable.Line]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, line in
                    if index > 0 { Hairline().padding(.leading, 20) }
                    Button { desk.reading = index } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(line.id).type(.caption, mono: true).foregroundStyle(.fg).lineLimit(2)
                            Text("\(line.cells[3]) in total · \(line.cells[1]) on average · \(line.cells[2]) \(line.cells[2] == "1" ? "call" : "calls")")
                                .type(.caption).foregroundStyle(.fgMuted).monospacedDigit()
                        }
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(RowPressStyle())
                    .contextMenu { MenuEntries(entries: asked(line.id)) }
                }
            }
        }
    }

    private func statement(_ table: HealthTable, _ rows: [HealthTable.Line], _ index: Int, _ row: (Int) -> DataRow?) -> some View {
        RowPage(context: list.label, title: "Query \(index + 1)", columns: table.columns, row: row(index), step: { by in rows.indices.contains(index + by) ? { desk.reading = index + by } : nil },
                menu: asked(rows[min(index, rows.count - 1)].id)) {
            desk.reading = nil
            if wide { desk.handle.select(GridSpot(row: index, col: 0)) }
        }
    }

    private func open(_ id: String, _ index: Int) {
        if list == .queries { desk.reading = index } else { route.go { $0.section = DataPlace.browse.rawValue; $0.open = id } }
    }

    private func asked(_ query: String) -> [MenuEntry] {
        [.item("Open in Query") { desk.reading = nil; scene.ask(query, route) }, .item("Copy Query") { Clipboard.copy(query); toasts.show("Query copied") }]
    }

    private func menu(_ table: HealthTable, _ rows: [HealthTable.Line], _ spot: GridSpot) -> [MenuEntry] {
        if spot.to != nil { return [.item("Copy \(Format.plural(spot.span.count, "Row"))") { copy(table, rows, spot) }] }
        let line = rows[spot.row]
        if list == .queries { return asked(line.id) }
        var entries: [MenuEntry] = []
        if list == .tables {
            entries.append(.item("Open \(table.columns[0].name)") { open(line.id, spot.row) })
            if scene.admin, scene.desk.engine == "postgres" { entries.append(.item("Vacuum") { vacuum(line.id) }) }
        }
        return entries + [.item("Copy Value") { copy(table, rows, spot) }]
    }

    private func copy(_ table: HealthTable, _ rows: [HealthTable.Line], _ spot: GridSpot) {
        if spot.to != nil {
            Clipboard.copy(RowText.sheet(table.columns.map(\.name), rows[spot.span].map { $0.cells.map(Optional.some) }))
            toasts.show("\(Format.plural(spot.span.count, "row")) copied")
        } else {
            Clipboard.copy(rows[spot.row].cells[spot.col])
            toasts.show("Value copied")
        }
    }

    /// A large table takes minutes.
    private func vacuum(_ table: String) {
        let name = table.withoutPublic
        toasts.show("Vacuuming \(name)…", tone: .neutral)
        Task { do { _ = try await desk.act("vacuum", table: table); toasts.show("\(name) was vacuumed") } catch { toasts.fail(error) } }
    }
}

/// The indexes no query has used, each with the way to take it out.
private struct UnusedIndexes: View {
    let scene: DataScene
    let indexes: [DBPGHealth.Index]
    @State private var dropping: DBPGHealth.Index?
    @State private var asking = false
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    var body: some View {
        if indexes.isEmpty { EmptyState("Every index is used").frame(maxHeight: .infinity) } else {
            Page {
                Pane {
                    ForEach(indexes, id: \.name) { index in
                        let facts = "\(index.tableName) · \(Format.bytes(Double(index.bytes)))"
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(index.name).type(.caption, mono: true).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true)
                                if !wide { Text(facts).type(.caption).foregroundStyle(.fgMuted) }
                            }
                            Spacer(minLength: 0)
                            if wide { Text(facts).type(.body).foregroundStyle(.fgMuted).monospacedDigit().fixedSize() }
                            if scene.admin { Button("Drop…") { dropping = index; asking = true }.buttonStyle(.pill(.secondary, .small)) }
                            RowMenu("More about \(index.name)") {
                                Button("Open Table") { route.go { $0.section = DataPlace.browse.rawValue; $0.open = "\(index.schema).\(index.table)" } }
                                Button("Copy as SQL") { Clipboard.copy("\(index.drop);"); toasts.show("Statement copied") }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .frame(minHeight: Size.row)
                    }
                }
            }
            .confirm("Drop \(dropping?.name ?? "")?", isPresented: $asking, text: dropping.map { "A query on \($0.tableName) that runs once in a while may still need it, and is slow without it." }, action: "Drop") {
                guard let dropping else { return }
                struct Ask: Encodable { let query: String; let write = true }
                _ = try await scene.desk.raw("POST", "database/query", body: JSONEncoder().encode(Ask(query: dropping.drop)))
                await scene.desk.health.load()
                toasts.show("\(dropping.name) dropped")
            }
        }
    }
}
