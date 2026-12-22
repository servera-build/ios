import Foundation

// MongoDB's documents as the grid shows them, and the conditions its headers write into the filter.

extension DBJSON {
    /// What MongoDB calls the type of a value.
    var bson: String {
        switch self {
        case .null: return "null"
        case .number(let n): return n.contains { ".eE".contains($0) } ? "double" : "int"
        case .bool: return "bool"
        case .array: return "array"
        case .string: return "string"
        case .object(let fields):
            let known = ["$oid": "objectId", "$date": "date", "$numberDecimal": "decimal", "$numberLong": "long", "$binary": "binData", "$uuid": "uuid", "$regularExpression": "regex", "$timestamp": "timestamp"]
            return wrapper == nil ? "object" : known[fields[0].key] ?? "object"
        }
    }

    /// As one pastes it: an ObjectId's hex, a date's time, a text as it is, the rest in the shell's notation.
    var plain: String {
        if let string { return string }
        if let fields, fields.count == 1, ["$oid", "$numberDecimal", "$numberLong", "$uuid", "$date"].contains(fields[0].key), let text = fields[0].value.string { return text }
        return shellLine
    }

    /// The shell's notation on one line.
    var shellLine: String {
        switch self {
        case .array(let items): return items.isEmpty ? "[]" : "[ \(items.map(\.shellLine).joined(separator: ", ")) ]"
        case .object(let fields):
            if let wrapper { return "\(wrapper.name)(\(wrapper.arg))" }
            return fields.isEmpty ? "{}" : "{ \(fields.map { "\(Self.shellKey($0.key)): \($0.value.shellLine)" }.joined(separator: ", ")) }"
        default: return text()
        }
    }

    /// A document over the server's limit comes as its _id and its size.
    var tooLarge: Double? { self["$serveraTooLarge"]?.number }
    var documentID: String { (self["_id"] ?? .null).text() }
}

enum DocumentTable {
    private static let numbers: Set<String> = ["int", "long", "double", "decimal"]

    static func kind(_ type: String) -> ValueKind {
        if numbers.contains(type) { return .number }
        return switch type { case "bool": .boolean; case "date": .time; case "string": .text; case "object", "array": .json; default: .other }
    }

    /// The fields of these documents as columns, in the order they first appear, and the documents as rows.
    static func of(_ docs: [DBJSON]) -> ([GridColumn], [DataRow]) {
        var names: [String] = [], types: [String: String] = [:], longest: [String: Int] = [:]
        for doc in docs {
            for field in doc.fields ?? [] where field.key != "$serveraTooLarge" {
                let type = field.value.bson
                if let known = types[field.key] {
                    if known == "null" { types[field.key] = type } else if type != "null", known != type { types[field.key] = numbers.contains(known) && numbers.contains(type) ? "double" : "mixed" }
                } else {
                    names.append(field.key)
                    types[field.key] = type
                }
                longest[field.key] = max(longest[field.key] ?? 4, min(400, field.value.plain.count))
            }
        }
        let columns = names.map { GridColumn(name: $0, type: types[$0], kind: kind(types[$0] ?? ""), longest: longest[$0] ?? 4) }
        let rows = docs.enumerated().map { at, doc in
            let held = (doc.fields ?? []).reduce(into: [String: DBJSON]()) { $0[$1.key] = $1.value }
            return DataRow(id: "\(at) \(doc.documentID)", cells: names.map { held[$0].map { $0 == .null ? .none : .text($0.plain) } ?? .none },
                           blank: names.enumerated().map { i, name in held[name] == .null ? "null" : i == 1 ? doc.tooLarge.map(Format.bytes) ?? "" : "" })
        }
        return (columns, rows)
    }

    // MARK: The filter

    /// What was typed, as a filter: the braces may be left out, and an ObjectId alone looks for its document.
    static func filter(_ typed: String) -> String {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.has("^[0-9a-fA-F]{24}$") { return "{ _id: ObjectId(\"\(text)\") }" }
        return text.isEmpty || text.has(#"^\{\s*\}$"#) ? "" : text.hasPrefix("{") ? text : "{ \(text) }"
    }

    static func iso(_ date: Date) -> String { date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)) }

    static func date(_ text: String) -> Date? {
        for style in [Date.ISO8601FormatStyle(includingFractionalSeconds: true), .init()] { if let date = try? style.parse(text) { return date } }
        for format in ["yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "yyyy"] {
            let reader = DateFormatter()
            reader.locale = Locale(identifier: "en_US_POSIX")
            reader.timeZone = format == "yyyy-MM-dd" ? .gmt : .current
            reader.dateFormat = format
            if let date = reader.date(from: text) { return date }
        }
        return nil
    }

    /// A text from a form as a value of the field's type, in the shell's notation.
    private static func literal(_ text: String, _ type: String) -> String {
        if numbers.contains(type) || type == "mixed" {
            if text.has(#"^-?\d+$"#), Int64(text).map({ $0.magnitude > 9_007_199_254_740_991 }) ?? true { return "NumberLong(\"\(text)\")" }
            if text.has(#"^-?(\d+|\d*\.\d+)$"#) { return text }
        }
        if type == "bool", text == "true" || text == "false" { return text }
        if type == "date", let date = date(text) { return "ISODate(\"\(iso(date))\")" }
        if type == "objectId", text.has("^[0-9a-fA-F]{24}$") { return "ObjectId(\"\(text)\")" }
        return type == "uuid" ? "UUID(\(DBJSON.quote(text)))" : DBJSON.quote(text)
    }

    /// One condition on a field of this type: `{ $gt: 5 }`.
    static func condition(_ f: DBFilter, _ type: String) -> String {
        let v = f.v ?? ""
        return switch f.op {
        case "eq": literal(v, type)
        case "neq": "{ $ne: \(literal(v, type)) }"
        case "gt": "{ $gt: \(literal(v, type)) }"
        case "lt": "{ $lt: \(literal(v, type)) }"
        case "contains": "/\(v.swapping(#"([.*+?^${}()|\[\]\\/])"#, #"\\$1"#))/i"
        case "null": "null"
        default: "{ $ne: null }"
        }
    }

    /// The filter with this condition too. A field has one: another takes its place, but more than and
    /// less than go together.
    static func with(_ filter: String, _ field: String, _ value: String) -> String {
        let name = DBJSON.shellKey(field)
        guard let pairs = pairs(filter) else { return "{ $and: [\(filter.trimmingCharacters(in: .whitespaces)), { \(name): \(value) }] }" }
        guard let at = pairs.firstIndex(where: { $0.name == field }) else { return "{ \((pairs.map(\.text) + ["\(name): \(value)"]).joined(separator: ", ")) }" }
        let old = Self.pairs(pairs[at].value), next = Self.pairs(value)
        func ranges(_ all: [Pair]?) -> Bool { all?.isEmpty == false && all!.allSatisfy { $0.name.has(#"^\$[gl]te?$"#) } }
        var both = value
        if ranges(old), ranges(next), let old, let next {
            both = "{ \((old.filter { p in !next.contains { $0.name.prefix(3) == p.name.prefix(3) } } + next).map(\.text).joined(separator: ", ")) }"
        }
        return "{ \(pairs.enumerated().map { $0.offset == at ? "\(name): \(both)" : $0.element.text }.joined(separator: ", ")) }"
    }

    private struct Pair { let name: String; let value: String; let text: String }

    /// The pairs of an object as it is written, or nil when it is not one that can be read here.
    private static func pairs(_ text: String) -> [Pair]? {
        let s = Array(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if s.isEmpty { return [] }
        guard s.first == "{", s.last == "}" else { return nil }
        var parts: [String] = [], depth = 0, from = 1, i = 0, last: Character = " "
        while i < s.count {
            let c = s[i]
            if c == "\"" || c == "'" || (c == "/" && ":,([".contains(last)) {
                i += 1
                while i < s.count, s[i] != c { i += s[i] == "\\" ? 2 : 1 }
            } else if "{[(".contains(c) { depth += 1 } else if "}])".contains(c) {
                depth -= 1
                if depth == 0, i < s.count - 1 { return nil }
            }
            if (c == "," && depth == 1) || (depth == 0 && i == s.count - 1) {
                if from <= i { parts.append(String(s[from..<i]).trimmingCharacters(in: .whitespacesAndNewlines)) }
                from = i + 1
            }
            if !c.isWhitespace { last = c }
            i += 1
        }
        var pairs: [Pair] = []
        for part in parts where !part.isEmpty {
            guard let g = part.groups(#"^(?:([\w$]+)|"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)')\s*:\s*([\s\S]+)$"#), let name = g[1] ?? g[2] ?? g[3], let value = g[4] else { return nil }
            pairs.append(Pair(name: name, value: value, text: part))
        }
        return pairs
    }

    // MARK: The order

    /// The order a header shows, when it is by one field.
    static func sort(_ text: String) -> DataSort? {
        guard let pairs = pairs(text), pairs.count == 1, ["1", "-1"].contains(pairs[0].value) else { return nil }
        return DataSort(column: pairs[0].name, desc: pairs[0].value == "-1")
    }

    static func write(_ sort: DataSort?) -> String { sort.map { "{ \(DBJSON.shellKey($0.column)): \($0.desc ? -1 : 1) }" } ?? "" }

    /// An order as it may be typed: `created`, `-created`, or the whole expression.
    static func order(_ typed: String) -> String {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if let g = text.groups(#"^(-?)([\w$.]+)$"#), let name = g[2] { return write(DataSort(column: name, desc: g[1] == "-")) }
        return text.isEmpty || text.has(#"^\{\s*\}$"#) ? "" : text.hasPrefix("{") ? text : "{ \(text) }"
    }
}
