import Foundation

// What a column holds and what a value is, for every database: the same reading as the dashboard's
// (web/src/features/database).

/// What a column holds, from the type as PostgreSQL or MySQL writes it.
enum ValueKind: Sendable {
    case number, boolean, time, json, binary, choice, text, other

    init(type: String?) {
        guard let type, !type.hasSuffix("[]") else { self = .other; return }
        if type.has(#"^(smallint|integer|bigint|numeric|real|double|decimal|money|int|tinyint|mediumint|float|oid)\b"#) { self = .number }
        else if type.hasPrefix("bool") { self = .boolean }
        else if type.has(#"^(timestamp|date|time|datetime|year)\b"#) { self = .time }
        else if type.has(#"^jsonb?\b"#) { self = .json }
        else if type.has(#"^(bytea|blob|tinyblob|mediumblob|longblob|binary|varbinary)\b"#) { self = .binary }
        else if type.hasPrefix("enum(") { self = .choice }
        else if type.has(#"^(text|character|varchar|char|bpchar|name|citext|tinytext|mediumtext|longtext)\b"#) { self = .text }
        else { self = .other }
    }

    /// Results of a query come without types: what a column holds, by what is in it.
    init(values: [String?]) {
        let some = values.compactMap { $0 }
        if some.isEmpty { self = .other }
        // A leading zero makes a code of it, not an amount.
        else if some.allSatisfy({ $0.has(#"^-?(\d+|\d*\.\d+)([eE][+-]?\d+)?$"#) && !$0.has(#"^-?0\d"#) }) { self = .number }
        else if some.allSatisfy({ $0.has(#"^(\\x|0x)([0-9a-fA-F]{2})*$"#) }) { self = .binary }
        else { self = .other }
    }
}

extension String {
    func has(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }

    /// The groups of the first match; nil where a group took no part.
    func groups(_ pattern: String, options: NSRegularExpression.Options = []) -> [String?]? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options),
              let match = expression.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: self).map { String(self[$0]) } }
    }

    func swapping(_ pattern: String, _ template: String) -> String { replacingOccurrences(of: pattern, with: template, options: .regularExpression) }

    /// Its first letter large, the rest as it is.
    var sentence: String { prefix(1).uppercased() + dropFirst() }
}

enum ColumnType {
    /// The type in as many letters as it needs: "timestamp with time zone" is timestamptz.
    static func short(_ type: String) -> String {
        var t = type
        for (pattern, word) in [
            (#"^character varying"#, "varchar"), (#"^character(?=\(|$|\[)"#, "char"),
            (#"^timestamp(\(\d\))? with time zone"#, "timestamptz"), (#"^timestamp(\(\d\))? without time zone"#, "timestamp"),
            (#"^time(\(\d\))? with time zone"#, "timetz"), (#"^time(\(\d\))? without time zone"#, "time"),
            (#"^double precision"#, "double"), (#"^bit varying"#, "varbit"), (#"^(enum|set)\(.*\)$"#, "$1"),
            (#"^(?:"[^"]*"|\w+)\.(?=["\w])"#, ""), (#"^"(.*)"(\[\])?$"#, "$1$2"),
        ] { t = t.swapping(pattern, word) }
        return t
    }

    /// The values MySQL writes into a column's own type: enum('open','paid').
    static func choices(_ type: String?) -> [String]? {
        guard let type, type.hasPrefix("enum("), let expression = try? NSRegularExpression(pattern: "'((?:[^']|'')*)'") else { return nil }
        let text = type as NSString
        return expression.matches(in: type, range: NSRange(location: 0, length: text.length)).map { text.substring(with: $0.range(at: 1)).replacing("''", with: "'") }
    }
}

/// What a binary value is, from the hex a database writes it in.
struct BinaryValue: Equatable {
    /// "PNG image · 24 KB", or "Binary · 1.2 MB".
    let text: String
    /// What a file of it is called at its end.
    let ending: String
    /// A picture that can be shown.
    let image: Bool

    private static let marks: [(hex: String, name: String, ending: String, image: Bool)] = [
        ("89504e470d0a1a0a", "PNG image", "png", true), ("ffd8ff", "JPEG image", "jpg", true), ("47494638", "GIF image", "gif", true),
        ("25504446", "PDF", "pdf", false), ("504b0304", "ZIP archive", "zip", false), ("1f8b", "gzip archive", "gz", false),
        ("4f676753", "Ogg audio", "ogg", false), ("494433", "MP3 audio", "mp3", false), ("53514c69746520666f726d6174", "SQLite database", "sqlite", false),
    ]

    /// Nil for one short enough to be read as hex. A value that was cut has no size to tell.
    init?(_ value: String, cut: Bool = false) {
        guard let hex = Self.hex(value) else { return nil }
        let size = hex.count / 2
        // Up to 32 bytes it is an id or a hash, which people read as hex.
        if !cut, size <= 32 { return nil }
        let start = hex.prefix(32).lowercased()
        var mark = Self.marks.first { start.hasPrefix($0.hex) } ?? ("", "Binary", "bin", false)
        if start.hasPrefix("52494646"), start.dropFirst(16).hasPrefix("57454250") { mark = ("", "WebP image", "webp", true) }
        text = cut ? mark.name : "\(mark.name) · \(Format.bytes(Double(size)))"
        ending = mark.ending
        image = mark.image
    }

    private static func hex(_ value: String) -> Substring? {
        guard value.hasPrefix("\\x") || value.hasPrefix("0x") else { return nil }
        let hex = value.dropFirst(2)
        return hex.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) || ($0 >= 65 && $0 <= 70) } ? hex : nil
    }

    /// The bytes themselves, to show a picture or save a file.
    static func bytes(_ value: String) -> Data {
        let hex = Array((hex(value) ?? "").utf8)
        func digit(_ c: UInt8) -> UInt8 { c < 58 ? c - 48 : (c | 32) - 87 }
        return Data(stride(from: 0, to: hex.count - 1, by: 2).map { digit(hex[$0]) << 4 | digit(hex[$0 + 1]) })
    }
}

/// Text that is JSON, without a value in it changing: 1.0 stays 1.0.
enum JSONText {
    static func parse(_ text: String) -> DBJSON? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (t.hasPrefix("{") && t.hasSuffix("}")) || (t.hasPrefix("[") && t.hasSuffix("]")) else { return nil }
        return try? DBJSON.parse(t)
    }

    static func pretty(_ text: String) -> String? { parse(text)?.text(pretty: true) }

    static func same(_ a: String, _ b: String) -> Bool {
        guard let a = parse(a), let b = parse(b) else { return a == b }
        return a == b
    }

    /// What was typed over a JSON value, as it is written back: on one line when it was on one.
    static func rewrite(was: String, typed: String) -> String {
        guard parse(was) != nil, let next = parse(typed), !was.trimmingCharacters(in: .whitespacesAndNewlines).contains("\n") else { return typed }
        return next.text()
    }
}

/// Rows as other programs take them.
enum RowText {
    /// As a sheet pastes them: tabs between values, one line for each row, the names first.
    static func sheet(_ names: [String], _ rows: [[String?]]) -> String {
        func cell(_ v: String?) -> String {
            guard let v else { return "" }
            return v.contains { "\t\n\"".contains($0) } ? "\"\(v.replacing("\"", with: "\"\""))\"" : v
        }
        return ([names] + rows).map { $0.map(cell).joined(separator: "\t") }.joined(separator: "\n")
    }

    /// The values of a sheet's cells, or of rows copied here, by row. Nil when it is one value, which
    /// may well have tabs and lines of its own.
    static func cells(_ text: String, html: String = "") -> [[String]]? {
        var text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasSuffix("\n") { text.removeLast() }
        var rows: [[String]] = [[]], at = text.startIndex
        while true {
            if let (value, end) = quoted(text, at) {
                rows[rows.count - 1].append(value)
                at = end
            } else {
                let end = text[at...].firstIndex { $0 == "\t" || $0 == "\n" } ?? text.endIndex
                rows[rows.count - 1].append(String(text[at..<end]))
                at = end
            }
            guard at < text.endIndex else { break }
            if text[at] == "\n" { rows.append([]) }
            at = text.index(after: at)
        }
        guard rows.allSatisfy({ $0.count == rows[0].count }) else { return nil }
        let marked = html.lowercased().ranges(of: "<tr").count
        return rows[0].count > 1 || marked == rows.count ? rows : nil
    }

    /// A cell with a tab, a line or a quote in it stands in quotes.
    private static func quoted(_ text: String, _ start: String.Index) -> (value: String, end: String.Index)? {
        guard start < text.endIndex, text[start] == "\"" else { return nil }
        var value = "", at = text.index(after: start)
        while at < text.endIndex {
            let next = text.index(after: at)
            if text[at] != "\"" { value.append(text[at]); at = next; continue }
            if next == text.endIndex || text[next] == "\t" || text[next] == "\n" { return (value, next) }
            guard text[next] == "\"" else { return nil }
            value.append("\"")
            at = text.index(after: next)
        }
        return nil
    }

    /// As a CSV file; NULL is an empty field, an empty text a quoted one.
    static func csv(_ names: [String], _ rows: [[String?]]) -> String {
        func field(_ v: String?) -> String {
            guard let v else { return "" }
            return v.isEmpty || v.has(#"[",\r\n]|^\s|\s$"#) ? "\"\(v.replacing("\"", with: "\"\""))\"" : v
        }
        return ([names] + rows).map { $0.map(field).joined(separator: ",") + "\r\n" }.joined()
    }

    /// As JSON: numbers, booleans and JSON as themselves, digit for digit, the rest as text.
    static func json(_ columns: [(name: String, kind: ValueKind)], _ cells: [GridValue]) -> String {
        let fields = zip(columns, cells).compactMap { column, cell -> DBJSONField? in
            switch cell {
            case .none: nil
            case .null: DBJSONField(key: column.name, value: .null)
            case .text(let v): DBJSONField(key: column.name, value: [.number, .boolean, .json].contains(column.kind) ? (try? DBJSON.parse(v)) ?? .string(v) : .string(v))
            }
        }
        return DBJSON.object(fields).text(pretty: true)
    }
}

/// What a statement did, from the words the database answers with: "UPDATE 3", "CREATE TABLE".
enum StatusWords {
    /// MySQL tells how many rows it touched, whatever was asked.
    static func of(_ status: String?, asked: String = "") -> String {
        let status = status ?? ""
        if let g = status.groups(#"^(INSERT 0|UPDATE|DELETE|MERGE|COPY|SELECT) (\d+)$"#), let verb = g[1], let n = g[2].flatMap(Int.init) {
            return "\(Format.plural(n, "row")) \(["INSERT 0": "added", "DELETE": "deleted", "COPY": "copied", "SELECT": "added"][verb] ?? "changed")"
        }
        let affected = status.groups(#"^([\d,]+) rows? affected$"#)?[1].flatMap { Int($0.replacing(",", with: "")) }
        let about = affected == nil ? nil : asked.groups(#"^\s*(create|drop|alter|truncate)\s+(?:or replace\s+)?(?:unique\s+)?(\w+)"#, options: .caseInsensitive)
        if let affected, about == nil { return "\(Format.plural(affected, "row")) changed" }
        let past = ["create": "created", "drop": "dropped", "alter": "changed", "truncate": "emptied", "refresh": "refreshed"]
        if let g = about ?? status.groups(#"^(\w+) ([A-Z ]+)$"#), let did = g[1]?.lowercased(), let word = past[did], let what = g[2] { return "\(what.lowercased().sentence) \(word)" }
        return "Done"
    }
}

/// What a database says when it refuses: the words to read first, the rest, and the place in the text
/// a person wrote.
struct Refusal: Equatable {
    var text: String
    var more: String?
    /// In UTF-16, as an editor counts.
    var at: NSRange?
    /// It only reads, and this would change something.
    var writes = false

    private static let statements = Set("""
        abort alter analyze begin binlog call checkpoint close cluster comment commit copy create deallocate declare delete desc describe discard do drop end execute explain \
        fetch flush grant handler help import insert install kill listen load lock merge move notify optimize prepare purge reassign refresh reindex release rename repair \
        replace reset restore revoke rollback savepoint security select set show shutdown start stop table truncate uninstall unlisten unlock update use vacuum values with xa
        """.split(separator: " ").map(String.init))

    init(text: String, more: String? = nil, at: NSRange? = nil) {
        self.text = text
        self.more = more
        self.at = at
    }

    init(_ message: String, source: String = "") {
        if let g = message.groups(#"^(.*?)(?::| ) ?turn on Allow Writes"#, options: [.dotMatchesLineSeparators, .caseInsensitive]), let said = g[1] {
            // A word no database knows is a slip of the hand, not a change.
            if let word = said.groups(#"^(\S+) cannot run read-only$"#)?[1], !Self.statements.contains(word.lowercased()) {
                self.init(text: "There is no statement \(word)", at: Self.place(of: word, in: source))
            } else {
                self.init(text: (said.split(separator: "\n").last.map(String.init) ?? said).sentence)
                writes = true
            }
            return
        }
        var text: [String] = [], more: [String] = [], line: String?
        for part in message.components(separatedBy: "\n") {
            guard let g = part.groups(#"^(LINE \d+|DETAIL|HINT|CONTEXT|WHERE): *(.*)$"#), let what = g[1], let said = g[2] else {
                if more.isEmpty { text.append(part) } else { more.append(part) }
                continue
            }
            if what.hasPrefix("LINE") { line = line ?? said } else if what == "DETAIL" || what == "HINT" { more.append(said) }
        }
        let words = text.joined(separator: "\n")
            .swapping(#"(?i)^You have an error in your SQL syntax; check the manual that corresponds to your \w+ server version for the right syntax to use"#, "Syntax error")
        let at = Self.place(words, line, source)
        // Where it stands is shown, not told.
        let shown = (at == nil ? words : words.swapping(#"^This is not a mongosh expression: (.*?) \(\d+:\d+\)$"#, "$1")).swapping(#" \(\d+:\d+\)$"#, "")
        self.init(text: shown.sentence, more: more.isEmpty ? nil : more.joined(separator: "\n"), at: at)
    }

    private static func place(_ message: String, _ line: String?, _ source: String) -> NSRange? {
        guard !source.isEmpty else { return nil }
        // mongosh counts from the line before the text.
        if let g = message.groups(#"\((\d+):(\d+)\)$"#), let row = g[1].flatMap(Int.init), let column = g[2].flatMap(Int.init) {
            let from = source.components(separatedBy: "\n").prefix(max(0, row - 2)).reduce(0) { $0 + $1.utf16.count + 1 } + column
            return from < source.utf16.count ? NSRange(location: from, length: 1) : nil
        }
        let name = message.groups(#""([^"]+)""#)?[1] ?? message.groups(#"'([^']+)'"#, options: .dotMatchesLineSeparators)?[1]
        if let line {
            // PostgreSQL writes the line it stopped at, and shortens a long one with dots.
            let wanted = line.swapping(#"^\.\.\.|\.\.\.$"#, "").swapping(";$", "").trimmingCharacters(in: .whitespaces)
            let found = (source as NSString).range(of: wanted)
            if !wanted.isEmpty, found.location != NSNotFound {
                guard let name, let inside = place(of: name, in: wanted) else { return found }
                return NSRange(location: found.location + inside.location, length: inside.length)
            }
        }
        guard let name else { return nil }
        // MySQL says near what it stopped, or the name it does not know: 'shop.orders'.
        let near = message.contains(" near '") ? name.components(separatedBy: "\n")[0] : name.components(separatedBy: ".").last ?? name
        return place(of: near, in: source)
    }

    /// Where a word stands by itself, or else where these letters do.
    private static func place(of word: String, in source: String) -> NSRange? {
        guard !word.isEmpty else { return nil }
        let text = source as NSString, all = NSRange(location: 0, length: text.length)
        let whole = try? NSRegularExpression(pattern: "(?<![\\w$])\(NSRegularExpression.escapedPattern(for: word))(?![\\w$])", options: .caseInsensitive)
        let found = whole?.firstMatch(in: source, range: all)?.range ?? text.range(of: word, options: .caseInsensitive)
        return found.location == NSNotFound ? nil : found
    }
}
