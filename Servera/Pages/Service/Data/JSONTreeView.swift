import SwiftUI

/// A value as a tree: objects and arrays open and close, values are coloured by kind, and typed ones
/// stand in MongoDB's notation. The first levels open; deeper or long ones start closed and say what
/// they hold.
struct JSONTree: View {
    enum Expand { case auto, all, none }
    let value: DBJSON
    var expand = Expand.auto

    init(_ value: DBJSON, expand: Expand = .auto) {
        self.value = value
        self.expand = expand
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let entries = value.entries { JSONEntries(entries: entries, list: value.array != nil, depth: 0, expand: expand) } else { JSONLeaf(value: value) }
        }
        .type(.caption, mono: true)
        .lineSpacing(4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension DBJSON {
    /// What an object or an array holds, one after the other; nil for a plain or typed value.
    var entries: [DBJSONField]? {
        if let fields { return wrapper == nil ? fields : nil }
        return array.map { $0.enumerated().map { DBJSONField(key: "\($0.offset)", value: $0.element) } }
    }

    /// A short list of plain values reads best on one line: [ "admin", "billing" ].
    var isShortList: Bool {
        guard let array, !array.isEmpty, array.allSatisfy({ $0.array == nil && ($0.fields == nil || $0.wrapper != nil) }) else { return false }
        return array.reduce(0) { $0 + $1.text().count + 2 } <= 64
    }
}

private struct JSONEntries: View {
    let entries: [DBJSONField]
    let list: Bool
    let depth: Int
    let expand: JSONTree.Expand
    /// A list of thousands shows its beginning first.
    @State private var shown = 200

    var body: some View {
        if entries.isEmpty {
            Text(verbatim: list ? "[]" : "{}").foregroundStyle(.fgSubtle)
        } else {
            ForEach(Array(entries.prefix(shown).enumerated()), id: \.offset) { _, entry in
                JSONNode(name: entry.key, list: list, value: entry.value, depth: depth, expand: expand)
            }
            if entries.count > shown {
                Button("Show \(Format.count(min(1000, entries.count - shown))) More") { shown += 1000 }.buttonStyle(.plain).type(.micro, .medium).foregroundStyle(.fgMuted).padding(.leading, 18).padding(.vertical, 4)
            }
        }
    }
}

private struct JSONNode: View {
    let name: String
    let list: Bool
    let value: DBJSON
    let depth: Int
    let expand: JSONTree.Expand
    @State private var open: Bool

    init(name: String, list: Bool, value: DBJSON, depth: Int, expand: JSONTree.Expand) {
        self.name = name
        self.list = list
        self.value = value
        self.depth = depth
        self.expand = expand
        _open = State(initialValue: expand == .all || (expand == .auto && depth < 2 && (value.entries?.count ?? 0) <= 25))
    }

    private var key: Text { Text(verbatim: list ? name : DBJSON.shellKey(name)).foregroundStyle(list ? .fgSubtle : .fg) + Text(verbatim: ":").foregroundStyle(.fgSubtle) }

    var body: some View {
        if let entries = value.entries, !entries.isEmpty, !value.isShortList {
            let inner = value.array != nil
            VStack(alignment: .leading, spacing: 0) {
                Button { withAnimation(.surface) { open.toggle() } } label: {
                    HStack(spacing: 2) {
                        Icon(.chevronRight, size: 14).foregroundStyle(.fgSubtle).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 16)
                        (key + Text(verbatim: inner ? " [" : " {").foregroundStyle(.fgSubtle)
                            + Text(verbatim: open ? "" : inner ? " … ]" : " … }").foregroundStyle(.fgSubtle)).lineLimit(1)
                        if !open { Text(Format.plural(entries.count, inner ? "item" : "field")).type(.micro).foregroundStyle(.fgSubtle).padding(.leading, 4) }
                    }
                    .padding(.vertical, 2)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name), \(Format.plural(entries.count, inner ? "item" : "field"))")
                .accessibilityValue(open ? "Open" : "Closed")
                if open {
                    JSONEntries(entries: entries, list: inner, depth: depth + 1, expand: expand)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 18)
                        .overlay(alignment: .leading) { Rectangle().fill(.border).frame(width: 1).padding(.leading, 7.5) }
                    Text(verbatim: inner ? "]" : "}").foregroundStyle(.fgSubtle).padding(.leading, 18).padding(.vertical, 2)
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                key.fixedSize()
                JSONLeaf(value: value)
            }
            .padding(.leading, 18)
            .padding(.vertical, 2)
        }
    }
}

/// A value that does not open.
private struct JSONLeaf: View {
    let value: DBJSON
    @State private var all = false
    private static let long = 280

    var body: some View {
        if case .string(let text) = value, text.count > Self.long {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: all ? DBJSON.quote(text) : String(DBJSON.quote(String(text.prefix(Self.long))).dropLast()) + "…").foregroundStyle(.syntaxString).textSelection(.enabled)
                Button(all ? "Show Less" : "Show All \(Format.count(text.count)) Characters") { all.toggle() }.buttonStyle(.plain).type(.micro, .medium).foregroundStyle(.fgMuted)
            }
        } else {
            Self.text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    static func text(_ value: DBJSON) -> Text {
        func plain(_ text: String, _ ink: Ink) -> Text { Text(verbatim: text).foregroundStyle(ink) }
        switch value {
        case .null: return plain("null", .syntaxLiteral)
        case .bool(let bool): return plain(bool ? "true" : "false", .syntaxLiteral)
        case .number(let number): return plain(number, .syntaxNumber)
        case .string(let string): return plain(DBJSON.quote(string), .syntaxString)
        case .array(let items):
            if items.isEmpty { return plain("[]", .fgSubtle) }
            return items.enumerated().reduce(plain("[ ", .fgSubtle)) { $0 + ($1.offset > 0 ? plain(", ", .fgSubtle) : Text(verbatim: "")) + text($1.element) } + plain(" ]", .fgSubtle)
        case .object(let fields):
            // How many bits a number has shows where it is written, not where it is read.
            if fields.count == 1, fields[0].key == "$numberLong", let long = fields[0].value.string { return plain(long, .syntaxNumber) }
            guard let wrapper = value.wrapper else { return plain(fields.isEmpty ? "{}" : value.shell(), .fgSubtle) }
            return plain(wrapper.name, .syntaxType) + plain("(", .fgSubtle) + plain(wrapper.arg, wrapper.argKind == .string ? .syntaxString : .syntaxNumber) + plain(")", .fgSubtle)
        }
    }
}
