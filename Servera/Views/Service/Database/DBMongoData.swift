import SwiftUI

/// MongoDB (MongoData.tsx): the collections, and the chosen one's documents. Laid out as the tables
/// of the other engines: side by side in a wide panel, one after the other on a phone.
struct DBMongoData: View {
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
                    ScreenMessage(title: "No collections yet",
                                  detail: "Collections show here once the app writes its first document. MongoDB creates a database and a collection on the first insert.")
                } else if wide {
                    HStack(alignment: .top, spacing: 0) {
                        DBTableList(tables: list, selection: current(list), noun: "collections", fetching: fetching, refresh: { await load() }, choose: choose)
                            .frame(width: 230)
                        Rectangle().fill(Theme.border).frame(width: 1)
                        if let table = list.first(where: { $0.id == current(list) }) {
                            DBDocumentsView(context: context, table: table, canEdit: canEdit).id(table.id)
                        }
                    }
                } else if let table = list.first(where: { $0.id == chosen }) {
                    DBDocumentsView(context: context, table: table, canEdit: canEdit, back: { withAnimation(.snappy(duration: 0.25)) { chosen = nil } })
                        .id(table.id)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    DBTableList(tables: list, selection: nil, noun: "collections", fetching: fetching, refresh: { await load() }) { id in
                        withAnimation(.snappy(duration: 0.25)) { choose(id) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: context.service.id) { await load() }
    }

    private func current(_ list: [DBTable]) -> String? { chosen ?? list.first?.id }

    /// Query runs on the database being browsed.
    private func choose(_ id: String) {
        chosen = id
        if let db = id.split(separator: ".").first { DBMemory.setDatabase(String(db), context) }
    }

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

/// What the document editor is open for.
private enum DBDocumentEdit: Identifiable {
    case new
    case edit(id: DBJSON, text: String)

    var id: String { if case .edit(let id, _) = self { id.text() } else { "new" } }
}

/// A collection's documents (MongoData.tsx, Documents): 20 a page, found with a filter and sorted, in
/// the shell's notation; an instance admin inserts, edits and deletes them.
struct DBDocumentsView: View {
    let context: ServiceContext
    let table: DBTable
    let canEdit: Bool
    var back: (() -> Void)?
    private static let pageSize = 20

    @State private var skip = 0
    @State private var draft = ""
    @State private var filter = ""
    @State private var sortDraft = ""
    @State private var sort = ""
    @State private var documents: [DBJSON]?
    @State private var total: Int64 = -1
    @State private var exact = true
    @State private var failure: String?
    @State private var fetching = false
    @State private var nonce = 0
    @State private var editing: DBDocumentEdit?
    @State private var toast: Toast?

    private var editable: Bool { canEdit && table.kind == "table" }

    private struct LoadKey: Hashable { let skip: Int; let filter: String; let sort: String; let nonce: Int }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let back {
                    Button(action: back) { Label("Collections", systemImage: "chevron.left").font(.ui.subheadline.weight(.medium)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.fgMuted)
                }
                header
                finder
                content
                footer
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { nonce += 1 }
        .task(id: LoadKey(skip: skip, filter: filter, sort: sort, nonce: nonce)) { await load() }
        .sheet(item: $editing) { edit in
            switch edit {
            case .new:
                DBDocumentEditor(title: "New document", initial: "{\n  \n}", saveLabel: "Insert") { text in
                    try await write(["op": "insert", "document": text])
                    toast = Toast(text: "Document inserted into \(table.name)")
                }
            case .edit(let id, let text):
                DBDocumentEditor(title: "Edit \(id.shell())", initial: text, saveLabel: "Save") { text in
                    try await write(["op": "replace", "id": id.text(), "document": text])
                    toast = Toast(text: "Document saved")
                }
            }
        }
        .toast($toast)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(Text("\(table.schema).").foregroundStyle(Theme.fgSubtle).fontWeight(.regular))\(table.name)")
                .font(.ui.title3.weight(.semibold))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            if documents != nil, total >= 0 {
                Text("\(exact ? "" : "~")\(DBFormat.count(total)) \(total == 1 ? "document" : "documents")")
                    .font(.ui.footnote.monospacedDigit())
                    .foregroundStyle(Theme.fgMuted)
            }
            if table.kind == "view" { Text("read-only view").font(.ui.footnote).foregroundStyle(Theme.fgSubtle) }
            Spacer(minLength: 4)
            if editable {
                SmallButton(title: "Document", systemImage: "plus") { editing = .new }
            }
        }
    }

    private var finder: some View {
        VStack(spacing: 8) {
            DBSearchField(placeholder: #"Filter, e.g. { status: "active", age: { $gt: 30 } }"#, text: $draft, mono: true, label: "Filter", onSubmit: find)
            HStack(spacing: 8) {
                TextField("Sort, e.g. { _id: -1 }", text: $sortDraft)
                    .submitLabel(.search)
                    .onSubmit(find)
                    .dbField(mono: true)
                    .accessibilityLabel("Sort")
                if !filter.isEmpty || !sort.isEmpty {
                    DBIconButton(systemImage: "xmark", label: "Clear the filter and sort") {
                        draft = ""
                        filter = ""
                        sortDraft = ""
                        sort = ""
                        skip = 0
                    }
                }
                SmallButton(title: "Find", action: find)
            }
        }
    }

    private func find() {
        skip = 0
        filter = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        sort = sortDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder
    private var content: some View {
        if let failure, documents == nil {
            DBErrorBox(message: failure) { nonce += 1 }
        } else if let documents {
            if let failure { DBErrorBox(message: failure) }
            if documents.isEmpty {
                DBNote(text: filter.isEmpty ? "This collection is empty." : "No document matches the filter.", center: true)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(Array(documents.enumerated()), id: \.offset) { _, doc in
                        DBDocumentCard(context: context, table: table, document: doc, editable: editable,
                                       edit: { id, text in editing = .edit(id: id, text: text) },
                                       changed: { message in
                                           toast = Toast(text: message)
                                           nonce += 1
                                       })
                    }
                }
                .opacity(fetching ? 0.7 : 1)
            }
        } else {
            OldSkeletonRows(rows: 6)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let documents, skip > 0 || documents.count == Self.pageSize {
            HStack(spacing: 4) {
                Spacer()
                Text("\(DBFormat.count(skip + 1))–\(DBFormat.count(skip + documents.count))\(total >= 0 ? " of \(DBFormat.count(total))" : "")")
                    .font(.ui.footnote.monospacedDigit())
                    .foregroundStyle(Theme.fgMuted)
                DBIconButton(systemImage: "chevron.left", label: "Previous page") { skip = max(0, skip - Self.pageSize) }
                    .disabled(skip == 0).opacity(skip == 0 ? 0.35 : 1)
                DBIconButton(systemImage: "chevron.right", label: "Next page") { skip += Self.pageSize }
                    .disabled(documents.count < Self.pageSize).opacity(documents.count < Self.pageSize ? 0.35 : 1)
            }
        }
    }

    private func load() async {
        fetching = true
        defer { fetching = false }
        var query = context.query.merging(["table": table.id, "skip": "\(skip)", "limit": "\(Self.pageSize)"]) { $1 }
        if !filter.isEmpty { query["filter"] = filter }
        if !sort.isEmpty { query["sort"] = sort }
        do {
            let page = try DBJSON.parse(try await context.client.dbRaw("GET", "\(context.dbPath)/database/documents", query: query))
            documents = page["documents"]?.array ?? []
            total = Int64(page["total"]?.number ?? -1)
            exact = page["exact"]?.bool ?? true
            failure = nil
        } catch {
            if dbCancelled(error) { return }
            failure = error.localizedDescription
        }
    }

    private func write(_ fields: [String: String]) async throws {
        var body = fields
        body["table"] = table.id
        try await context.client.send("POST", "\(context.dbPath)/database/documents", query: context.query, body: body)
        nonce += 1
    }
}

/// One document (DocumentCard): its _id and fields in the shell's notation, with its actions in a
/// menu. A document too large to list opens on request.
struct DBDocumentCard: View {
    let context: ServiceContext
    let table: DBTable
    let document: DBJSON
    let editable: Bool
    let edit: (DBJSON, String) -> Void
    let changed: (String) -> Void
    @State private var expand: DBExpand = .auto
    @State private var loaded: DBJSON?
    @State private var opening = false
    @State private var confirmDelete = false
    @State private var failure: String?

    private var id: DBJSON { document["_id"] ?? .null }
    private var tooLarge: Double? { document["$serveraTooLarge"]?.number }
    private var full: DBJSON? { loaded ?? (tooLarge == nil ? document : nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("_id: \(id.shell())")
                    .font(.ui.caption.monospaced())
                    .foregroundStyle(Theme.fgMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                DBCopyButton(value: id.idText, label: "Copy the _id")
                Spacer(minLength: 4)
                if full != nil || editable { menu }
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .padding(.vertical, 2)
            Rectangle().fill(Theme.border).frame(height: 1)
            if let full {
                DBJsonTree(value: full.removing("_id"), expand: expand)
                    .id(expand)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
            } else {
                HStack(spacing: 12) {
                    Text("Too large to list (\(String(Int(((tooLarge ?? 0) / 1024).rounded()))) KB).")
                        .font(.ui.footnote)
                        .foregroundStyle(Theme.fgMuted)
                    SmallButton(title: "Open", busy: opening) { Task { await open() } }
                }
                .padding(14)
                if let failure { Text(failure).font(.ui.caption).foregroundStyle(Theme.danger).padding([.horizontal, .bottom], 14) }
            }
        }
        .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
        .confirmationDialog("Delete this document?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Document", role: .destructive) { Task { await remove() } }
        } message: {
            Text("The document \(id.shell()) is removed from \(table.id). A backup is the only way back.")
        }
    }

    private var menu: some View {
        Menu {
            if let full {
                Button(expand == .all ? "Collapse All" : "Expand All", systemImage: expand == .all ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    expand = expand == .all ? .none : .all
                }
                Button("Copy as JSON", systemImage: "doc.on.doc") { UIPasteboard.general.string = full.text(pretty: true) }
                if editable {
                    Button("Edit", systemImage: "pencil") { edit(id, full.text(pretty: true)) }
                }
            }
            if editable {
                Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.ui.subheadline.weight(.semibold))
                .foregroundStyle(Theme.fgMuted)
                .frame(width: 36, height: 32)
                .contentShape(.rect)
        }
        .accessibilityLabel("Document actions")
    }

    private func open() async {
        opening = true
        defer { opening = false }
        do {
            loaded = try DBJSON.parse(try await context.client.dbRaw("GET", "\(context.dbPath)/database/document",
                                                                     query: context.query.merging(["table": table.id, "id": id.text()]) { $1 }))
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func remove() async {
        do {
            try await context.client.send("POST", "\(context.dbPath)/database/documents", query: context.query,
                                          body: ["table": table.id, "op": "delete", "id": id.text()])
            changed("Document deleted")
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// Writes a document as Extended JSON, the form MongoDB reads back exactly; the text is checked
/// before it is sent.
struct DBDocumentEditor: View {
    let title: String
    let initial: String
    let saveLabel: String
    let save: (String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var failure: String?
    @State private var saving = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text(#"Extended JSON: {"$oid": …}, {"$date": …}"#).font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                TextEditor(text: $text)
                    .font(.ui.footnote.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(8)
                    .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.change, lineWidth: 1.5))
                    .onChange(of: text) { failure = nil }
                    .accessibilityLabel("Document")
                if let failure { Text(failure).font(.ui.footnote).foregroundStyle(Theme.danger) }
            }
            .padding(16)
            .background(Theme.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                #if os(macOS)
                // ⌘↵ saves and Esc cancels, even while typing (MongoData.tsx).
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : saveLabel) { Task { await submit() } }
                        .fontWeight(.semibold)
                        .disabled(saving)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("\(saveLabel) (⌘↵)")
                }
                #else
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : saveLabel) { Task { await submit() } }
                        .fontWeight(.semibold)
                        .disabled(saving)
                }
                #endif
            }
        }
        #if os(macOS)
        // A Mac sheet takes its content's size: room to read and write a document.
        .frame(minWidth: 560, idealWidth: 640, minHeight: 420, idealHeight: 520)
        #endif
        .presentationDetents([.large])
        .onAppear {
            text = initial
            focused = true
        }
    }

    private func submit() async {
        do {
            _ = try DBJSON.parse(text)
        } catch {
            failure = "This is not valid JSON: \(error.localizedDescription)"
            return
        }
        saving = true
        defer { saving = false }
        do {
            try await save(text)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
