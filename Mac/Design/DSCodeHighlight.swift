import SwiftUI

/// Colours a snippet in the dashboard's code colours (--syntax-*): JSON's keys, strings and
/// literals; a shell's keywords, NAME=value assignments, quoted strings, flags and comments.
/// What it does not know stays in the foreground.
enum DSCodeHighlight {
    enum Language { case json, shell }

    /// JSON when it starts as an object or a list, a shell otherwise.
    static func guess(_ code: String) -> Language {
        let start = code.drop(while: \.isWhitespace).first
        return start == "{" || start == "[" ? .json : .shell
    }

    static func highlight(_ code: String, as language: Language? = nil) -> AttributedString {
        switch language ?? guess(code) {
        case .json: json(code)
        case .shell: shell(code)
        }
    }

    private static func piece(_ text: some StringProtocol, _ color: Color) -> AttributedString {
        var a = AttributedString(String(text))
        a.foregroundColor = color
        return a
    }

    // MARK: JSON

    private static func json(_ code: String) -> AttributedString {
        var out = AttributedString()
        let chars = Array(code)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\"" {
                var j = i + 1
                while j < chars.count, chars[j] != "\"" { j += chars[j] == "\\" ? 2 : 1 }
                j = min(j + 1, chars.count)
                // A string followed by ":" is a key.
                var k = j
                while k < chars.count, chars[k] == " " { k += 1 }
                let isKey = k < chars.count && chars[k] == ":"
                out += piece(String(chars[i..<j]), isKey ? DS.syntaxNumber : DS.syntaxString)
                i = j
            } else if c == "-" || c.isNumber {
                var j = i + 1
                while j < chars.count, chars[j].isNumber || ".eE+-".contains(chars[j]) { j += 1 }
                out += piece(String(chars[i..<j]), DS.syntaxLiteral)
                i = j
            } else if c.isLetter {
                var j = i
                while j < chars.count, chars[j].isLetter { j += 1 }
                let word = String(chars[i..<j])
                out += piece(word, ["true", "false", "null"].contains(word) ? DS.syntaxLiteral : DS.fg)
                i = j
            } else {
                out += piece(String(c), "{}[],:".contains(c) ? DS.fgSubtle : DS.fg)
                i += 1
            }
        }
        return out
    }

    // MARK: Shell

    private static let keywords: Set<String> = ["export", "set", "unset", "if", "then", "else", "fi", "for", "do", "done", "sudo"]

    private static func shell(_ code: String) -> AttributedString {
        var out = AttributedString()
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
        for (n, line) in lines.enumerated() {
            if n > 0 { out += AttributedString("\n") }
            if line.drop(while: { $0 == " " }).hasPrefix("#") {
                out += piece(line, DS.fgSubtle)
                continue
            }
            var first = true
            var rest = Substring(line)
            while !rest.isEmpty {
                let spaces = rest.prefix(while: { $0 == " " || $0 == "\t" })
                if !spaces.isEmpty { out += AttributedString(String(spaces)); rest = rest.dropFirst(spaces.count); continue }
                let word: Substring
                if rest.first == "\"" || rest.first == "'" {
                    let quote = rest.first!
                    let end = rest.dropFirst().firstIndex(of: quote).map { rest.index(after: $0) } ?? rest.endIndex
                    word = rest[rest.startIndex..<end]
                } else {
                    word = rest.prefix(while: { $0 != " " && $0 != "\t" })
                }
                rest = rest.dropFirst(word.count)
                if keywords.contains(String(word)) {
                    out += piece(word, DS.syntaxType)
                    continue
                }
                if let eq = word.firstIndex(of: "="), word.first?.isLetter == true || word.first == "_",
                   word[..<eq].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) {
                    out += piece(word[..<eq], DS.syntaxNumber)
                    out += piece("=", DS.fgSubtle)
                    out += piece(word[word.index(after: eq)...], DS.syntaxString)
                } else if word.first == "\"" || word.first == "'" {
                    out += piece(word, DS.syntaxString)
                } else if word.hasPrefix("-") {
                    out += piece(word, DS.fgMuted)
                } else if first {
                    // The command itself.
                    var a = piece(word, DS.fg)
                    a.font = .system(size: DS.Text.caption, weight: .semibold, design: .monospaced)
                    out += a
                } else {
                    out += piece(word, DS.fg)
                }
                first = false
            }
        }
        return out
    }
}
