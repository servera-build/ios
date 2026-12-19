import Foundation

/// Any JSON, kept whole: a document the app reads and writes back (a service's configuration, a
/// dashboard) passes through unchanged except where it is edited, so fields this version of the
/// app does not know are never dropped.
enum JSONValue: Codable, Sendable, Equatable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            if n == n.rounded(), abs(n) < 1e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    /// The value as indented JSON, keys in order: for reading.
    /// As the dashboard prints it (JSON.stringify(value, null, 2)): two spaces a level,
    /// `"key": value`, `{}` and `[]` when empty; keys sorted, since an object keeps no order here.
    var prettyPrinted: String { printed(level: 0) }

    private func printed(level: Int) -> String {
        let pad = String(repeating: "  ", count: level + 1)
        let close = String(repeating: "  ", count: level)
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            return n.rounded() == n && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .string(let text):
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            return (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        case .array(let items):
            guard !items.isEmpty else { return "[]" }
            return "[\n" + items.map { pad + $0.printed(level: level + 1) }.joined(separator: ",\n") + "\n" + close + "]"
        case .object(let fields):
            guard !fields.isEmpty else { return "{}" }
            let lines = fields.keys.sorted().map { key in
                pad + JSONValue.string(key).printed(level: 0) + ": " + fields[key]!.printed(level: level + 1)
            }
            return "{\n" + lines.joined(separator: ",\n") + "\n" + close + "}"
        }
    }

    /// The value at a dotted path ("deploy.resources.cpus"), or null.
    subscript(path: String) -> JSONValue {
        get {
            var current = self
            for key in path.split(separator: ".") {
                guard case .object(let o) = current, let next = o[String(key)] else { return .null }
                current = next
            }
            return current
        }
        set {
            let keys = path.split(separator: ".").map(String.init)
            self = Self.setting(self, keys[...], to: newValue)
        }
    }

    private static func setting(_ value: JSONValue, _ keys: ArraySlice<String>, to new: JSONValue) -> JSONValue {
        guard let key = keys.first else { return new }
        var object: [String: JSONValue] = if case .object(let o) = value { o } else { [:] }
        let child = setting(object[key] ?? .null, keys.dropFirst(), to: new)
        if child == .null { object.removeValue(forKey: key) } else { object[key] = child }
        return .object(object)
    }

    var string: String? { if case .string(let s) = self { s } else { nil } }
    var double: Double? { if case .number(let n) = self { n } else { nil } }
    var int: Int? { double.map { Int($0) } }
    var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
    var array: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
    var object: [String: JSONValue]? { if case .object(let o) = self { o } else { nil } }
    var isNull: Bool { self == .null }

    /// A text field's value: empty is no value.
    static func text(_ s: String) -> JSONValue { s.isEmpty ? .null : .string(s) }
    static func number(_ n: Double?) -> JSONValue { n.map { .number($0) } ?? .null }
}
