import Foundation

/// Variables as .env text: what a file or a paste holds, and a list written as one.
enum Dotenv {
    struct Refusal: Equatable, Sendable {
        let line: Int
        let why: String
    }

    struct Parsed: Equatable, Sendable {
        var values: [String: String] = [:]
        /// The lines that could not be read, and why.
        var errors: [Refusal] = []
    }

    static func isName(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, key.utf8.count <= 256 else { return false }
        return !("0"..."9").contains(first) && key.unicodeScalars.allSatisfy(isNameLetter)
    }

    static func isNameLetter(_ c: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(c) || ("A"..."Z").contains(c) || ("0"..."9").contains(c) || c == "_"
    }

    /// Reads KEY=value lines: comments, `export`, and values in single, double or back quotes, which
    /// may run over several lines.
    static func parse(_ text: String) -> Parsed {
        var out = Parsed()
        // Scalars, because "\r\n" is one Character.
        var all = Array(text.unicodeScalars)
        if all.first == "\u{FEFF}" { all.removeFirst() }
        var lines: [[Unicode.Scalar]] = [[]]
        for (i, c) in all.enumerated() {
            if c == "\n" || c == "\r" {
                if c == "\n", i > 0, all[i - 1] == "\r" { continue }
                lines.append([])
            } else {
                lines[lines.count - 1].append(c)
            }
        }
        var i = 0
        while i < lines.count {
            defer { i += 1 }
            func refuse(_ why: String) { out.errors.append(Refusal(line: i + 1, why: why)) }
            var line = trimmed(lines[i])
            if line.starts(with: Array("export".unicodeScalars)), line.count > 6, line[6].properties.isWhitespace {
                line = trimmed(Array(line.dropFirst(6)))
            }
            guard let first = line.first, first != "#" else { continue }
            guard let equals = line.firstIndex(of: "="), equals > 0 else {
                refuse("expected NAME=value")
                continue
            }
            let key = string(trimmed(Array(line[..<equals])))
            guard isName(key) else {
                refuse("“\(key)” cannot be a variable's name")
                continue
            }
            let value = Array(line[(equals + 1)...])
            guard let quote = trimmed(value).first, quote == "\"" || quote == "'" || quote == "`" else {
                // Only a "#" after a space starts a comment, so COLOR=#fff is a colour.
                let comment = value.indices.dropFirst().first { value[$0] == "#" && value[$0 - 1].properties.isWhitespace }
                out.values[key] = string(trimmed(Array(value[..<(comment ?? value.endIndex)])))
                continue
            }
            // The rest of the text as it stands, so that a value over several lines keeps its own spaces.
            let raw = lines[i]
            let from = raw[raw.firstIndex(of: "=")!...].firstIndex(of: quote)! + 1
            var rest = Array(raw[from...])
            for more in lines[(i + 1)...] { rest.append("\n"); rest += more }
            guard let end = closing(rest, quote) else {
                refuse("the quote after \(key)= is never closed")
                continue
            }
            let body = Array(rest[..<end])
            i += body.count { $0 == "\n" }
            let after = trimmed(Array(rest[(end + 1)...].prefix { $0 != "\n" }))
            if let mark = after.first, mark != "#" {
                refuse("text after the closing quote of \(key)")
                continue
            }
            out.values[key] = string(quote == "\"" ? unescaped(body) : body)
        }
        return out
    }

    /// Writes variables as NAME=value lines, by name, so that `parse` reads the same back.
    static func write(_ values: [String: String]) -> String {
        values.keys.sorted().map { "\($0)=\(written(values[$0]!))" }.joined(separator: "\n")
    }

    /// The variables in a text that was pasted where nobody asked for one: none unless it is .env text,
    /// so that a key, a snippet of code or a sentence is never taken for it.
    static func pasted(_ text: String) -> Parsed? {
        // A key in base64 ends in equal signs of its own: read as NAME= it would stand there as a name.
        guard text.contains("="), text.wholeMatch(of: #/\s*[\w+\/-]+={1,2}\s*/#) == nil else { return nil }
        let parsed = parse(text)
        return !parsed.values.isEmpty && parsed.errors.count < parsed.values.count ? parsed : nil
    }

    /// One value as it stands after NAME=, quoted only where `parse` would not read it back as it is.
    private static func written(_ value: String) -> String {
        let all = Array(value.unicodeScalars)
        guard all.contains(where: { $0.properties.isWhitespace || "#\"'`\\".unicodeScalars.contains($0) }) else { return value }
        // JSON and Windows paths stay readable in single quotes.
        if all.contains(where: { $0 == "\"" || $0 == "\\" }), !all.contains(where: { $0 == "'" || $0 == "\n" || $0 == "\r" }) { return "'\(value)'" }
        var out = "\""
        for c in all {
            switch c {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            default: out.unicodeScalars.append(c)
            }
        }
        return out + "\""
    }

    /// Where a quoted value ends. Only a double-quoted one has escapes.
    private static func closing(_ text: [Unicode.Scalar], _ quote: Unicode.Scalar) -> Int? {
        var i = 0
        while i < text.count {
            if quote == "\"", text[i] == "\\" { i += 1 } else if text[i] == quote { return i }
            i += 1
        }
        return nil
    }

    private static func unescaped(_ body: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        var i = 0
        while i < body.count {
            guard body[i] == "\\", i + 1 < body.count else { out.append(body[i]); i += 1; continue }
            switch body[i + 1] {
            case "n": out.append("\n")
            case "r": out.append("\r")
            case "\"": out.append("\"")
            case "\\": out.append("\\")
            default: out += [body[i], body[i + 1]]
            }
            i += 2
        }
        return out
    }

    private static func trimmed(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        guard let from = s.firstIndex(where: { !$0.properties.isWhitespace }), let to = s.lastIndex(where: { !$0.properties.isWhitespace }) else { return [] }
        return Array(s[from...to])
    }

    private static func string(_ s: [Unicode.Scalar]) -> String {
        var out = String.UnicodeScalarView()
        out.append(contentsOf: s)
        return String(out)
    }
}
