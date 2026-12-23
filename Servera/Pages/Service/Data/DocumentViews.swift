import SwiftUI

/// The documents one under the other, each open as far as it is short.
struct DocumentTree: View {
    let docs: [DBJSON]
    var more = false
    var onMore: () async -> Void = {}
    let open: (Int) -> Void
    /// A document's menu, with what opens and closes it in the tree.
    let menu: (Int, [MenuEntry]) -> [MenuEntry]
    @Environment(\.isWide) private var wide

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(docs.enumerated()), id: \.offset) { index, doc in
                    VStack(spacing: 0) {
                        if index > 0 { Hairline().padding(.leading, wide ? 32 : 20).padding(.trailing, 20) }
                        TreeDocument(doc: doc, open: { open(index) }) { menu(index, $0) }.id(doc.documentID)
                    }
                }
                if more { Spinner(size: 16).frame(maxWidth: .infinity).padding(24).task(id: docs.count) { await onMore() } }
            }
            .padding(.bottom, 24)
        }
    }
}

private struct TreeDocument: View {
    let doc: DBJSON
    let open: () -> Void
    let menu: ([MenuEntry]) -> [MenuEntry]
    @State private var expand = JSONTree.Expand.auto
    @Environment(\.isWide) private var wide

    var body: some View {
        // An ObjectId, the first line of nearly every document, just fits a phone.
        HStack(alignment: .top, spacing: wide ? 8 : -10) {
            VStack(alignment: .leading, spacing: 8) {
                JSONTree(doc.tooLarge == nil ? doc : .object((doc.fields ?? []).filter { $0.key == "_id" }), expand: expand).id(expand).padding(.leading, -18)
                if let size = doc.tooLarge {
                    HStack(spacing: 12) {
                        Text(Format.bytes(size)).type(.caption).foregroundStyle(.fgMuted)
                        Button("Open", action: open).buttonStyle(.pill(.secondary, .small))
                    }
                }
            }
            RowMenu { MenuEntries(entries: menu(doc.tooLarge != nil ? [] : [.item(expand == .all ? "Collapse All" : "Expand All") { expand = expand == .all ? .none : .all }])) }
                .padding(.trailing, 10)
                .padding(.top, -6)
        }
        .padding(.leading, wide ? 32 : 20)
        .padding(.trailing, wide ? 16 : 8)
        .padding(.vertical, 12)
    }
}

/// The documents as rows: a column for every field they have.
struct DocumentGrid: View {
    let docs: [DBJSON]
    let look: [GridColumn]
    let rows: [DataRow]
    let handle: GridHandle
    /// Whose filter and order its headers read and write; the answer to a query has none.
    var asked: CollectionDesk?
    let open: (Int) -> Void
    let menu: (Int) -> [MenuEntry]
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @Environment(\.foot) private var foot

    var body: some View {
        let clear: CGFloat = wide ? 24 : foot + 60
        Group {
            if let asked {
                DataGrid(content, handle: handle, foot: clear) { col, close in
                    let column = look[col]
                    ColumnMenu(name: column.name, facts: column.type ?? "", kind: column.kind == .json ? .other : column.kind, choices: column.kind == .boolean ? ["true", "false"] : nil, sort: DocumentTable.sort(asked.sort)) {
                        close()
                        asked.ask(sort: DocumentTable.write($0))
                    } filter: { f in
                        close()
                        asked.ask(filter: DocumentTable.with(asked.filter, f.c, DocumentTable.condition(f, column.type ?? "string")))
                    }
                }
            } else { DataGrid(content, handle: handle, foot: clear) }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private var content: GridContent {
        let sort = asked.flatMap { DocumentTable.sort($0.sort) }
        return GridContent(
            label: asked?.table.name ?? "Result", columns: look, count: rows.count + (asked?.more == true ? 12 : 0), row: { rows.indices.contains($0) ? rows[$0] : nil },
            sort: sort.flatMap { sort in look.firstIndex { $0.name == sort.column }.map { ($0, sort.desc) } }, top: AnyHashable([asked?.filter ?? "", asked?.sort ?? ""]),
            widthsKey: asked.map { "\($0.desk.key).\($0.table.id)" }, menu: entries,
            onRange: { range in if let asked, range.upperBound >= rows.count { Task { await asked.readOn() } } },
            onOpen: { if docs.indices.contains($0) { open($0) } }, onCopy: copy)
    }

    private func value(_ spot: GridSpot) -> DBJSON? { docs.indices.contains(spot.row) ? docs[spot.row][look[spot.col].name] : nil }

    private func copy(_ spot: GridSpot) {
        if spot.to != nil {
            let some = docs[spot.span.clamped(to: 0...max(0, docs.count - 1))]
            Clipboard.copy(DBJSON.array(Array(some)).text(pretty: true))
            toasts.show("\(Format.plural(some.count, "document")) copied")
        } else if let value = value(spot) {
            Clipboard.copy(value.plain)
            toasts.show("Value copied")
        }
    }

    private func entries(_ spot: GridSpot) -> [MenuEntry] {
        if spot.to != nil { return [.item("Copy \(Format.plural(spot.span.count, "Document"))") { copy(spot) }] }
        guard docs.indices.contains(spot.row) else { return [] }
        var entries: [MenuEntry] = []
        if let value = value(spot) {
            if value != .null { entries.append(.item("Copy Value") { copy(spot) }) }
            if let asked { entries.append(.item("Filter by This Value") { asked.ask(filter: DocumentTable.with(asked.filter, look[spot.col].name, value.shellLine)) }) }
        }
        return entries + (entries.isEmpty ? [] : [.line]) + menu(spot.row)
    }
}

/// The documents an expression answered with.
struct DocumentAnswer: View {
    let scene: DataScene
    let docs: [DBJSON]
    @State private var handle = GridHandle()
    @State private var made: ([GridColumn], [DataRow]) = ([], [])
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    var body: some View {
        let query = scene.desk.query
        let menu: (Int, [MenuEntry]) -> [MenuEntry] = { [.item("Open Document") { [at = $0] in query.reading = at }] + $1 + DocumentWork.copies(docs[$0], toasts) }
        // Never empty: the columns are made by a task of what stands here.
        ZStack {
            Color.clear
            if DocumentShape.shared.isTable(scene.desk) {
                if !made.0.isEmpty { DocumentGrid(docs: docs, look: made.0, rows: made.1, handle: handle, open: { query.reading = $0 }) { menu($0, []) } }
            } else { DocumentTree(docs: docs, open: { query.reading = $0 }, menu: menu) }
        }
        .task(id: query.run) { made = DocumentTable.of(docs) }
        .id(query.run)
        #if os(iOS)
        .sheet(item: wide ? .constant(nil) : Binding { query.reading.map(Reading.init) } set: { query.reading = $0?.index }) { _ in AnswerDocument(query: query, docs: docs).modifier(TallSheet()) }
        #endif
    }
}

/// A document of an answer, read whole.
struct AnswerDocument: View {
    let query: QueryDesk
    let docs: [DBJSON]
    @Environment(Toasts.self) private var toasts

    var body: some View {
        if let index = query.reading, docs.indices.contains(index) {
            DocumentPage(context: "Result", title: docs[index]["_id"]?.plain ?? "Document \(index + 1)", doc: docs[index],
                         step: { by in docs.indices.contains(index + by) ? { query.reading = index + by } : nil }, menu: DocumentWork.copies(docs[index], toasts)) { query.reading = nil }
                .id(index)
        }
    }
}

/// One document over the page: read as a tree, written as text in the shell's notation.
struct DocumentPage: View {
    let context: String
    let title: String
    /// Nil while it is on its way, and for a new one.
    let doc: DBJSON?
    var failure: String?
    var retry: () async -> Void = {}
    /// The text of a new document.
    var start: String?
    /// It was opened to be written: when that is done it closes.
    var edit = false
    /// Takes the document as Extended JSON. Without it a document is only read.
    var save: ((String) async throws -> Void)?
    var step: ((Int) -> (() -> Void)?)?
    var menu: [MenuEntry] = []
    let close: () -> Void
    @State private var text: String?
    @State private var was: String?
    @State private var wrong: Refusal?
    @State private var asking = false
    @State private var closing = false
    @State private var saved = 0
    @Environment(\.isWide) private var wide

    private var writing: Bool { text != nil }

    var body: some View {
        VStack(spacing: 0) {
            if wide {
                OverLine(context: context, title: title, back: { leave(closes: true) }) { controls }
            } else {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).type(.subtitle, .semibold).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                        Text(context).type(.caption).foregroundStyle(.fgMuted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    controls
                    if !writing { IconButton(.x, "Close", size: 20) { leave(closes: true) } }
                }
                .padding(.leading, 20)
                .padding(.trailing, writing ? 16 : 8)
                .padding(.top, 20)
                .padding(.bottom, 8)
            }
            if writing {
                if let wrong, wrong.at == nil {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(wrong.text).foregroundStyle(.danger)
                        if let more = wrong.more { Text(more).foregroundStyle(.fgMuted) }
                    }
                    .type(.caption).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 880, alignment: .leading).padding(.horizontal, wide ? 32 : 20).padding(.bottom, 10)
                }
                CodeField(text: Binding { text ?? "" } set: { text = $0; wrong = nil }, kind: .shell, label: "Document", refusal: wrong, fills: true, focusesFirst: true, onKey: { key in
                    switch key {
                    case .run: Task { try? await submit() }
                    case .leave: leave(closes: false)
                    case .enter, .tab: return false
                    }
                    return true
                })
                .frame(maxWidth: 880)
                .padding(.horizontal, wide ? 32 : 20)
                .padding(.top, 8)
            } else if let failure {
                PageError(failure, title: "The document could not be read", retry: retry).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    Group {
                        if let doc { JSONTree(doc, expand: doc.text().count < 6000 ? .all : .auto).padding(.leading, -18) } else { SkeletonRows(8) }
                    }
                    .frame(maxWidth: 880)
                    .padding(.horizontal, wide ? 32 : 20)
                    .padding(.vertical, 12)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .interactiveDismissDisabled(writing && text != was)
        .onAppear {
            guard text == nil else { return }
            text = start ?? (edit ? doc?.shell() : nil)
            was = text
        }
        .confirm("Discard What You Wrote?", isPresented: $asking, action: "Discard") { end(closes: closing) }
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: writing ? 8 : 0) {
            if writing {
                Button("Cancel") { end(closes: false) }.buttonStyle(.pill())
                WorkButton(start == nil ? "Save" : "Add", .primary) { try await submit() }.keyboardShortcut("s")
            } else {
                Answered(text: "Saved", count: saved).padding(.trailing, 4)
                if save != nil, let doc {
                    Button("Edit") { text = doc.shell(); was = text }.buttonStyle(.pill()).padding(.trailing, 4)
                }
                if let step {
                    IconButton(.chevronUp, "Previous Document") { step(-1)?() }.disabled(step(-1) == nil)
                    IconButton(.chevronDown, "Next Document") { step(1)?() }.disabled(step(1) == nil)
                }
                if !menu.isEmpty { RowMenu { MenuEntries(entries: menu) }.padding(.trailing, wide ? 0 : 8) }
            }
        }
    }

    private func end(closes: Bool) {
        wrong = nil
        if closes || start != nil || edit { close() } else { text = nil }
    }

    /// What was written is not thrown away by one key.
    private func leave(closes: Bool) {
        if writing, text != was {
            closing = closes
            asking = true
        } else if writing || closes { end(closes: closes) }
    }

    private func submit() async throws {
        guard let text else { return }
        if start == nil, text == was { return end(closes: false) }
        switch DocumentText.read(text) {
        case .failure(let stop): wrong = Refusal(text: stop.text, at: stop.at)
        case .success(let json):
            do {
                try await save?(json)
                saved += 1
                end(closes: false)
            } catch where !(error is CancellationError) { wrong = Refusal(error.localizedDescription) }
        }
    }
}
