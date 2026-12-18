import SwiftUI

/// How a tree opens: by depth and size, or every level open or closed (Expand All, Collapse All).
enum DBExpand: Hashable { case auto, all, none }

/// A MongoDB value as a tree (JsonTree.tsx): objects and arrays open and close, values are coloured by
/// kind, typed values in the shell's notation (ObjectId("…")). The first levels open; deeper or long
/// ones start closed and say what they hold. Give it a new id with a new `expand` to reset it.
struct DBJsonTree: View {
    let value: DBJSON
    var expand: DBExpand = .auto

    var body: some View {
        Group {
            if (value.isObject && value.wrapper == nil) || value.array != nil {
                DBJsonEntries(value: value, depth: 0, expand: expand)
            } else {
                DBJsonLeaf(value: value)
            }
        }
        .font(.ui.caption.monospaced())
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DBJsonEntries: View {
    let value: DBJSON
    let depth: Int
    let expand: DBExpand

    private var entries: [(name: String, index: Bool, value: DBJSON)] {
        if let items = value.array { return items.enumerated().map { (String($0.offset), true, $0.element) } }
        return (value.fields ?? []).map { ($0.key, false, $0.value) }
    }

    var body: some View {
        let list = entries
        if list.isEmpty {
            Text(value.array != nil ? "[]" : "{}").foregroundStyle(Theme.fgSubtle)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, entry in
                    DBJsonNode(name: entry.name, index: entry.index, value: entry.value, depth: depth, expand: expand)
                }
            }
        }
    }
}

private struct DBJsonKey: View {
    let name: String
    let index: Bool

    var body: some View {
        Text("\(index ? name : DBJSON.shellKey(name))\(Text(":").foregroundStyle(Theme.fgSubtle))")
            .foregroundStyle(index ? Theme.fgSubtle : Theme.fg)
    }
}

private struct DBJsonNode: View {
    let name: String
    let index: Bool
    let value: DBJSON
    let depth: Int
    let expand: DBExpand
    @State private var open: Bool?

    /// Empty objects and arrays read best inline, as {} and [].
    private var nested: Bool { ((value.isObject && value.wrapper == nil) || value.array != nil) && size > 0 && !DBJsonNode.shortList(value) }
    private var size: Int { value.array?.count ?? value.fields?.count ?? 0 }

    /// A short list of plain values reads best on one line: [ "admin", "billing" ].
    static func shortList(_ value: DBJSON) -> Bool {
        guard let items = value.array, !items.isEmpty else { return false }
        return items.allSatisfy { $0.array == nil && (!$0.isObject || $0.wrapper != nil) } && value.text().count <= 64
    }

    var body: some View {
        if !nested {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                DBJsonKey(name: name, index: index).fixedSize()
                DBJsonLeaf(value: value)
            }
            .padding(.leading, 18)
        } else {
            let isOpen = open ?? (expand == .all || (expand == .auto && depth < 2 && size <= 25))
            let isArray = value.array != nil
            VStack(alignment: .leading, spacing: 2) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { open = !isOpen }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Image(systemName: "chevron.right")
                            .font(.ui.caption2.weight(.semibold))
                            .foregroundStyle(Theme.fgSubtle)
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                            .frame(width: 16)
                        DBJsonKey(name: name, index: index)
                        Text(isArray ? " [" : " {").foregroundStyle(Theme.fgSubtle)
                        if !isOpen {
                            let summary = isArray ? "\(size) \(size == 1 ? "item" : "items")" : "\(size) \(size == 1 ? "field" : "fields")"
                            Text(" … \(isArray ? "]" : "}") ").foregroundStyle(Theme.fgSubtle)
                            Text(summary).font(.ui.caption2).foregroundStyle(Theme.fgSubtle)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(isOpen ? "Close" : "Open") \(name)")
                if isOpen {
                    DBJsonEntries(value: value, depth: depth + 1, expand: expand)
                        .padding(.leading, 9)
                        .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 1).padding(.leading, 7) }
                        .padding(.leading, 0)
                    Text(isArray ? "]" : "}").foregroundStyle(Theme.fgSubtle).padding(.leading, 18)
                }
            }
        }
    }
}

/// A value that does not open: coloured by kind.
struct DBJsonLeaf: View {
    let value: DBJSON
    private static let longText = 280

    var body: some View {
        switch value {
        case .null: Text("null").foregroundStyle(DBSyntax.literal)
        case .bool(let b): Text(b ? "true" : "false").foregroundStyle(DBSyntax.literal)
        case .number(let n): Text(n).foregroundStyle(DBSyntax.number)
        case .string(let s):
            if s.count > Self.longText {
                DBJsonLongText(value: s)
            } else {
                Text(DBJSON.quote(s)).foregroundStyle(DBSyntax.string).textSelection(.enabled)
            }
        case .object(let fields):
            if let w = value.wrapper {
                Text("\(Text(w.name).foregroundStyle(DBSyntax.type))\(Text("(").foregroundStyle(Theme.fgSubtle))\(Text(w.arg).foregroundStyle(w.argKind == .string ? DBSyntax.string : DBSyntax.number))\(Text(")").foregroundStyle(Theme.fgSubtle))")
                    .textSelection(.enabled)
            } else if fields.isEmpty {
                Text("{}").foregroundStyle(Theme.fgSubtle)
            } else {
                Text(value.text())
            }
        case .array(let items):
            if items.isEmpty {
                Text("[]").foregroundStyle(Theme.fgSubtle)
            } else {
                Text(inline(items))
            }
        }
    }

    /// A short list on one line, each value in its colour.
    private func inline(_ items: [DBJSON]) -> AttributedString {
        var out = AttributedString("[ ")
        out.foregroundColor = Theme.fgSubtle
        for (i, item) in items.enumerated() {
            if i > 0 {
                var comma = AttributedString(", ")
                comma.foregroundColor = Theme.fgSubtle
                out += comma
            }
            var part: AttributedString
            switch item {
            case .string(let s):
                part = AttributedString(DBJSON.quote(s)); part.foregroundColor = DBSyntax.string
            case .number(let n):
                part = AttributedString(n); part.foregroundColor = DBSyntax.number
            case .bool, .null:
                part = AttributedString(item.text()); part.foregroundColor = DBSyntax.literal
            default:
                if let w = item.wrapper {
                    part = AttributedString(w.name); part.foregroundColor = DBSyntax.type
                    var arg = AttributedString("(\(w.arg))"); arg.foregroundColor = w.argKind == .string ? DBSyntax.string : DBSyntax.number
                    part += arg
                } else {
                    part = AttributedString(item.text())
                }
            }
            out += part
        }
        var close = AttributedString(" ]")
        close.foregroundColor = Theme.fgSubtle
        return out + close
    }
}

/// A long text shows its start, and all of it on request: one value should not fill the screen.
private struct DBJsonLongText: View {
    let value: String
    @State private var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(all ? DBJSON.quote(value) : String(DBJSON.quote(String(value.prefix(280))).dropLast()) + "…")
                .foregroundStyle(DBSyntax.string)
                .textSelection(.enabled)
            Button(all ? "Show less" : "Show all \(DBFormat.count(value.count)) characters") { all.toggle() }
                .font(.ui.caption2)
                .foregroundStyle(Theme.fgMuted)
                .buttonStyle(.plain)
        }
    }
}
