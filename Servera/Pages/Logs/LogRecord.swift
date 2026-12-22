import Foundation

/// JSON as it was written: its fields keep their order and its numbers their digits, so that a line
/// reads as its program wrote it.
enum WrittenJSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(String)
    case string(String)
    case array([WrittenJSON])
    case object([(name: String, value: WrittenJSON)])

    static func == (a: WrittenJSON, b: WrittenJSON) -> Bool { a.json == b.json }

    subscript(name: String) -> WrittenJSON? {
        if case .object(let fields) = self { fields.first { $0.name == name }?.value } else { nil }
    }

    var string: String? { if case .string(let s) = self { s } else { nil } }
    var double: Double? { if case .number(let n) = self { Double(n) } else { nil } }
    var int: Int? { if case .number(let n) = self { Int(n) } else { nil } }
    var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
    var array: [WrittenJSON]? { if case .array(let a) = self { a } else { nil } }
    var fields: [(name: String, value: WrittenJSON)] { if case .object(let o) = self { o } else { [] } }

    /// A text as it is, anything else as JSON.
    var plain: String { string ?? json }

    var json: String {
        switch self {
        case .null: "null"
        case .bool(let b): b ? "true" : "false"
        case .number(let n): n
        case .string(let s): Self.quoted(s)
        case .array(let a): "[" + a.map(\.json).joined(separator: ",") + "]"
        case .object(let o): "{" + o.map { Self.quoted($0.name) + ":" + $0.value.json }.joined(separator: ",") + "}"
        }
    }

    /// Two spaces a level, to read.
    func printed(_ level: Int = 0) -> String {
        let pad = String(repeating: "  ", count: level + 1), close = String(repeating: "  ", count: level)
        switch self {
        case .array(let a) where !a.isEmpty: return "[\n" + a.map { pad + $0.printed(level + 1) }.joined(separator: ",\n") + "\n\(close)]"
        case .object(let o) where !o.isEmpty:
            return "{\n" + o.map { pad + Self.quoted($0.name) + ": " + $0.value.printed(level + 1) }.joined(separator: ",\n") + "\n\(close)}"
        default: return json
        }
    }

    private static func quoted(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }

    init(_ data: Data) throws {
        var reader = Reader(bytes: [UInt8](data))
        self = try reader.value()
    }

    struct Unreadable: Error {}

    private struct Reader {
        let bytes: [UInt8]
        var i = 0

        mutating func skip() { while i < bytes.count, bytes[i] == 0x20 || (bytes[i] >= 0x09 && bytes[i] <= 0x0D) { i += 1 } }

        mutating func take(_ c: UInt8) -> Bool {
            skip()
            guard i < bytes.count, bytes[i] == c else { return false }
            i += 1
            return true
        }

        mutating func value(_ depth: Int = 0) throws -> WrittenJSON {
            skip()
            guard i < bytes.count, depth < 200 else { throw Unreadable() }
            switch bytes[i] {
            case UInt8(ascii: "{"):
                i += 1
                var fields: [(name: String, value: WrittenJSON)] = []
                if take(UInt8(ascii: "}")) { return .object(fields) }
                repeat {
                    skip()
                    let name = try text()
                    guard take(UInt8(ascii: ":")) else { throw Unreadable() }
                    fields.append((name, try value(depth + 1)))
                } while take(UInt8(ascii: ","))
                guard take(UInt8(ascii: "}")) else { throw Unreadable() }
                return .object(fields)
            case UInt8(ascii: "["):
                i += 1
                var items: [WrittenJSON] = []
                if take(UInt8(ascii: "]")) { return .array(items) }
                repeat { items.append(try value(depth + 1)) } while take(UInt8(ascii: ","))
                guard take(UInt8(ascii: "]")) else { throw Unreadable() }
                return .array(items)
            case UInt8(ascii: "\""): return .string(try text())
            case UInt8(ascii: "t"): return try word("true", .bool(true))
            case UInt8(ascii: "f"): return try word("false", .bool(false))
            case UInt8(ascii: "n"): return try word("null", .null)
            default:
                let start = i
                while i < bytes.count, (bytes[i] >= 0x30 && bytes[i] <= 0x39) || [0x2B, 0x2D, 0x2E, 0x45, 0x65].contains(bytes[i]) { i += 1 }
                guard i > start else { throw Unreadable() }
                return .number(String(decoding: bytes[start..<i], as: UTF8.self))
            }
        }

        private mutating func word(_ word: String, _ value: WrittenJSON) throws -> WrittenJSON {
            guard bytes[i...].starts(with: word.utf8) else { throw Unreadable() }
            i += word.utf8.count
            return value
        }

        private mutating func text() throws -> String {
            guard i < bytes.count, bytes[i] == UInt8(ascii: "\"") else { throw Unreadable() }
            i += 1
            let start = i
            while i < bytes.count, bytes[i] != UInt8(ascii: "\""), bytes[i] != UInt8(ascii: "\\") { i += 1 }
            guard i < bytes.count else { throw Unreadable() }
            if bytes[i] == UInt8(ascii: "\"") { defer { i += 1 }; return String(decoding: bytes[start..<i], as: UTF8.self) }
            var out = Array(bytes[start..<i])
            while i < bytes.count, bytes[i] != UInt8(ascii: "\"") {
                guard bytes[i] == UInt8(ascii: "\\") else { out.append(bytes[i]); i += 1; continue }
                guard i + 1 < bytes.count else { throw Unreadable() }
                i += 2
                switch bytes[i - 1] {
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case UInt8(ascii: "u"):
                    var unit = try hex()
                    if unit >= 0xD800, unit < 0xDC00, i + 1 < bytes.count, bytes[i] == UInt8(ascii: "\\"), bytes[i + 1] == UInt8(ascii: "u") {
                        i += 2
                        let low = try hex()
                        if low >= 0xDC00, low < 0xE000 { unit = 0x10000 + (unit - 0xD800) << 10 + (low - 0xDC00) }
                    }
                    out.append(contentsOf: String(Unicode.Scalar(unit) ?? "\u{FFFD}").utf8)
                default: out.append(bytes[i - 1])
                }
            }
            i += 1
            return String(decoding: out, as: UTF8.self)
        }

        private mutating func hex() throws -> UInt32 {
            guard i + 4 <= bytes.count, let v = UInt32(String(decoding: bytes[i..<i + 4], as: UTF8.self), radix: 16) else { throw Unreadable() }
            i += 4
            return v
        }
    }
}

/// A line as the installation keeps it.
struct LogRecord: Identifiable, Sendable, Equatable {
    let id: Int
    /// The moment as it was given: the place of the line in the log is told by all of its digits.
    let ts: String
    let at: Date
    let service: UUID?
    let serviceName: String
    let deployment: String
    let replica: String
    let stream: String
    let level: String
    let message: String
    let attributes: [(name: String, value: WrittenJSON)]

    static func == (a: LogRecord, b: LogRecord) -> Bool { a.id == b.id }

    /// The line's place in the log, for what comes before or after it.
    func cursor(_ step: Int = 0) -> String { "\(ts)_\(id + step)" }

    init?(_ json: WrittenJSON) {
        guard let id = json["id"]?.int, let ts = json["ts"]?.string, let at = Self.moment(ts) else { return nil }
        self.id = id
        self.ts = ts
        self.at = at
        service = json["serviceId"]?.string.flatMap(UUID.init(uuidString:))
        serviceName = json["service"]?.string ?? ""
        deployment = json["deploymentId"]?.string ?? ""
        replica = json["replica"]?.string ?? ""
        stream = json["stream"]?.string ?? "stdout"
        level = json["level"]?.string ?? "info"
        message = json["message"]?.string ?? ""
        attributes = json["attributes"]?.fields ?? []
    }

    /// "2026-12-22T03:18:43.934570Z", read quickly: there are thousands of them.
    static func moment(_ text: String) -> Date? {
        let b = Array(text.utf8)
        func n(_ from: Int, _ count: Int) -> Int? {
            guard from + count <= b.count else { return nil }
            var v = 0
            for c in b[from..<from + count] { guard c >= 48, c <= 57 else { return nil }; v = v * 10 + Int(c - 48) }
            return v
        }
        guard let y = n(0, 4), let mo = n(5, 2), let d = n(8, 2), let h = n(11, 2), let mi = n(14, 2), let s = n(17, 2), (1...12).contains(mo) else { return nil }
        var i = 19, fraction = 0.0, scale = 0.1
        if i < b.count, b[i] == UInt8(ascii: ".") {
            i += 1
            while i < b.count, b[i] >= 48, b[i] <= 57 { fraction += Double(b[i] - 48) * scale; scale /= 10; i += 1 }
        }
        var zone = 0
        if i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-"), let zh = n(i + 1, 2), let zm = n(i + 4, 2) {
            zone = (zh * 3600 + zm * 60) * (b[i] == UInt8(ascii: "-") ? -1 : 1)
        }
        // Days since 1970, from the civil date.
        let yy = mo <= 2 ? y - 1 : y, era = yy / 400, yoe = yy - era * 400
        let doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let days = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
        return Date(timeIntervalSince1970: Double(days * 86400 + h * 3600 + mi * 60 + s - zone) + fraction)
    }

    /// Everything that is known about it, as JSON. `message`: all of what it says, when it goes on over other lines.
    func json(_ message: String? = nil, project: UUID? = nil, environment: UUID? = nil) -> WrittenJSON {
        var tags: [(name: String, value: WrittenJSON)] = []
        if let project { tags.append(("project", .string(project.uuidString.lowercased()))) }
        if let environment { tags.append(("environment", .string(environment.uuidString.lowercased()))) }
        if let service { tags.append(("service", .string(service.uuidString.lowercased()))) }
        tags += [("serviceName", .string(serviceName)), ("deployment", .string(deployment)), ("replica", .string(replica)), ("stream", .string(stream))]
        return .object([("timestamp", .string(ts)), ("message", .string(message ?? self.message)), ("severity", .string(level)), ("attributes", .object(attributes)), ("tags", .object(tags))])
    }
}

/// Some lines, oldest first, and whether there are more.
struct LogPage: Sendable {
    var lines: [LogRecord] = []
    var more = false
    /// The cursor of its first line.
    var oldest: String?

    init(lines: [LogRecord] = [], more: Bool = false, oldest: String? = nil) {
        self.lines = lines
        self.more = more
        self.oldest = oldest
    }

    init(_ data: Data) throws {
        let json = try WrittenJSON(data)
        lines = (json["entries"]?.array ?? []).compactMap(LogRecord.init)
        more = json["hasMore"]?.bool ?? false
        oldest = json["oldest"]?.string ?? lines.first?.cursor()
    }
}

// MARK: - As it is read

extension LogRecord {
    /// Fields every line of a logger has and nobody reads: its process, its container, its format.
    private static let routine: Set<String> = ["pid", "hostname", "v"]

    /// As every log of the app shows it: without colour codes, and without what it only repeats.
    var line: LogView.Line {
        let shown = attributes.filter { !Self.routine.contains($0.name) && !toldByTime($0) }.map { LogView.Field(name: $0.name, value: Self.brief($0.value)) }
        var text = LogText.plain(message)
        // One space before a line is a habit of some programs, not a place in what came before it.
        if text.hasPrefix("\n") { text = String(text.drop { $0 == "\n" }) } else if text.hasPrefix(" "), !text.hasPrefix("  ") { text.removeFirst() }
        while let last = text.last, last.isWhitespace { text.removeLast() }
        text = LogText.withoutStamp(text, at)
        // A JSON line without a message is its fields, which follow anyway.
        if !shown.isEmpty, text.hasPrefix("{"), text.hasSuffix("}") { text = "" }
        return LogView.Line(id: id, at: at, text: text.replacing("\t", with: "    "), level: level, fields: shown,
                            cells: ["service": serviceName, "replica": Self.name(replica: replica)],
                            // What a program prints and what it warns of arrive mixed: neither goes on from the other.
                            place: (replica.isEmpty ? service?.uuidString : replica).map { stream == "stderr" ? $0 + " stderr" : $0 })
    }

    /// A replica as people count them: the first is #1.
    static func name(replica: String) -> String {
        guard let last = replica.split(separator: "-").last, let i = Int(last) else { return replica }
        return "#\(i + 1)"
    }

    private func toldByTime(_ field: (name: String, value: WrittenJSON)) -> Bool {
        guard ["time", "timestamp", "ts", "datetime"].contains(field.name.lowercased().trimmingPrefix("@")) else { return false }
        if let n = field.value.double { return LogText.sameMoment(Date(timeIntervalSince1970: n < 1e11 ? n : n / 1000), at) }
        return field.value.string.flatMap(Self.moment).map { LogText.sameMoment($0, at) } ?? false
    }

    /// A field's value beside a message: one short line; of a failure, what it says of itself.
    private static func brief(_ value: WrittenJSON) -> String {
        var text = value.plain
        if let message = value["message"]?.string {
            let kind = [value["type"], value["name"]].compactMap { $0?.string }.first { !$0.isEmpty }
            text = kind.map { "\($0): \(message)" } ?? message
        }
        text = text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count > 160 ? text.prefix(159) + "…" : text
    }

    /// One thing a line says, by name.
    struct Fact: Identifiable {
        let name: String
        let value: String
        /// The search can ask for it: a field of the line itself, not one inside another.
        let asked: Bool
        var id: String { name }
    }

    /// The fields, the ones inside others by their whole name ("err.message"), the ones nobody reads last.
    var facts: [Fact] {
        var out: [Fact] = []
        func add(_ name: String, _ value: WrittenJSON, inside: Bool) {
            if !value.fields.isEmpty { return value.fields.forEach { add("\(name).\($0.name)", $0.value, inside: true) } }
            let plain = switch value { case .null, .array, .object: false; case .string(let s): !s.isEmpty; default: true }
            out.append(Fact(name: name, value: value.plain, asked: !inside && plain))
        }
        let rarely = { (f: (name: String, value: WrittenJSON)) in Self.routine.contains(f.name) || toldByTime(f) }
        for field in attributes.filter({ !rarely($0) }) + attributes.filter(rarely) { add(field.name, field.value, inside: false) }
        return out
    }
}

/// What every line of a log needs before it is shown.
enum LogText {
    /// Without the colours a terminal would show, and without what moves its cursor.
    static func plain(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 == 0x1B || $0 == 0x0D }) else { return text }
        return text.replacing(/\u{1B}\[[0-9;?]*[ -\/]*[@-~]|\u{1B}\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\)|\u{1B}[@-Z\\-_]/, with: "").replacing("\r", with: "")
    }

    /// Whether a time a program wrote is the one the line has already: to the second or two it takes to
    /// arrive, in any time zone, since most programs do not say which one they mean.
    static func sameMoment(_ written: Date, _ at: Date) -> Bool {
        let apart = abs(written.timeIntervalSince(at)), quarter = 900.0
        guard apart <= 14 * 3600 + 2 else { return false }
        let off = apart.truncatingRemainder(dividingBy: quarter)
        return off <= 2 || quarter - off <= 2
    }

    /// The message without the time it begins with, when that says what the line's own time says.
    static func withoutStamp(_ text: String, _ at: Date) -> String {
        guard let first = text.utf8.first, first == UInt8(ascii: "[") || (first >= 48 && first <= 57),
              let m = text.prefixMatch(of: /\[?(\d{4})[-\/](\d\d)[-\/](\d\d)[T ](\d\d):(\d\d):(\d\d)(?:[.,](\d{1,9}))?\s*(?:Z|UTC|GMT|[+-]\d\d:?\d\d)?\]?\s+/),
              let written = LogRecord.moment("\(m.1)-\(m.2)-\(m.3)T\(m.4):\(m.5):\(m.6)\(m.7.map { ".\($0)" } ?? "")Z"), sameMoment(written, at)
        else { return text }
        let rest = text[m.range.upperBound...]
        return rest.isEmpty ? text : String(rest)
    }

    /// A moment to the thousandth of a second, as its line says it once open.
    static func exact(_ at: Date) -> String {
        let ms = Int((at.timeIntervalSince1970 * 1000).rounded(.down)) % 1000
        return "\(Format.date(at)), \(LogClock.text(at))" + String(format: ".%03d", (ms + 1000) % 1000)
    }
}
