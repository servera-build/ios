import SwiftUI

/// Query: a statement, a mongosh expression or a Redis command, and what it answers. The database
/// itself refuses a change until Allow writes is on; then the editor is outlined in blue.
struct QueryPage: View {
    let scene: DataScene
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @Environment(\.foot) private var foot
    @Environment(\.dynamicTypeSize) private var size
    @State private var before = false
    @State private var saving: SavedFile?

    #if os(macOS)
    private static let types = true
    #else
    // A keyboard that slides up unasked covers half the page.
    private static let types = false
    #endif

    private var query: QueryDesk { scene.desk.query }
    private var heights: ClosedRange<CGFloat> {
        // Very large type has a few words in a line, and what is wrong stands among them.
        if size.isAccessibilitySize { return 72...440 }
        return scene.desk.engine == "redis" ? 24...160 : wide ? 96...360 : 72...220
    }

    var body: some View {
        @Bindable var query = query
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                CodeField(text: $query.shown, kind: query.kind, label: "Query", prompt: query.hint, handle: query.editor, refusal: query.problem,
                          heights: heights, focusesFirst: Self.types, completions: query.completions, onSelect: { query.selecting = $0 }, onKey: { key in
                    guard key == .run else { return false }
                    Task { await query.submit() }
                    return true
                })
                .padding(.horizontal, wide ? 28 : 16)
                .padding(.top, wide ? 20 : 16)
                tools
            }
            .onPane()
            .overlay {
                if query.write { RoundedRectangle(cornerRadius: Corner.card, style: .continuous).strokeBorder(.change, lineWidth: 1.5) }
            }
            .animation(.surface, value: query.write)
            .padding(.horizontal, 20)
            // Where its place in the text is known, it stands there.
            if let problem = query.problem, problem.at == nil { said(problem).padding(.horizontal, wide ? 48 : 36).padding(.top, 16) }
            QueryAnswer(scene: scene).padding(.top, 8).opacity(query.running ? 0.5 : 1).animation(.surface, value: query.running)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .task { await query.loadDatabases() }
        .fileExporter(isPresented: Binding { saving != nil } set: { if !$0 { saving = nil } }, document: saving, contentType: .data, defaultFilename: saving?.name) { result in
            if case .success = result, query.cutShort { toasts.show("File downloaded: \(QueryDesk.cut)", tone: .neutral) }
        }
    }

    private func said(_ problem: Refusal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(problem.text).foregroundStyle(.danger)
            if let more = problem.more ?? (problem.writes ? scene.admin ? "Turn on Allow writes to run it." : "Only an admin of the project can change data." : nil) {
                Text(more).foregroundStyle(.fgMuted)
            }
        }
        .type(.caption)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .transition(.opacity)
    }

    private var tools: some View {
        // On a phone what is said about the answer has a line of its own.
        VStack(alignment: .leading, spacing: 0) {
            if !wide { HStack(spacing: 4) { afterwards }.padding(.top, 8) }
            if wide { HStack(spacing: 4) { allowing; asking }.frame(minHeight: 60) } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { allowing; asking }.frame(minHeight: 60)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 4) { allowing }.padding(.top, 8)
                        HStack(spacing: 4) { asking }.padding(.vertical, 8)
                    }
                }
            }
            if query.write, !wide { backUp.padding(.leading, -16).padding(.bottom, 8) }
        }
        .padding(.leading, wide ? 28 : 16)
        .padding(.trailing, 12)
    }

    @ViewBuilder
    private var allowing: some View {
        if scene.admin {
            @Bindable var query = query
            Toggle(isOn: $query.write) { EmptyView() }.toggleStyle(.design).accessibilityLabel("Allow writes").padding(.trailing, 6)
            Text("Allow writes").type(.caption, .medium).foregroundStyle(.fg).fixedSize().onTapGesture { query.write.toggle() }.accessibilityHidden(true).padding(.trailing, 8)
        }
    }

    @ViewBuilder
    private var asking: some View {
        if query.databases.count > 1, let database = query.database {
            PickerButton("Database", selection: Binding { database } set: { query.choose($0) }, options: query.databases.map { ($0, $0) }).frame(maxWidth: 160, alignment: .leading).fixedSize()
        }
        if query.write, wide { backUp }
        Spacer(minLength: 0)
        if wide { afterwards }
        if !query.history.isEmpty {
            IconButton(.history, "History") { before = true }
                .modifier(HistoryCard(open: $before, wide: wide, history: query.history, lang: query.kind == .sql ? .sql : query.kind == .redis ? .shell : .mongo) { query.shown = $0; query.editor.focus() })
        }
        // It works whoever asked: Health runs a statement here too.
        Button {
            if !wide { query.editor.blur() }
            Task { await query.submit() }
        } label: {
            HStack(spacing: 8) {
                if query.running { Spinner(size: 14) }
                Text(query.selecting ? "Run Selection" : "Run")
            }
        }
        .buttonStyle(.pill(.primary))
        .environment(\.isWorking, query.running)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(query.running || query.shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .padding(.leading, 4)
    }

    private var backUp: some View {
        WorkButton("Back Up First", .ghost, done: "Backup Started") {
            struct Kind: Encodable, Sendable { let kind = "logical" }
            try await scene.desk.client.send("POST", "\(scene.desk.path)/backups", query: scene.desk.environment, body: Kind())
        }
    }

    @ViewBuilder
    private var afterwards: some View {
        if query.answer != nil, !query.running {
            if case .done = query.answer { DrawnCheck(size: 14).foregroundStyle(.success).id(query.run).padding(.leading, wide ? 8 : 0).padding(.trailing, wide ? -4 : 2) }
            Text(query.words).type(.caption).foregroundStyle(.fgMuted).monospacedDigit().lineLimit(1).padding(.horizontal, wide ? 8 : 0)
            if !wide { Spacer(minLength: 0) }
            if case .documents = query.answer { ShapeButton(desk: scene.desk) }
            if case .rows(let set) = query.answer, !set.rows.isEmpty {
                IconButton(.download, "Download as CSV") { saving = SavedFile(data: Data(query.csv.utf8), name: "result.csv") }
            }
        }
    }
}

/// What was asked here before, the latest first.
private struct HistoryCard: ViewModifier {
    @Binding var open: Bool
    let wide: Bool
    let history: [String]
    let lang: Syntax.Lang
    let choose: (String) -> Void

    func body(content: Content) -> some View {
        if wide {
            content.popover(isPresented: $open, arrowEdge: .bottom) {
                HistoryList(history: history, lang: lang, height: 380) { open = false; choose($0) }.padding(8).frame(width: 460).environment(\.ground, .over)
                    .presentationBackground { Rectangle().fill(.surface).environment(\.ground, .over) }
            }
        } else {
            content.dialog(isPresented: $open) { DialogFrame("History") { HistoryList(history: history, lang: lang, height: 420) { open = false; choose($0) }.padding(.horizontal, -12) } }
        }
    }
}

private struct HistoryList: View {
    let history: [String]
    let lang: Syntax.Lang
    let height: CGFloat
    let choose: (String) -> Void
    @State private var text = ""
    @State private var tall: CGFloat = 100

    var body: some View {
        let found = history.filter { text.isEmpty || $0.localizedCaseInsensitiveContains(text) }
        VStack(spacing: 6) {
            if history.count > 12 { FindField("Search queries", text: $text).padding(.horizontal, 4) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(found, id: \.self) { query in
                        Button { choose(query) } label: {
                            CodeText(query.swapping(#"\s+"#, " "), lang).type(.caption, mono: true).foregroundStyle(.fg).lineLimit(1)
                                .padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: Size.target > 40 ? 44 : 36)
                        }
                        .buttonStyle(NameStyle(on: false))
                        .help(query)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
            }
            .frame(height: min(height, tall))
            if found.isEmpty { Text("No query matches").type(.body).foregroundStyle(.fgMuted).padding(8) }
        }
    }
}

/// What a query answered.
private struct QueryAnswer: View {
    let scene: DataScene
    @Environment(\.isWide) private var wide
    @Environment(\.foot) private var foot
    @Environment(Toasts.self) private var toasts

    private var query: QueryDesk { scene.desk.query }

    var body: some View {
        switch query.answer {
        case .rows:
            DataGrid(content, handle: query.handle, foot: wide ? 24 : foot + 60)
                .overlay { if query.rows.isEmpty { EmptyState("No rows") } }
                .ignoresSafeArea(edges: .bottom)
                #if os(iOS)
                .sheet(item: wide ? .constant(nil) : Binding { query.reading.map(Reading.init) } set: { query.reading = $0?.index }) { _ in ResultRow(query: query).modifier(TallSheet()) }
                #endif
        case .documents(let docs, _): DocumentAnswer(scene: scene, docs: docs)
        case .plan(let text), .text(let text): reading { CodeText(text, .value).type(.caption, mono: true).lineSpacing(4).foregroundStyle(.fg).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
        case .value(let value): reading { JSONTree(value).padding(.leading, value.entries?.isEmpty == false ? -18 : 0) }
        case .done, nil: Color.clear
        }
    }

    private func reading(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView { content().padding(.horizontal, wide ? 48 : 36).padding(.vertical, 12) }
    }

    private var content: GridContent {
        GridContent(label: "Result", columns: query.look, count: query.rows.count, row: { query.rows.indices.contains($0) ? query.rows[$0] : nil }, top: query.run,
                    menu: { spot in
                        if spot.to != nil { return [.item("Copy \(Format.plural(spot.span.count, "Row"))") { copy(spot) }] }
                        return [.item("Copy Value") { copy(spot) }, .item("Copy as JSON") { said(query.json(spot.row), "Row", cut: !query.rows[spot.row].cut.isEmpty) }, .item("Open Row") { query.reading = spot.row }]
                    }, onOpen: { query.reading = $0 }, onCopy: copy)
    }

    private func said(_ text: String, _ what: String, cut: Bool) {
        Clipboard.copy(text)
        toasts.show("\(what) copied\(cut ? ": \(QueryDesk.cut)" : "")")
    }

    private func copy(_ spot: GridSpot) {
        if spot.to != nil {
            let some = query.rows[spot.span]
            said(RowText.sheet(query.look.map(\.name), some.map { $0.cells.map(\.written) }), Format.plural(some.count, "row"), cut: some.contains { !$0.cut.isEmpty })
        } else if let value = query.rows[spot.row].cells[spot.col].written { said(value, "Value", cut: query.rows[spot.row].cut.contains(spot.col)) }
    }
}

/// A row of an answer, read whole.
struct ResultRow: View {
    let query: QueryDesk
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    var body: some View {
        if let index = query.reading, query.rows.indices.contains(index) {
            RowPage(context: "Result", title: "Row \(index + 1)", columns: query.look, row: query.rows[index],
                    step: { by in query.rows.indices.contains(index + by) ? { query.reading = index + by } : nil },
                    menu: [.item("Copy as JSON") { Clipboard.copy(query.json(index)); toasts.show("Row copied\(query.rows[index].cut.isEmpty ? "" : ": \(QueryDesk.cut)")") }]) {
                query.reading = nil
                if wide { query.handle.select(GridSpot(row: index, col: 0)) }
            }
        }
    }
}

struct ResultOver: View {
    let desk: DataDesk

    var body: some View {
        let query = desk.query
        ZStack {
            if query.reading != nil {
                if case .documents(let docs, _) = query.answer { AnswerDocument(query: query, docs: docs).background(.bg).transition(.opacity) }
                else { ResultRow(query: query).background(.bg).transition(.opacity) }
            }
        }
        .animation(.surface, value: query.reading == nil)
    }
}
