import Foundation

/// A JSON value that keeps its fields in the order they came: a MongoDB document reads in its own
/// field order, and an edit writes it back the same way. Numbers keep their text, so a 64-bit
/// integer or a decimal is never rounded on its way through.
indirect enum DBJSON: Hashable, Sendable {
    case null
    case bool(Bool)
    case number(String)
    case string(String)
    case array([DBJSON])
    case object([DBJSONField])

    var string: String? { if case .string(let s) = self { s } else { nil } }
    var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
    var number: Double? { if case .number(let n) = self { Double(n) } else { nil } }
    var array: [DBJSON]? { if case .array(let a) = self { a } else { nil } }
    var fields: [DBJSONField]? { if case .object(let o) = self { o } else { nil } }
    var isObject: Bool { if case .object = self { true } else { false } }

    subscript(key: String) -> DBJSON? { fields?.first { $0.key == key }?.value }

    /// The same object without one field (a document without its _id).
    func removing(_ key: String) -> DBJSON {
        guard let fields else { return self }
        return .object(fields.filter { $0.key != key })
    }
}

struct DBJSONField: Hashable, Sendable {
    let key: String
    let value: DBJSON
}

// MARK: - Reading

/// Why a text is not JSON, in the words JSON.parse would use.
struct DBJSONError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension DBJSON {
    static func parse(_ data: Data) throws -> DBJSON {
        var reader = Reader(bytes: [UInt8](data))
        reader.skipSpace()
        let value = try reader.value()
        reader.skipSpace()
        if reader.index < reader.bytes.count { throw reader.unexpected() }
        return value
    }

    static func parse(_ text: String) throws -> DBJSON { try parse(Data(text.utf8)) }

    private struct Reader {
        let bytes: [UInt8]
        var index = 0

        mutating func skipSpace() {
            while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
        }

        func unexpected() -> DBJSONError {
            guard index < bytes.count else { return DBJSONError(message: "Unexpected end of JSON input") }
            let scalar = String(decoding: bytes[index...].prefix(4), as: UTF8.self).first.map(String.init) ?? "?"
            return DBJSONError(message: "Unexpected token '\(scalar)' at position \(index)")
        }

        mutating func value() throws -> DBJSON {
            guard index < bytes.count else { throw unexpected() }
            switch bytes[index] {
            case UInt8(ascii: "{"): return try object()
            case UInt8(ascii: "["): return try array()
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): try word("true"); return .bool(true)
            case UInt8(ascii: "f"): try word("false"); return .bool(false)
            case UInt8(ascii: "n"): try word("null"); return .null
            default: return try number()
            }
        }

        mutating func word(_ w: String) throws {
            let expected = Array(w.utf8)
            guard index + expected.count <= bytes.count, Array(bytes[index..<index + expected.count]) == expected else { throw unexpected() }
            index += expected.count
        }

        mutating func number() throws -> DBJSON {
            let start = index
            if index < bytes.count, bytes[index] == UInt8(ascii: "-") { index += 1 }
            let digits = { (b: UInt8) in b >= 0x30 && b <= 0x39 }
            guard index < bytes.count, digits(bytes[index]) else { throw unexpected() }
            while index < bytes.count, digits(bytes[index]) { index += 1 }
            if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
                index += 1
                guard index < bytes.count, digits(bytes[index]) else { throw unexpected() }
                while index < bytes.count, digits(bytes[index]) { index += 1 }
            }
            if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
                index += 1
                if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
                guard index < bytes.count, digits(bytes[index]) else { throw unexpected() }
                while index < bytes.count, digits(bytes[index]) { index += 1 }
            }
            return .number(String(decoding: bytes[start..<index], as: UTF8.self))
        }

        mutating func string() throws -> String {
            index += 1
            var out = [UInt8]()
            var utf16: [UInt16] = []
            func flush() {
                if !utf16.isEmpty {
                    out.append(contentsOf: Array(String(decoding: utf16, as: UTF16.self).utf8))
                    utf16 = []
                }
            }
            while index < bytes.count {
                let b = bytes[index]
                if b == UInt8(ascii: "\"") {
                    flush()
                    index += 1
                    return String(decoding: out, as: UTF8.self)
                }
                if b < 0x20 { throw DBJSONError(message: "Bad control character in string literal at position \(index)") }
                if b == UInt8(ascii: "\\") {
                    index += 1
                    guard index < bytes.count else { throw unexpected() }
                    let e = bytes[index]
                    if e == UInt8(ascii: "u") {
                        guard index + 4 < bytes.count, let unit = UInt16(String(decoding: bytes[index + 1...index + 4], as: UTF8.self), radix: 16) else {
                            throw DBJSONError(message: "Bad Unicode escape at position \(index)")
                        }
                        utf16.append(unit)
                        index += 5
                        continue
                    }
                    flush()
                    let map: [UInt8: UInt8] = [UInt8(ascii: "\""): 0x22, UInt8(ascii: "\\"): 0x5C, UInt8(ascii: "/"): 0x2F, UInt8(ascii: "b"): 0x08,
                                               UInt8(ascii: "f"): 0x0C, UInt8(ascii: "n"): 0x0A, UInt8(ascii: "r"): 0x0D, UInt8(ascii: "t"): 0x09]
                    guard let c = map[e] else { throw DBJSONError(message: "Bad escaped character at position \(index)") }
                    out.append(c)
                    index += 1
                    continue
                }
                flush()
                out.append(b)
                index += 1
            }
            throw DBJSONError(message: "Unterminated string in JSON at position \(index)")
        }

        mutating func array() throws -> DBJSON {
            index += 1
            var items: [DBJSON] = []
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "]") { index += 1; return .array(items) }
            while true {
                skipSpace()
                items.append(try value())
                skipSpace()
                guard index < bytes.count else { throw unexpected() }
                if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                if bytes[index] == UInt8(ascii: "]") { index += 1; return .array(items) }
                throw unexpected()
            }
        }

        mutating func object() throws -> DBJSON {
            index += 1
            var fields: [DBJSONField] = []
            skipSpace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "}") { index += 1; return .object(fields) }
            while true {
                skipSpace()
                guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { throw unexpected() }
                let key = try string()
                skipSpace()
                guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { throw unexpected() }
                index += 1
                skipSpace()
                let value = try value()
                // A repeated key keeps its first place and its last value, as JSON.parse does.
                if let at = fields.firstIndex(where: { $0.key == key }) {
                    fields[at] = DBJSONField(key: key, value: value)
                } else {
                    fields.append(DBJSONField(key: key, value: value))
                }
                skipSpace()
                guard index < bytes.count else { throw unexpected() }
                if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                if bytes[index] == UInt8(ascii: "}") { index += 1; return .object(fields) }
                throw unexpected()
            }
        }
    }
}

// MARK: - Writing

extension DBJSON {
    /// As JSON.stringify writes it: on one line, or indented two spaces a level.
    func text(pretty: Bool = false) -> String {
        var out = ""
        write(into: &out, pretty: pretty, depth: 0)
        return out
    }

    private func write(into out: inout String, pretty: Bool, depth: Int) {
        let pad = String(repeating: "  ", count: depth + 1)
        let end = String(repeating: "  ", count: depth)
        switch self {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .number(let n): out += n
        case .string(let s): out += Self.quote(s)
        case .array(let items):
            if items.isEmpty { out += "[]"; return }
            out += "["
            for (i, item) in items.enumerated() {
                if i > 0 { out += "," }
                if pretty { out += "\n" + pad }
                item.write(into: &out, pretty: pretty, depth: depth + 1)
            }
            if pretty { out += "\n" + end }
            out += "]"
        case .object(let fields):
            if fields.isEmpty { out += "{}"; return }
            out += "{"
            for (i, field) in fields.enumerated() {
                if i > 0 { out += "," }
                if pretty { out += "\n" + pad }
                out += Self.quote(field.key) + (pretty ? ": " : ":")
                field.value.write(into: &out, pretty: pretty, depth: depth + 1)
            }
            if pretty { out += "\n" + end }
            out += "}"
        }
    }

    /// A string in JSON's quotes, escaped as JSON.stringify escapes it.
    static func quote(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}

// MARK: - The shell's notation

/// An Extended JSON wrapper ({"$oid": "…"}) as mongosh writes it, in parts: ObjectId, "…".
struct DBShellWrapper {
    enum ArgKind { case string, number, other }
    let name: String
    let arg: String
    let argKind: ArgKind
}

extension DBJSON {
    /// The wrapper this object is, or nil when it is a plain object.
    var wrapper: DBShellWrapper? {
        guard let fields, fields.count == 1 else { return nil }
        let key = fields[0].key
        let x = fields[0].value
        let str = { (name: String) in DBShellWrapper(name: name, arg: x.text(), argKind: .string) }
        switch key {
        case "$oid": return str("ObjectId")
        case "$date":
            if case .string = x { return str("ISODate") }
            if let long = x["$numberLong"]?.string { return DBShellWrapper(name: "new Date", arg: long, argKind: .number) }
            return nil
        case "$numberDecimal": return str("NumberDecimal")
        case "$numberLong": return str("NumberLong")
        case "$binary":
            guard x.isObject else { return nil }
            let sub = Int(x["subType"]?.string ?? "", radix: 16) ?? 0
            return DBShellWrapper(name: "BinData", arg: "\(sub), \((x["base64"] ?? .null).text())", argKind: .other)
        case "$uuid": return str("UUID")
        case "$regularExpression":
            guard x.isObject else { return nil }
            return DBShellWrapper(name: "RegExp", arg: "\((x["pattern"] ?? .null).text()), \((x["options"] ?? .string("")).text())", argKind: .other)
        case "$timestamp":
            guard x.isObject else { return nil }
            return DBShellWrapper(name: "Timestamp", arg: "{ t: \((x["t"] ?? .null).text()), i: \((x["i"] ?? .null).text()) }", argKind: .other)
        case "$minKey": return DBShellWrapper(name: "MinKey", arg: "", argKind: .other)
        case "$maxKey": return DBShellWrapper(name: "MaxKey", arg: "", argKind: .other)
        default: return nil
        }
    }

    /// A key as the shell writes it: bare when it can be, quoted otherwise.
    static func shellKey(_ key: String) -> String {
        key.range(of: #"^[A-Za-z_$][\w$]*$"#, options: .regularExpression) != nil ? key : quote(key)
    }

    /// A value in the shell's notation, indented two spaces a level.
    func shell(depth: Int = 0) -> String {
        let pad = String(repeating: "  ", count: depth + 1)
        let end = String(repeating: "  ", count: depth)
        switch self {
        case .array(let items):
            if items.isEmpty { return "[]" }
            let short = items.allSatisfy { !$0.isObject && $0.array == nil }
            let texts = items.map { $0.shell(depth: depth + 1) }
            if short, texts.joined(separator: ", ").count < 60 { return "[ \(texts.joined(separator: ", ")) ]" }
            return "[\n\(texts.map { pad + $0 }.joined(separator: ",\n"))\n\(end)]"
        case .object(let fields):
            if let w = wrapper { return "\(w.name)(\(w.arg))" }
            if fields.isEmpty { return "{}" }
            return "{\n\(fields.map { "\(pad)\(Self.shellKey($0.key)): \($0.value.shell(depth: depth + 1))" }.joined(separator: ",\n"))\n\(end)}"
        default:
            return text()
        }
    }

    /// An _id as one pastes it: an ObjectId's hex, a string as it is, anything else as Extended JSON.
    var idText: String {
        if let s = string { return s }
        if let oid = self["$oid"]?.string { return oid }
        return text()
    }
}
