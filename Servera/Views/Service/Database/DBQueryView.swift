import SwiftUI

/// A query's answer, by engine.
private enum DBQueryResult {
    case sql(DBResultSet)
    case mongo(DBJSON, more: Bool)
    case redis(String)
}

/// A query, a mongosh expression or a Redis command, and its result (QueryView.tsx). Read-only unless
/// Allow Writes is on: the database refuses a change rather than Servera guessing what a statement
/// does. With writes on, the editor wears the change colour and a backup is one tap away.
struct DBQueryView: View {
    let context: ServiceContext
    let engine: String
    let canEdit: Bool
    @State private var text = ""
    @State private var write = false
    @State private var history: [String] = []
    @State private var databases: [String] = []
    @State private var database = ""
    @State private var running = false
    @State private var took: Int?
    @State private var result: DBQueryResult?
    @State private var failure: String?
    @State private var backingUp = false
    @State private var toast: Toast?
    @FocusState private var focused: Bool

    private struct Editor { let label: String; let rows: Int; let first: String; let placeholder: String }

    private var editor: Editor {
        switch engine {
        case "postgres": Editor(label: "SQL", rows: 6, first: "select * from information_schema.tables limit 20",
                                placeholder: "select * from users where email like $$%@example.com$$")
        case "mysql": Editor(label: "SQL", rows: 6, first: "show tables", placeholder: "select * from users where email like '%@example.com'")
        case "mongo": Editor(label: "Expression", rows: 4, first: "db.getCollectionNames()",
                             placeholder: #"db.users.find({ email: /@example\.com$/ }).sort({ createdAt: -1 })"#)
        default: Editor(label: "Command", rows: 2, first: "INFO keyspace", placeholder: "HGETALL user:1")
        }
    }

    private var db: String { databases.contains(database) ? database : databases.first ?? "test" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                editorCard
                if let failure { DBErrorBox(message: failure) }
                if let result, !running { answer(result) }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .task(id: context.service.id) {
            history = DBMemory.history(context)
            if text.isEmpty { text = history.first ?? editor.first }
            database = DBMemory.database(context) ?? ""
            if engine == "mongo", let list: [String] = try? await context.client.get("\(context.dbPath)/database/databases", query: context.query) {
                databases = list
            }
        }
        .toast($toast)
    }

    private var editorCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(editor.placeholder)
                        .font(.ui.callout.monospaced())
                        .foregroundStyle(Theme.fgSubtle)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .font(.ui.callout.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .frame(height: CGFloat(editor.rows) * 21 + 24)
                    .accessibilityLabel(editor.label)
            }
            Rectangle().fill(Theme.border).frame(height: 1)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if engine == "mongo" { databasePicker }
                    Spacer(minLength: 4)
                    if !history.isEmpty { historyMenu }
                    SmallButton(title: "Run", systemImage: "play.fill", primary: true, busy: running) { run() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if canEdit {
                    HStack(spacing: 10) {
                        Toggle(isOn: $write) {
                            Text(write ? "Writes allowed" : "Read-only")
                                .font(.ui.footnote.weight(write ? .medium : .regular))
                                .foregroundStyle(write ? Theme.change : Theme.fgMuted)
                        }
                        .toggleStyle(.switch)
                        .tint(Theme.change)
                        .fixedSize()
                        .accessibilityLabel("Allow writes")
                        Spacer(minLength: 4)
                        if write {
                            Button { Task { await backUp() } } label: {
                                HStack(spacing: 5) {
                                    if backingUp { ProgressView().controlSize(.mini) } else { Image(systemName: "archivebox") }
                                    Text("Back Up First")
                                }
                                .font(.ui.footnote.weight(.medium))
                                .foregroundStyle(Theme.fg)
                            }
                            .buttonStyle(.plain)
                            .disabled(backingUp)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(write ? Theme.change : Theme.border, lineWidth: write ? 1.5 : 1))
        .animation(.snappy(duration: 0.2), value: write)
        .sensoryFeedback(.impact(weight: .light), trigger: write)
    }

    private var databasePicker: some View {
        Menu {
            Picker("Database", selection: Binding(get: { db }, set: { database = $0; DBMemory.setDatabase($0, context) })) {
                ForEach(databases.isEmpty ? [db] : databases, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            HStack(spacing: 5) {
                Text("db").foregroundStyle(Theme.fgMuted)
                Text(db).font(.ui.footnote.monospaced()).foregroundStyle(Theme.fg)
                Image(systemName: "chevron.up.chevron.down").font(.ui.caption2).foregroundStyle(Theme.fgSubtle)
            }
            .font(.ui.footnote)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Theme.surface3, in: .rect(cornerRadius: Theme.control))
        }
        .accessibilityLabel("Database")
    }

    private var historyMenu: some View {
        Menu {
            ForEach(history, id: \.self) { q in
                Button { text = q } label: { Text(q).font(.ui.footnote.monospaced()) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "clock.arrow.circlepath")
                Text("History")
            }
            .font(.ui.subheadline.weight(.medium))
            .foregroundStyle(Theme.fg)
            .padding(.horizontal, 10)
            .frame(height: 34)
        }
    }

    @ViewBuilder
    private func answer(_ r: DBQueryResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(summary(r)).font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fgMuted).padding(.horizontal, 4)
            switch r {
            case .sql(let set):
                if !set.columns.isEmpty {
                    DBGrid(columns: set.columns.map { DBGridColumn(name: $0) }, rows: set.rows,
                           cut: Set((set.cut ?? []).compactMap { $0.count == 2 ? "\($0[0]):\($0[1])" : nil }))
                }
            case .mongo(let value, _):
                if let docs = value.array, !docs.isEmpty, docs.allSatisfy(\.isObject) {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(docs.enumerated()), id: \.offset) { _, doc in
                            DBJsonTree(value: doc)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 10)
                                .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
                                .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
                        }
                    }
                } else {
                    DBJsonTree(value: value)
                        .padding(12)
                        .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
                }
            case .redis(let reply):
                ScrollView(.horizontal) {
                    Text(reply).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled).padding(14)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: Theme.card))
            }
        }
    }

    private func summary(_ r: DBQueryResult) -> String {
        var s: String
        switch r {
        case .sql(let set):
            s = set.status.flatMap { $0.isEmpty ? nil : $0 } ?? "\(DBFormat.count(set.rows.count)) \(set.rows.count == 1 ? "row" : "rows")"
        case .mongo(let value, let more):
            if let items = value.array {
                s = "\(DBFormat.count(items.count)) \(items.count == 1 ? "document" : "documents")\(more ? ", the first 200: add a filter or .limit() for the rest" : "")"
            } else {
                s = "Result"
            }
        case .redis:
            s = "Reply"
        }
        if let took { s += " · \(took) ms" }
        if case .sql(let set) = r, set.truncated == true { s += " · shortened: the result is larger than the app takes, add a LIMIT" }
        return s
    }

    private func run() {
        let q = text
        guard !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !running else { return }
        focused = false
        Task {
            running = true
            defer { running = false }
            let started = Date()
            var body: [String: DBJSONValue] = ["query": .s(q), "write": .b(write)]
            if engine == "mongo" { body["database"] = .s(db) }
            do {
                let data = try await context.client.dbRaw("POST", "\(context.dbPath)/database/query", query: context.query,
                                                          body: try JSONEncoder().encode(body))
                let json = try DBJSON.parse(data)
                if json["columns"] != nil {
                    result = .sql(try APIClient.jsonDecoder.decode(DBResultSet.self, from: data))
                } else if let value = json["result"] {
                    result = .mongo(value, more: json["more"]?.bool ?? false)
                } else {
                    result = .redis(json["text"]?.string ?? (json["reply"] ?? .null).text(pretty: true))
                }
                took = Int(Date().timeIntervalSince(started) * 1000)
                failure = nil
                DBMemory.remember(q, context)
                history = DBMemory.history(context)
            } catch {
                result = nil
                failure = error.localizedDescription
            }
        }
    }

    private func backUp() async {
        backingUp = true
        defer { backingUp = false }
        do {
            try await context.client.post("\(context.dbPath)/backups", query: context.query)
            toast = Toast(text: "Backup started: it shows in Backups")
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}
