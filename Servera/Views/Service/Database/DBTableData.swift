import SwiftUI

/// Postgres, MySQL and MariaDB (PgData.tsx): the tables, and the chosen one's rows. A wide panel
/// keeps both side by side as the dashboard does; a phone shows the tables first and a table's rows
/// in their place, with the way back above them.
struct DBTableData: View {
    let context: ServiceContext
    let canEdit: Bool
    @State private var tables: Loadable<[DBTable]> = .loading
    @State private var chosen: String?
    @State private var fetching = false
    @State private var width: CGFloat = 0

    private var wide: Bool { width >= 620 }

    var body: some View {
        Group {
            switch tables {
            case .loading:
                OldSkeletonRows(rows: 8).padding(20)
            case .failed(let reason):
                DBErrorBox(message: reason) { Task { await load() } }.padding(20)
            case .loaded(let list):
                if list.isEmpty {
                    ScreenMessage(title: "No tables yet",
                                  detail: "Tables your app creates show here. Create one from Query, or let the app's migrations run.")
                } else if wide {
                    #if os(macOS)
                    // PgData.tsx: the tables in a 224-point column, the rows beside it, 16 apart.
                    HStack(alignment: .top, spacing: 16) {
                        DBTableList(tables: list, selection: current(list), fetching: fetching, refresh: { await load() }) { chosen = $0 }
                            .frame(width: 224)
                        if let table = list.first(where: { $0.id == current(list) }) {
                            DBRowsView(context: context, table: table, canEdit: canEdit).id(table.id)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 20)
                    #else
                    HStack(alignment: .top, spacing: 0) {
                        DBTableList(tables: list, selection: current(list), fetching: fetching, refresh: { await load() }) { chosen = $0 }
                            .frame(width: 230)
                        Rectangle().fill(Theme.border).frame(width: 1)
                        if let table = list.first(where: { $0.id == current(list) }) {
                            DBRowsView(context: context, table: table, canEdit: canEdit).id(table.id)
                        }
                    }
                    #endif
                } else if let table = list.first(where: { $0.id == chosen }) {
                    DBRowsView(context: context, table: table, canEdit: canEdit, back: { chosen = nil }).id(table.id)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    DBTableList(tables: list, selection: nil, fetching: fetching, refresh: { await load() }) { id in
                        withAnimation(.snappy(duration: 0.25)) { chosen = id }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: context.service.id) { await load() }
    }

    private func current(_ list: [DBTable]) -> String? { chosen ?? list.first?.id }

    private func load() async {
        fetching = true
        defer { fetching = false }
        do {
            let list: [DBTable] = try await context.client.get("\(context.dbPath)/database/tables", query: context.query)
            tables = .loaded(list)
        } catch {
            if dbCancelled(error) { return }
            if tables.value == nil { tables = .failed(error.localizedDescription) }
        }
    }
}

/// The tables (or collections) of a database, grouped by schema (or database), found as you type.
struct DBTableList: View {
    let tables: [DBTable]
    let selection: String?
    var noun = "tables"
    let fetching: Bool
    let refresh: () async -> Void
    let choose: (String) -> Void
    @State private var q = ""

    var body: some View {
        #if os(macOS)
        if selection != nil { macBody } else { iosBody }
        #else
        iosBody
        #endif
    }

    #if os(macOS)
    @State private var hovered: String?

    /// The tables beside the rows (PgData.tsx): a small search and reload, then plain rows, the
    /// chosen one on surface-3.
    private var macBody: some View {
        let shown = tables.filter { q.isEmpty || $0.id.lowercased().contains(q.lowercased()) }
        let schemas = shown.map(\.schema).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 8) {
                    DSIcon(.search, size: 14).foregroundStyle(DS.fgSubtle)
                    TextField("", text: $q, prompt: Text("Find in \(tables.count) \(noun)").foregroundStyle(DS.fgSubtle))
                        .textFieldStyle(.plain)
                        .ds(DS.Text.caption, leading: .none)
                        .accessibilityLabel(noun == "tables" ? "Find a table" : "Find a collection")
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                DSIconButton(.refreshCw, label: "Reload \(noun)", size: .sm, iconSize: 14) { Task { await refresh() } }
                    .rotationEffect(.degrees(fetching ? 360 : 0))
                    .animation(fetching ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: fetching)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(schemas, id: \.self) { schema in
                        VStack(alignment: .leading, spacing: 0) {
                            if schemas.count > 1 {
                                Text(schema.uppercased()).ds(DS.Text.micro, .semibold).tracking(0.5).foregroundStyle(DS.fgSubtle)
                                    .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 4)
                            }
                            ForEach(shown.filter { $0.schema == schema }) { macRow($0) }
                        }
                    }
                    if shown.isEmpty {
                        Text("No \(noun == "tables" ? "table" : "collection") matches.").ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                            .padding(.horizontal, 8)
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func macRow(_ t: DBTable) -> some View {
        let isTable = t.kind == "table" || t.kind == "partitioned"
        let on = selection == t.id
        let hot = hovered == t.id
        return Button { choose(t.id) } label: {
            HStack(spacing: 8) {
                DSIcon(isTable ? .table2 : .eye, size: 14).opacity(0.6).accessibilityLabel(isTable ? "" : t.kind)
                Text(t.name).ds(DS.Text.body, on ? .medium : .regular, leading: .none).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if t.estimate >= 0 {
                    Text(DBFormat.compact(t.estimate)).ds(DS.Text.micro, leading: .none).monospacedDigit().foregroundStyle(DS.fgSubtle)
                }
            }
            .foregroundStyle(on || hot ? DS.fg : DS.fgMuted)
            .padding(.horizontal, 8)
            .frame(height: 31)
            .background(on ? DS.surface3 : hot ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? t.id : (hovered == t.id ? nil : hovered) }
        .accessibilityIdentifier("db-table-\(t.id)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    #endif

    private var iosBody: some View {
        let shown = tables.filter { q.isEmpty || $0.id.lowercased().contains(q.lowercased()) }
        let schemas = shown.map(\.schema).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    DBSearchField(placeholder: "Find in \(tables.count) \(noun)", text: $q, label: noun == "tables" ? "Find a table" : "Find a collection")
                    DBIconButton(systemImage: "arrow.clockwise", label: "Reload \(noun)", spinning: fetching) { Task { await refresh() } }
                }
                ForEach(schemas, id: \.self) { schema in
                    VStack(alignment: .leading, spacing: 6) {
                        if schemas.count > 1 {
                            Text(schema.uppercased())
                                .font(.ui.caption2.weight(.semibold))
                                .tracking(0.6)
                                .foregroundStyle(Theme.fgSubtle)
                                .padding(.horizontal, 4)
                        }
                        CardList {
                            ForEach(shown.filter { $0.schema == schema }) { row($0) }
                        }
                    }
                }
                if shown.isEmpty {
                    Text("No \(noun == "tables" ? "table" : "collection") matches.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted).padding(.horizontal, 4)
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await refresh() }
    }

    private func row(_ t: DBTable) -> some View {
        let isTable = t.kind == "table" || t.kind == "partitioned"
        let on = selection == t.id
        return Button { choose(t.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: isTable ? "tablecells" : "eye")
                    .font(.ui.footnote)
                    .foregroundStyle(Theme.fgSubtle)
                    .frame(width: 18)
                    .accessibilityLabel(isTable ? "" : t.kind)
                Text(t.name)
                    .font(.ui.subheadline.weight(on ? .semibold : .regular))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if t.estimate >= 0 {
                    Text(DBFormat.compact(t.estimate)).font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fgSubtle)
                }
                if selection == nil {
                    Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(on ? Theme.surface3.opacity(0.7) : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("db-table-\(t.id)")
    }
}

/// What the row sheet shows: a row of the page, or a new one.
private enum DBRowTarget: Identifiable, Hashable {
    case row(Int)
    case new
    var id: String { if case .row(let i) = self { "\(i)" } else { "new" } }
}

/// Where a grid moves that would drop staged changes: asked first.
private enum DBRowsMove {
    case page(Int), sort(String?, desc: Bool), filters([DBFilter]), back
}

/// A table's rows (PgData.tsx, Rows): 50 a page, sorted by a column, filtered by conditions. An
/// instance admin edits a table with a primary key: changes are staged, shown in the grid, and
/// written together with Apply.
struct DBRowsView: View {
    let context: ServiceContext
    let table: DBTable
    let canEdit: Bool
    var back: (() -> Void)?
    private static let pageSize = 50

    @State private var offset = 0
    @State private var sort: (column: String, desc: Bool)?
    @State private var filters: [DBFilter] = []
    @State private var page: DBRowsPage?
    @State private var failure: String?
    @State private var fetching = false
    @State private var nonce = 0
    @State private var staged: [Int: DBRowChange] = [:]
    @State private var inserts: [[String: String?]] = []
    @State private var open: DBRowTarget?
    @State private var filtering = false
    @State private var applying = false
    @State private var move: DBRowsMove?
    /// What runs once the asked-about move is confirmed (going back to the tables).
    @State private var pendingRun: (() -> Void)?
    @State private var toast: Toast?

    private var editable: Bool { canEdit && table.kind == "table" && table.hasPk }
    private var pending: Int { staged.count + inserts.count }

    private struct LoadKey: Hashable {
        let offset: Int
        let sort: String
        let filters: [DBFilter]
        let nonce: Int
    }

    var body: some View {
        #if os(macOS)
        if back == nil { framed(macBody) } else { framed(iosBody) }
        #else
        framed(iosBody)
        #endif
    }

    #if os(macOS)
    /// Rows (PgData.tsx): the table's name and count with Filter, Row and reload on its line, the
    /// filters, the changes to apply, the grid filling the height, and the page under it.
    private var macBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("\(table.schema != "public" ? Text("\(table.schema).").foregroundStyle(DS.fgSubtle).fontWeight(.regular) : Text(""))\(table.name)")
                    .ds(DS.Text.subtitle, .semibold, leading: .none, tracking: -0.01)
                    .foregroundStyle(DS.fg)
                    .lineLimit(1)
                if let p = page {
                    Text("\(p.exact ? "" : "~")\(DBFormat.count(max(p.total, 0))) \(p.total == 1 ? "row" : "rows")")
                        .ds(DS.Text.caption, leading: .none).monospacedDigit().foregroundStyle(DS.fgMuted)
                }
                Spacer(minLength: 4)
                DSButton("Filter", variant: .outline, size: .sm, icon: .funnel) { filtering = true }
                    .disabled((page?.columns ?? []).isEmpty)
                if editable {
                    DSButton("Row", variant: .outline, size: .sm, icon: .plus) { open = .new }
                }
                DSIconButton(.refreshCw, label: "Reload rows", size: .sm, iconSize: 14) { nonce += 1 }
            }
            if !filters.isEmpty { chips }
            if pending > 0 { pendingBar }
            content.frame(maxHeight: .infinity, alignment: .top)
            footer
        }
    }
    #endif

    private func framed<V: View>(_ view: V) -> some View {
        view
        .task(id: LoadKey(offset: offset, sort: sort.map { "\($0.column) \($0.desc)" } ?? "", filters: filters, nonce: nonce)) { await load() }
        .sheet(item: $open) { target in
            if let page {
                DBRowSheet(context: context, table: table, page: page, index: { if case .row(let i) = target { i } else { nil } }(),
                           editable: editable, staged: { if case .row(let i) = target { staged[i] } else { nil } }()) { change in
                    stage(change, for: target)
                }
            }
        }
        .sheet(isPresented: $filtering) {
            DBFilterSheet(columns: page?.columns ?? []) { filter in leave(.filters(filters + [filter])) }
        }
        .confirmationDialog("Discard the changes you have not applied?", isPresented: Binding(get: { move != nil }, set: { if !$0 { move = nil } }),
                            titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) {
                staged = [:]
                inserts = []
                if let move { perform(move) }
                move = nil
            }
        }
        .toast($toast)
    }

    private var iosBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let back {
                    Button { leave(.back, run: back) } label: {
                        Label("Tables", systemImage: "chevron.left").font(.ui.subheadline.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.fgMuted)
                }
                header
                toolbar
                if !filters.isEmpty { chips }
                if pending > 0 { pendingBar }
                content
                footer
            }
            .padding(16)
        }
        .refreshable { nonce += 1 }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(table.schema != "public" ? Text("\(table.schema).").foregroundStyle(Theme.fgSubtle).fontWeight(.regular) : Text(""))\(table.name)")
                .font(.ui.title3.weight(.semibold))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            if let p = page {
                Text("\(p.exact ? "" : "~")\(DBFormat.count(max(p.total, 0))) \(p.total == 1 ? "row" : "rows")")
                    .font(.ui.footnote.monospacedDigit())
                    .foregroundStyle(Theme.fgMuted)
            }
            Spacer(minLength: 4)
            DBIconButton(systemImage: "arrow.clockwise", label: "Reload rows", spinning: fetching) { nonce += 1 }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            SmallButton(title: "Filter", systemImage: "line.3.horizontal.decrease") { filtering = true }
                .disabled((page?.columns ?? []).isEmpty)
            if editable {
                SmallButton(title: "Row", systemImage: "plus") { open = .new }
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(filters.enumerated()), id: \.offset) { i, f in
                    HStack(spacing: 5) {
                        Text(f.c).fontWeight(.medium).foregroundStyle(Theme.fg)
                        Text(f.label).foregroundStyle(Theme.fgMuted)
                        if f.takesValue, let v = f.v { Text(v).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg) }
                        Button {
                            leave(.filters(filters.enumerated().filter { $0.offset != i }.map(\.element)))
                        } label: {
                            Image(systemName: "xmark").font(.ui.caption2.weight(.bold)).foregroundStyle(Theme.fgMuted).frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove filter")
                    }
                    .font(.ui.caption)
                    .padding(.leading, 10)
                    .padding(.trailing, 4)
                    .frame(height: 30)
                    .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
                }
            }
        }
    }

    private var pendingBar: some View {
        HStack(spacing: 8) {
            Text("\(pending) \(pending == 1 ? "change" : "changes") to apply")
                .font(.ui.subheadline.weight(.semibold))
                .foregroundStyle(Theme.change)
            Spacer(minLength: 4)
            Button("Discard") {
                staged = [:]
                inserts = []
            }
            .font(.ui.subheadline.weight(.medium))
            .foregroundStyle(Theme.fg)
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            Button { Task { await apply() } } label: {
                Text(applying ? "Applying…" : "Apply")
                    .font(.ui.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Theme.change, in: .rect(cornerRadius: Theme.control))
            }
            .buttonStyle(.plain)
            .disabled(applying)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Theme.change.opacity(0.08), in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.change.opacity(0.45), lineWidth: 1))
        .sensoryFeedback(.selection, trigger: pending)
    }

    @ViewBuilder
    private var content: some View {
        if let failure, page == nil {
            DBErrorBox(message: failure) { nonce += 1 }
        } else if let p = page {
            if let failure { DBErrorBox(message: failure) { nonce += 1 } }
            if p.rows.isEmpty {
                DBNote(text: filters.isEmpty ? "This table is empty." : "No row matches the filters.", center: true)
            } else {
                DBGrid(columns: p.columns.map { DBGridColumn(name: $0.name, type: $0.type, pk: $0.pk == true) },
                       rows: shownRows(p), cut: p.cutCells,
                       selected: { if case .row(let i)? = open { i } else { nil } }(),
                       sort: sort, onSort: { column in sortBy(column) },
                       marks: staged.mapValues { $0.op == "delete" ? DBRowMark.delete : .update },
                       changed: changedCells(p), onRow: { open = .row($0) })
                    .opacity(fetching ? 0.7 : 1)
            }
        } else {
            OldSkeletonRows(rows: 10)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let p = page, !p.rows.isEmpty {
            HStack {
                Text("\(DBFormat.count(offset + 1))–\(DBFormat.count(offset + p.rows.count))\(p.total >= 0 ? " of \(p.exact ? "" : "~")\(DBFormat.count(p.total))" : "")")
                    #if os(macOS)
                    .ds(DS.Text.caption).monospacedDigit()
                    #else
                    .font(.ui.footnote.monospacedDigit())
                    #endif
                    .foregroundStyle(Theme.fgMuted)
                Spacer()
                DBIconButton(systemImage: "chevron.left", label: "Previous page") { leave(.page(max(0, offset - Self.pageSize))) }
                    .disabled(offset == 0)
                    .opacity(offset == 0 ? 0.35 : 1)
                DBIconButton(systemImage: "chevron.right", label: "Next page") { leave(.page(offset + Self.pageSize)) }
                    .disabled(p.rows.count < Self.pageSize)
                    .opacity(p.rows.count < Self.pageSize ? 0.35 : 1)
            }
        }
    }

    private func sortBy(_ column: String) {
        let next: (column: String, desc: Bool)? = sort?.column == column ? (sort!.desc ? nil : (column, true)) : (column, false)
        leave(.sort(next?.column, desc: next?.desc ?? false))
    }

    /// Moves the grid, after asking when that drops changes not yet applied.
    private func leave(_ m: DBRowsMove, run: (() -> Void)? = nil) {
        if pending > 0 {
            move = m
            pendingRun = run
        } else {
            perform(m)
            run?()
        }
    }

    private func perform(_ m: DBRowsMove) {
        open = nil
        switch m {
        case .page(let o): offset = o
        case .sort(let column, let desc):
            sort = column.map { ($0, desc) }
            offset = 0
        case .filters(let list):
            filters = list
            offset = 0
        case .back:
            pendingRun?()
        }
        pendingRun = nil
    }

    /// The page with staged values in place, so the grid shows what Apply will write.
    private func shownRows(_ p: DBRowsPage) -> [[String?]] {
        p.rows.enumerated().map { i, row in
            guard let ch = staged[i], ch.op == "update", let values = ch.values else { return row }
            return row.enumerated().map { j, v in
                let name = p.columns[j].name
                return values.keys.contains(name) ? values[name] ?? nil : v
            }
        }
    }

    private func changedCells(_ p: DBRowsPage) -> Set<String> {
        var out = Set<String>()
        for (i, ch) in staged where ch.op == "update" {
            for (j, c) in p.columns.enumerated() where ch.values?.keys.contains(c.name) == true { out.insert("\(i):\(j)") }
        }
        return out
    }

    private func stage(_ change: DBRowChange?, for target: DBRowTarget) {
        switch target {
        case .new:
            if let change { inserts.append(change.values ?? [:]) }
        case .row(let i):
            if let change { staged[i] = change } else { staged.removeValue(forKey: i) }
        }
        open = nil
    }

    private func load() async {
        fetching = true
        defer { fetching = false }
        var query = context.query.merging(["table": table.id, "offset": "\(offset)", "limit": "\(Self.pageSize)"]) { $1 }
        if let sort {
            query["sort"] = sort.column
            if sort.desc { query["desc"] = "true" }
        }
        if !filters.isEmpty, let data = try? JSONEncoder().encode(filters) { query["filters"] = String(decoding: data, as: UTF8.self) }
        do {
            page = try await context.client.dbGet("\(context.dbPath)/database/rows", query: query)
            failure = nil
        } catch {
            if dbCancelled(error) { return }
            failure = error.localizedDescription
        }
    }

    private func apply() async {
        struct Body: Encodable, Sendable { let table: String; let changes: [DBRowChange] }
        applying = true
        defer { applying = false }
        let changes = staged.sorted { $0.key < $1.key }.map(\.value) + inserts.map { DBRowChange(op: "insert", values: $0) }
        do {
            let r: DBApplied = try await context.client.call("POST", "\(context.dbPath)/database/rows", query: context.query,
                                                              body: Body(table: table.id, changes: changes))
            toast = Toast(text: "\(r.applied) \(r.applied == 1 ? "change" : "changes") saved to \(table.id)")
            staged = [:]
            inserts = []
            open = nil
            nonce += 1
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// A condition to add: a column, how it compares, and a value when it takes one.
private struct DBFilterSheet: View {
    let columns: [DBColumn]
    let add: (DBFilter) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var column = ""
    @State private var op = "contains"
    @State private var value = ""

    var body: some View {
        let needsValue = DBFilter.ops.first { $0.op == op }?.value ?? true
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                CardList {
                    PickerRow(label: "Column", selection: $column, options: columns.map { ($0.name, $0.name) })
                    PickerRow(label: "Condition", selection: $op, options: DBFilter.ops.map { ($0.op, $0.label) })
                    if needsValue {
                        FieldRow(label: "Value", text: $value, placeholder: "Value", mono: true)
                    }
                }
                Button("Add Filter") {
                    add(DBFilter(c: column.isEmpty ? columns.first?.name ?? "" : column, op: op, v: needsValue ? value : nil))
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                Spacer()
            }
            .padding(20)
            .background(Theme.bg)
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium])
        .onAppear { if column.isEmpty { column = columns.first?.name ?? "" } }
    }
}

/// A row, every field in full (RowSheet): its value (JSON indented), and for an editable table, fields
/// to change it. Changes are staged, not saved: the grid shows them until Apply. A value the page
/// shortened is read again in full first.
private struct DBRowSheet: View {
    let context: ServiceContext
    let table: DBTable
    let page: DBRowsPage
    let index: Int?
    let editable: Bool
    let staged: DBRowChange?
    let stage: (DBRowChange?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var full: [String?]?
    @State private var loadingFull = false
    @State private var draft: [String: String?] = [:]
    @State private var editing = false

    private var isNew: Bool { index == nil }
    private var row: [String?]? { index.map { page.rows[$0] } }
    private var key: [String: String]? {
        guard let row else { return nil }
        var key: [String: String] = [:]
        for (i, c) in page.columns.enumerated() where c.pk == true {
            guard let v = row[i] else { return nil }
            key[c.name] = v
        }
        return key.isEmpty ? nil : key
    }
    private var hasCut: Bool { index.map { i in (page.cut ?? []).contains { $0.first == i } } ?? false }
    private var values: [String?]? { hasCut ? (full ?? row) : row }

    private var title: String {
        if isNew { return "New row" }
        if let key { return key.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: " · ") }
        return "Row \((index ?? 0) + 1)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if hasCut, loadingFull {
                        OldSkeletonRows(rows: 6)
                    } else {
                        if hasCut, key == nil {
                            DBNote(text: "Long values are shortened to 2,000 characters here; without a primary key the row cannot be read again in full. Use Query for the whole value.")
                        }
                        ForEach(Array(page.columns.enumerated()), id: \.offset) { i, c in field(i, c) }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if editable || isNew { actions }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.bg)
        .onAppear {
            draft = staged?.values ?? [:]
            editing = isNew || staged?.values != nil
        }
        .task { await loadFull() }
    }

    private func field(_ i: Int, _ c: DBColumn) -> some View {
        let original = values.flatMap { i < $0.count ? $0[i] : nil }
        let edited = draft.keys.contains(c.name)
        let value: String? = edited ? (draft[c.name] ?? nil) : (isNew ? nil : original)
        let json = value.flatMap(DBFormat.prettyJSON)
        let canChange = editing && (editable || isNew) && c.generated != true
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(c.name).font(.ui.footnote.weight(.semibold)).foregroundStyle(Theme.fg)
                if let type = c.type { Text(type).font(.ui.caption2).foregroundStyle(Theme.fgSubtle) }
                if c.pk == true { Text("primary key").font(.ui.caption2).foregroundStyle(Theme.fgSubtle) }
                Spacer(minLength: 4)
                if edited {
                    Text("changed").font(.ui.caption2.weight(.medium)).foregroundStyle(Theme.change)
                } else if let value {
                    DBCopyButton(value: value, label: "Copy \(c.name)")
                }
            }
            if canChange {
                TextField(placeholder(value, c), text: Binding(get: { value ?? "" }, set: { draft[c.name] = .some($0) }), axis: .vertical)
                    .lineLimit(1...8)
                    .padding(.vertical, 8)
                    .dbField(mono: true, highlight: edited ? Theme.change : nil)
                    .accessibilityLabel(c.name)
                if c.nullable == true {
                    Button("Set NULL") { draft.updateValue(nil, forKey: c.name) }
                        .font(.ui.caption)
                        .foregroundStyle(Theme.fgMuted)
                        .buttonStyle(.plain)
                }
            } else if let json {
                ScrollView(.horizontal) {
                    Text(json).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled).padding(12)
                }
                .frame(maxHeight: 290)
                .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
            } else if let value, !value.isEmpty {
                Text(value).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                DBCellText(value: value)
            }
        }
    }

    private func placeholder(_ value: String?, _ c: DBColumn) -> String {
        if value != nil { return "" }
        if isNew, let d = c.default { return "default: \(d)" }
        if isNew, c.nullable == false { return "Required" }
        return "NULL"
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if !isNew, let key {
                DBSmallButton(title: staged?.op == "delete" ? "Keep Row" : "Delete Row", systemImage: "trash", tone: Theme.danger) {
                    stage(staged?.op == "delete" ? nil : DBRowChange(op: "delete", key: key))
                }
            }
            Spacer(minLength: 4)
            if staged != nil {
                SmallButton(title: "Undo") { stage(nil) }
            }
            if !editing {
                SmallButton(title: "Edit", primary: true) { editing = true }
            } else {
                SmallButton(title: isNew ? "Stage New Row" : "Stage Changes", primary: true) {
                    if isNew {
                        stage(DBRowChange(op: "insert", values: draft))
                    } else if let key {
                        stage(DBRowChange(op: "update", key: key, values: draft))
                    }
                }
                .disabled(draft.isEmpty && !isNew)
                .opacity(draft.isEmpty && !isNew ? 0.4 : 1)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func loadFull() async {
        guard hasCut, let key else { return }
        loadingFull = true
        defer { loadingFull = false }
        let filters = key.sorted { $0.key < $1.key }.map { DBFilter(c: $0.key, op: "eq", v: $0.value) }
        var query = context.query.merging(["table": table.id, "limit": "1", "full": "true"]) { $1 }
        if let data = try? JSONEncoder().encode(filters) { query["filters"] = String(decoding: data, as: UTF8.self) }
        if let p: DBRowsPage = try? await context.client.dbGet("\(context.dbPath)/database/rows", query: query) {
            full = p.rows.first
        }
    }
}
