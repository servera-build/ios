import SwiftUI

/// The tables of a database, or a MongoDB's collections: their names, by schema when there are
/// several. Beside what is open on a laptop, a page of its own on a phone.
struct NamesList: View {
    let label: String
    /// What the field searches, read out: "Search tables".
    let find: String
    let tables: [DBTable]?
    let open: String?
    /// Tables with changes that are not applied yet.
    var edited: Set<String> = []
    /// A pull on a phone reads the names again.
    var reload: () async -> Void = {}
    let choose: (DBTable) -> Void
    @State private var text = ""
    @Environment(\.isWide) private var wide
    @Environment(\.foot) private var foot

    /// From this many names on, a field to find one.
    private static let many = 12

    var body: some View {
        if let tables {
            let wanted = text.trimmingCharacters(in: .whitespaces)
            let found = wanted.isEmpty ? tables : tables.filter { $0.id.localizedCaseInsensitiveContains(wanted) }
            let schemas = found.reduce(into: [String]()) { if !$0.contains($1.schema) { $0.append($1.schema) } }
            let several = Set(tables.map(\.schema)).count > 1
            // Line for line with the grid beside it: a schema stands where that has its names, a table as
            // high as a row.
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(schemas, id: \.self) { schema in
                            if several {
                                Text(schema).type(.caption).foregroundStyle(.fgSubtle).lineLimit(1)
                                    .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4).frame(minHeight: schema == schemas.first ? 40 : 36, alignment: .top)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ForEach(found.filter { $0.schema == schema }) { table in name(table).id(table.id) }
                        }
                        if found.isEmpty { Text("No name matches").type(.body).foregroundStyle(.fgMuted).padding(.horizontal, 14).padding(.vertical, 8) }
                    }
                    // On a phone the names themselves stand at the edge of the page.
                    .padding(.leading, wide ? 20 : 6)
                    .padding(.trailing, wide ? 12 : 6)
                    .padding(.top, wide && !several && tables.count <= Self.many ? 2 : 0)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.immediately)
                #if os(iOS)
                .refreshable { await reload() }
                #endif
                .onAppear { if let open, wide { reader.scrollTo(open) } }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if tables.count > Self.many {
                    FindField(find, text: $text) { if let first = found.first { choose(first) } }.padding(.leading, 20).padding(.trailing, wide ? 12 : 20).padding(.bottom, 8).background(.bg)
                }
            }
            .accessibilityLabel(label)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach([96, 128, 80, 112, 64], id: \.self) { width in Skeleton(width: width).frame(height: wide ? 36 : 44).padding(.horizontal, 14) }
            }
            .padding(.leading, wide ? 20 : 6)
            .padding(.top, wide ? 2 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement()
            .accessibilityLabel("Loading")
        }
    }

    private func name(_ table: DBTable) -> some View {
        let on = table.id == open
        return Button { choose(table) } label: {
            HStack(spacing: 8) {
                Text(table.name).type(.body, .medium).foregroundStyle(on || !wide ? .fg : .fgMuted).truncationMode(.middle)
                if let word = Self.word(table) { Text(word).type(.micro).foregroundStyle(.fgSubtle).fixedSize() }
                Spacer(minLength: 0)
                if edited.contains(table.id) { Dot(.change, label: "Changed") }
            }
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: wide ? 36 : 44)
        }
        .buttonStyle(NameStyle(on: on))
        .help(table.name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("name-\(table.name)")
    }

    private static func word(_ table: DBTable) -> String? {
        switch table.kind {
        case "view", "materialized": "view"
        case "foreign": "foreign"
        default: nil
        }
    }
}

/// A name in a list beside what it opens.
struct NameStyle: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View { Name(configuration: configuration, on: on) }

    private struct Name: View {
        let configuration: Configuration
        let on: Bool
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background { if on || configuration.isPressed { Capsule().fill(.surface2) } else if hovered { Capsule().fill(.bgSubtle) } }
                .contentShape(.capsule)
                .onHover { hovered = $0 }
        }
    }
}

/// A field that narrows the list under it. It says "Search": what is searched stands under it, and its
/// label tells whoever hears it.
struct FindField: View {
    let label: String
    let prompt: String
    @Binding var text: String
    /// Return opens the first that was found.
    var enter: (() -> Void)?
    @FocusState private var focused: Bool

    init(_ label: String, prompt: String = "Search", text: Binding<String>, enter: (() -> Void)? = nil) {
        self.label = label
        self.prompt = prompt
        _text = text
        self.enter = enter
    }

    var body: some View {
        HStack(spacing: 10) {
            Icon(.search, size: 16).foregroundStyle(.fgSubtle).accessibilityHidden(true)
            TextField(label, text: $text, prompt: Text(prompt).foregroundStyle(.fgSubtle))
                .textFieldStyle(.plain)
                .type(.body)
                .foregroundStyle(.fg)
                .focused($focused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                #endif
                .onSubmit { enter?() }
                .onKeyPress(.escape) {
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }
            if !text.isEmpty {
                Button { text = "" } label: { Icon(.x, size: 14).foregroundStyle(.fgMuted).frame(width: 28, height: 28) }.buttonStyle(QuietRound()).accessibilityLabel("Clear").padding(.trailing, -8)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: Size.button)
        .contentShape(.capsule)
        .onTapGesture { focused = true }
        .background(focused ? .bg : .field, in: .capsule)
        .overlay { if focused { Capsule().strokeBorder(.fg, lineWidth: 1.5) } }
    }
}

/// The names on the left, what is open on the right; on a phone one of the two.
struct DataSplit<Names: View, Content: View>: View {
    let pushed: Bool
    var width: CGFloat = 232
    @ViewBuilder var names: Names
    @ViewBuilder var content: Content
    @Environment(\.isWide) private var wide

    var body: some View {
        if wide {
            HStack(spacing: 0) {
                names.frame(width: width)
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if pushed { content } else { names }
    }
}

/// Rows on their way: the lines of a grid, and a word or two in each.
struct WaitingRows: View {
    var count = 28
    @Environment(\.isWide) private var wide

    var body: some View {
        // As many as fit: what does not is cut, and takes no room.
        Color.clear.overlay(alignment: .top) { rows }.clipped()
            .accessibilityElement()
            .accessibilityLabel("Loading")
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                HStack(spacing: 48) {
                    Skeleton(width: 24)
                    Skeleton(width: [144, 176, 120, 160][i % 4])
                    if wide { Skeleton(width: [96, 72, 112][i % 3]); Skeleton(width: [64, 88][i % 2]) }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, wide ? 48 : 20)
                .frame(height: wide ? 36 : 44)
                .overlay(alignment: .bottom) { Hairline() }
            }
        }
        .padding(.top, wide ? 36 : 44)
    }
}
