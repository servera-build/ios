import SwiftUI

// Browse, for MongoDB: the collections, and the documents of the one that is open, as a tree or as a table.

struct DocumentControls: View {
    let scene: DataScene
    @Environment(\.isWide) private var wide

    var body: some View {
        if let table = scene.table(wide: wide), wide || scene.pushed {
            let docs = scene.desk.collection(table)
            if wide {
                DocumentFilter(docs: docs).frame(maxWidth: 560)
                DocumentOrder(docs: docs)
            }
            Spacer(minLength: 0)
            if let words = docs.words {
                ViewThatFits(in: .horizontal) {
                    Text(words).type(.caption).foregroundStyle(.fgMuted).monospacedDigit().fixedSize().padding(.horizontal, 8)
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            ShapeButton(desk: scene.desk)
            if wide { ReloadButton(busy: docs.busy) { Task { await scene.desk.changed(); await docs.reload() } } }
            if scene.admin, table.kind != "view" { Button("Add Document") { docs.opened = .new("{\n  \n}") }.buttonStyle(.pill()).fixedSize().padding(.leading, 4) }
        }
    }
}

struct DocumentBrowse: View {
    let scene: DataScene
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        let desk = scene.desk
        if desk.tables == nil, let failure = desk.tablesFailure {
            PageError(failure, title: "The collections could not be read") { await desk.loadTables() }.frame(maxHeight: .infinity)
        } else if desk.tables?.isEmpty == true {
            EmptyState("No collections yet") {
                if scene.admin { Button("Create a Collection") { scene.ask("db.createCollection(\"notes\")", route) }.buttonStyle(.pill(.primary, .tall)) }
            }
            .frame(maxHeight: .infinity)
        } else {
            let table = scene.table(wide: wide)
            DataSplit(pushed: scene.pushed) {
                NamesList(label: "Collections", find: "Find a collection", tables: desk.tables, open: wide ? table?.id : nil, reload: desk.loadTables) { next in
                    if wide { route.settle { $0.section = DataPlace.browse.rawValue; $0.open = next.id } } else { route.go { $0.section = DataPlace.browse.rawValue; $0.open = next.id } }
                }
            } content: {
                if let table { DocumentsView(scene: scene, docs: desk.collection(table)).id(table.id) }
                else if desk.tables != nil { EmptyState("This collection is gone").frame(maxHeight: .infinity) }
                else { WaitingRows() }
            }
        }
    }
}

/// What can be done with a document, for its menus and its page.
@MainActor
struct DocumentWork {
    let docs: CollectionDesk
    let admin: Bool
    let toasts: Toasts
    let delete: (DBJSON) -> Void

    func menu(_ index: Int, open: Bool, inside: [MenuEntry] = []) -> [MenuEntry] {
        guard let all = docs.docs, all.indices.contains(index) else { return [] }
        let doc = all[index], whole = doc.tooLarge == nil
        var entries: [MenuEntry] = open ? [.item("Open Document") { docs.opened = .at(index) }] : []
        if admin, whole, open || !inside.isEmpty { entries.append(.item("Edit") { docs.opened = .at(index, edit: true) }) }
        entries += inside + Self.copies(doc, toasts)
        if admin, whole { entries.append(.item("Duplicate") { docs.duplicate(doc) }) }
        if admin { entries += [.line, .item("Delete…", danger: true) { delete(doc) }] }
        return entries
    }

    static func copies(_ doc: DBJSON, _ toasts: Toasts) -> [MenuEntry] {
        (doc["_id"].map { id in [.item("Copy ID") { Clipboard.copy(id.plain); toasts.show("ID copied") }] } ?? [])
            + (doc.tooLarge == nil ? [.item("Copy as JSON") { Clipboard.copy(doc.text(pretty: true)); toasts.show("Document copied") }] : [])
    }
}

private struct DocumentsView: View {
    let scene: DataScene
    let docs: CollectionDesk
    @State private var deleting: DBJSON?
    @State private var asking = false
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @Environment(\.foot) private var foot

    private var admin: Bool { scene.admin && docs.table.kind != "view" }

    var body: some View {
        let work = DocumentWork(docs: docs, admin: admin, toasts: toasts) { deleting = $0; asking = true }
        VStack(alignment: .leading, spacing: 0) {
            if !wide {
                HStack(spacing: 4) { DocumentFilter(docs: docs); DocumentOrder(docs: docs) }.padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 10)
            }
            if docs.docs != nil, let failure = docs.failure {
                Text(Refusal(failure).text).type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .padding(.horizontal, wide ? 32 : 20).padding(.bottom, 12)
            }
            content(work).opacity(docs.waiting ? 0.5 : 1).animation(.surface, value: docs.waiting).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .task {
            scene.desk.last = docs.table.id
            if docs.docs == nil || docs.busy { await docs.reload() }
        }
        .confirm("Delete this document?", isPresented: $asking, text: "Only a backup brings it back.", action: "Delete") {
            guard let deleting else { return }
            try await docs.remove(deleting)
            toasts.show("Document deleted")
        }
        #if os(iOS)
        .sheet(isPresented: wide ? .constant(false) : Binding { docs.opened != nil && !asking } set: { if !$0, !asking { docs.opened = nil } }) {
            OpenDocument(docs: docs, work: work).modifier(TallSheet())
        }
        #endif
    }

    @ViewBuilder
    private func content(_ work: DocumentWork) -> some View {
        if let all = docs.docs {
            if all.isEmpty {
                Group {
                    if docs.filter.isEmpty { EmptyState("No documents yet") } else {
                        EmptyState("No document matches") { Button("Clear Filter") { docs.ask(filter: "") }.buttonStyle(.pill()) }
                    }
                }
                .frame(maxHeight: .infinity)
            } else if DocumentShape.shared.isTable(scene.desk) {
                DocumentGrid(docs: all, look: docs.look, rows: docs.rows, handle: docs.handle, asked: docs, open: { docs.opened = .at($0) }) { work.menu($0, open: true) }
            } else {
                DocumentTree(docs: all, more: docs.more, onMore: { await docs.readOn() }, open: { docs.opened = .at($0) }) { work.menu($0, open: false, inside: $1) }
            }
        } else if let failure = docs.failure {
            PageError(failure, title: "\(docs.table.name) could not be read") { await docs.reload() }.frame(maxHeight: .infinity)
        } else { WaitingRows() }
    }
}

/// The document that is open over the list on a laptop, or a new one.
struct DocumentOver: View {
    let scene: DataScene
    @State private var deleting: DBJSON?
    @State private var asking = false
    @Environment(Toasts.self) private var toasts

    var body: some View {
        if let table = scene.table(wide: true) {
            let docs = scene.desk.collection(table)
            ZStack {
                if docs.opened != nil {
                    OpenDocument(docs: docs, work: DocumentWork(docs: docs, admin: scene.admin && table.kind != "view", toasts: toasts) { deleting = $0; asking = true }).background(.bg).transition(.opacity)
                }
            }
            .animation(.surface, value: docs.opened == nil)
            .confirm("Delete this document?", isPresented: $asking, text: "Only a backup brings it back.", action: "Delete") {
                guard let deleting else { return }
                try await docs.remove(deleting)
                toasts.show("Document deleted")
            }
        }
    }
}

/// A document that is open, with the ones over the limit read whole first.
private struct OpenDocument: View {
    let docs: CollectionDesk
    let work: DocumentWork
    @State private var whole: (id: String, doc: DBJSON)?
    @State private var failure: String?
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    var body: some View {
        switch docs.opened {
        case .new(let start):
            DocumentPage(context: docs.table.name, title: "New Document", doc: nil, start: start, save: { json in
                try await docs.add(json)
                toasts.show("Document added")
            }) { docs.opened = nil }
                .id(start)
        case .at(let index, let edit):
            if let all = docs.docs, all.indices.contains(index) {
                let doc = all[index], large = doc.tooLarge != nil
                let read = large ? whole.flatMap { $0.id == doc.documentID ? $0.doc : nil } : doc
                DocumentPage(context: docs.table.name, title: (doc["_id"] ?? .null).plain, doc: read, failure: large && read == nil ? failure : nil, retry: { await load(doc) }, edit: edit,
                             save: work.admin ? { json in
                                 try await docs.replace(doc, json)
                                 whole = nil
                                 toasts.show("Document saved")
                             } : nil,
                             step: { by in all.indices.contains(index + by) ? { docs.opened = .at(index + by) } : nil }, menu: work.menu(index, open: false)) {
                    docs.opened = nil
                    if wide { docs.handle.select(GridSpot(row: index, col: 0)) }
                }
                .id(doc.documentID)
                .task(id: doc.documentID) { if large { await load(doc) } }
            }
        case nil: Color.clear
        }
    }

    private func load(_ doc: DBJSON) async {
        failure = nil
        do { whole = (doc.documentID, try await docs.whole(doc)) } catch where dbCancelled(error) {} catch { failure = error.localizedDescription }
    }
}

// MARK: - What to look for, and in which order

/// What to look for, in the words of a query. Return asks.
private struct DocumentFilter: View {
    let docs: CollectionDesk
    @State private var text = ""
    @FocusState private var focused: Bool

    private var wanted: String { DocumentTable.filter(text) }

    var body: some View {
        HStack(spacing: 4) {
            TextField("Filter", text: $text, prompt: Text(verbatim: "{ status: \"active\" }").foregroundStyle(.fgSubtle))
                .textFieldStyle(.plain)
                .type(.caption, mono: true)
                .foregroundStyle(.fg)
                .focused($focused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.asciiCapable)
                #endif
                .submitLabel(.search)
                .onSubmit(find)
                .onKeyPress(.escape) {
                    guard text != docs.filter else { return .ignored }
                    text = docs.filter
                    return .handled
                }
            if wanted != docs.filter {
                Button("Find", action: find).buttonStyle(.plain).type(.caption, .medium).foregroundStyle(.fg)
                    .padding(.horizontal, 12).frame(height: 28).background(.surface3, in: .capsule).contentShape(.capsule).padding(.trailing, -10)
            } else if !docs.filter.isEmpty {
                Button { docs.ask(filter: ""); text = "" } label: { Icon(.x, size: 14).foregroundStyle(.fgMuted).frame(width: 28, height: 28) }.buttonStyle(QuietRound()).accessibilityLabel("Clear Filter").padding(.trailing, -10)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: Size.button)
        .contentShape(.capsule)
        .onTapGesture { focused = true }
        .background(focused ? .bg : .field, in: .capsule)
        .overlay { if focused { Capsule().strokeBorder(.fg, lineWidth: 1.5) } }
        // A column's menu writes another one.
        .onChange(of: docs.filter, initial: true) { text = docs.filter }
    }

    private func find() {
        let next = wanted
        text = next
        docs.ask(filter: next)
    }
}

/// The order of the documents: by one field in words, by several as they are written.
private struct DocumentOrder: View {
    let docs: CollectionDesk
    @State private var open = false
    @Environment(\.isWide) private var wide

    var body: some View {
        if docs.sort.isEmpty {
            let button = IconButton(.arrowDownUp, "Sort", size: 16) { open = true }
            if wide {
                button.popover(isPresented: $open, arrowEdge: .bottom) {
                    form { open = false }.padding(14).frame(width: 272).environment(\.ground, .over)
                        .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
                }
            } else {
                button.dialog(isPresented: $open) { DialogFrame("Sort") { form { open = false } } }
            }
        } else {
            let one = DocumentTable.sort(docs.sort)
            DataToken(name: one?.column ?? "Order", condition: one.map { $0.desc ? "descending" : "ascending" } ?? docs.sort) { docs.ask(sort: "") } form: { close in form(close) }
        }
    }

    // Newest first is what is asked most.
    private func form(_ close: @escaping () -> Void) -> some View {
        OrderForm(start: docs.sort.isEmpty ? "{ _id: -1 }" : docs.sort) { docs.ask(sort: $0); close() }
    }
}

private struct OrderForm: View {
    @State private var text: String
    let done: (String) -> Void

    init(start: String, done: @escaping (String) -> Void) {
        _text = State(initialValue: start)
        self.done = done
    }

    var body: some View {
        VStack(spacing: 8) {
            Field("Sort by", text: $text, mono: true, focusesFirst: true) { done(DocumentTable.order(text)) }
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.asciiCapable)
                #endif
            Button("Sort") { done(DocumentTable.order(text)) }.buttonStyle(.pill(.secondary, Size.target > 40 ? .tall : .regular, fill: true))
        }
    }
}
