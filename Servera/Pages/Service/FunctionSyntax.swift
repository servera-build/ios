#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// A function file's colours, as the dashboard's editor gives them (--syntax-*):
/// keywords, strings, numbers and types in their own colour, comments quiet and in italics. One
/// pass of one pattern per language, so a // inside a string stays part of the string.
@MainActor
enum FnSyntax {
    static let font = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    static let italic: UIFont = {
        #if os(iOS)
        let descriptor = font.fontDescriptor.withSymbolicTraits(.traitItalic) ?? font.fontDescriptor
        return UIFont(descriptor: descriptor, size: 13)
        #else
        return UIFont(descriptor: font.fontDescriptor.withSymbolicTraits(.italic), size: 13) ?? font
        #endif
    }()
    static let medium = UIFont.monospacedSystemFont(ofSize: 13, weight: .medium)

    static let text = dynamic(dark: 0xF5F5F7, light: 0x1D1D1F)
    static let muted = dynamic(dark: 0xAEAEB2, light: 0x58585D)
    static let subtle = dynamic(dark: 0x8E8E93, light: 0x6E6E73)
    static let string = dynamic(dark: 0x8BD5A0, light: 0x17763A)
    static let number = dynamic(dark: 0x7CB7FF, light: 0x0A58B8)
    static let literal = dynamic(dark: 0xF2A46B, light: 0xA65200)
    static let type = dynamic(dark: 0xC3A6FF, light: 0x6A3FC0)

    static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        return style
    }()

    static var base: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: text, .paragraphStyle: paragraph]
    }

    /// Colours the whole of a file's text in place.
    static func highlight(_ storage: NSTextStorage, path: String) {
        let whole = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.setAttributes(base, range: whole)
        if let grammar = Grammar.for(path) {
            let source = storage.string
            grammar.pattern.enumerateMatches(in: source, range: whole) { match, _, _ in
                guard let match else { return }
                for (index, role) in grammar.roles.enumerated() {
                    let range = match.range(at: index + 1)
                    guard range.location != NSNotFound else { continue }
                    let word = (source as NSString).substring(with: range)
                    style(storage, range, role: role, word: word, grammar: grammar)
                    break
                }
            }
        }
        storage.endEditing()
    }

    private static func style(_ storage: NSTextStorage, _ range: NSRange, role: Role, word: String, grammar: Grammar) {
        switch role {
        case .comment:
            storage.addAttributes([.foregroundColor: subtle, .font: italic], range: range)
        case .string:
            storage.addAttribute(.foregroundColor, value: string, range: range)
        case .number:
            storage.addAttribute(.foregroundColor, value: number, range: range)
        case .key:
            storage.addAttribute(.foregroundColor, value: type, range: range)
        case .heading:
            storage.addAttributes([.foregroundColor: literal, .font: medium], range: range)
        case .word:
            if grammar.keywords.contains(word) {
                storage.addAttribute(.foregroundColor, value: type, range: range)
            } else if grammar.atoms.contains(word) {
                storage.addAttribute(.foregroundColor, value: number, range: range)
            } else if let first = word.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first) {
                storage.addAttribute(.foregroundColor, value: literal, range: range)
            }
        }
    }

    enum Role { case comment, string, number, key, heading, word }

    /// One language: a pattern whose capture groups are, in order, the roles given.
    struct Grammar {
        let pattern: NSRegularExpression
        let roles: [Role]
        var keywords: Set<String> = []
        var atoms: Set<String> = []

        static func `for`(_ path: String) -> Grammar? {
            let ext = (path as NSString).pathExtension.lowercased()
            switch ext {
            case "ts", "tsx", "mts", "cts", "js", "jsx", "mjs", "cjs": return script
            case "py": return python
            case "go": return go
            case "php": return php
            case "json": return json
            case "yml", "yaml", "toml": return config
            case "md", "markdown": return markdown
            case "css": return css
            default: return nil
            }
        }

        private static func make(_ parts: [(String, Role)], keywords: [String] = [], atoms: [String] = []) -> Grammar {
            let pattern = parts.map { "(\($0.0))" }.joined(separator: "|")
            return Grammar(pattern: try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]),
                           roles: parts.map(\.1), keywords: Set(keywords), atoms: Set(atoms))
        }

        private static let lineComment = #"//[^\n]*"#
        private static let blockComment = #"/\*[\s\S]*?(?:\*/|$(?![\s\S]))"#
        private static let hashComment = #"#[^\n]*"#
        private static let double = #""(?:\\.|[^"\\\n])*"?"#
        private static let single = #"'(?:\\.|[^'\\\n])*'?"#
        private static let number = #"\b(?:0[xX][0-9a-fA-F_]+|\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?n?)\b"#
        private static let word = #"[A-Za-z_$][A-Za-z0-9_$]*"#

        static let script = make([
            (lineComment, .comment), (blockComment, .comment),
            (#"`(?:\\.|[^`\\])*`?"#, .string), (double, .string), (single, .string),
            (number, .number), (word, .word),
        ], keywords: ["import", "export", "from", "default", "const", "let", "var", "function", "return", "if", "else", "for",
                      "while", "do", "switch", "case", "break", "continue", "new", "class", "extends", "async", "await", "try",
                      "catch", "finally", "throw", "typeof", "instanceof", "in", "of", "type", "interface", "as", "enum",
                      "implements", "public", "private", "protected", "readonly", "static", "yield", "delete", "void", "this",
                      "super", "satisfies", "declare", "namespace", "keyof"],
           atoms: ["true", "false", "null", "undefined", "NaN", "Infinity"])

        static let python = make([
            (hashComment, .comment),
            (#"(?:[rRbBfFuU]{0,2})(?:"""[\s\S]*?(?:"""|$(?![\s\S]))|'''[\s\S]*?(?:'''|$(?![\s\S])))"#, .string),
            (#"(?:[rRbBfFuU]{0,2})"# + double, .string), (#"(?:[rRbBfFuU]{0,2})"# + single, .string),
            (number, .number), (word, .word),
        ], keywords: ["def", "class", "return", "if", "elif", "else", "for", "while", "in", "not", "and", "or", "is", "import",
                      "from", "as", "with", "try", "except", "finally", "raise", "lambda", "yield", "async", "await", "pass",
                      "break", "continue", "global", "nonlocal", "del", "assert", "match", "case"],
           atoms: ["True", "False", "None"])

        static let go = make([
            (lineComment, .comment), (blockComment, .comment),
            (#"`[^`]*`?"#, .string), (double, .string), (#"'(?:\\.|[^'\\\n])+'"#, .string),
            (number, .number), (word, .word),
        ], keywords: ["package", "import", "func", "return", "if", "else", "for", "range", "switch", "case", "default", "break",
                      "continue", "go", "defer", "select", "chan", "map", "struct", "interface", "type", "var", "const",
                      "fallthrough", "goto"],
           atoms: ["true", "false", "nil", "iota"])

        static let php = make([
            (lineComment, .comment), (blockComment, .comment), (hashComment, .comment),
            (double, .string), (single, .string),
            (number, .number), (word, .word),
        ], keywords: ["function", "return", "if", "else", "elseif", "foreach", "for", "while", "as", "echo", "new", "class",
                      "public", "private", "protected", "static", "use", "namespace", "require", "require_once", "include",
                      "try", "catch", "throw", "fn", "match", "array", "isset", "unset", "extends", "implements"],
           atoms: ["true", "false", "null", "TRUE", "FALSE", "NULL"])

        static let json = make([
            (#""(?:\\.|[^"\\\n])*"(?=\s*:)"#, .key), (double, .string), (#"-?"# + number, .number), (word, .word),
        ], atoms: ["true", "false", "null"])

        static let config = make([
            (hashComment, .comment), (#"^[ \t-]*[A-Za-z0-9_."'-]+(?=\s*[:=])"#, .key),
            (double, .string), (single, .string), (number, .number), (word, .word),
        ], atoms: ["true", "false", "null", "yes", "no", "on", "off"])

        static let markdown = make([
            (#"^#{1,6}[^\n]*"#, .heading), (#"`[^`\n]*`"#, .string),
        ])

        static let css = make([
            (blockComment, .comment), (double, .string), (single, .string),
            (#"#[0-9a-fA-F]{3,8}\b"#, .number), (number, .number), (#"[a-z-]+(?=\s*:)"#, .key),
        ])
    }

    private static func dynamic(dark: UInt32, light: UInt32) -> UIColor {
        UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }
}

extension String {
    /// Where a line begins and its column, both counted from 1, as a place without length.
    func lineRange(_ line: Int, _ column: Int) -> NSRange {
        let text = self as NSString
        var start = 0
        for _ in 1..<max(line, 1) {
            let end = NSMaxRange(text.lineRange(for: NSRange(location: start, length: 0)))
            if end >= text.length { break }
            start = end
        }
        let whole = text.lineRange(for: NSRange(location: start, length: 0))
        return NSRange(location: min(start + max(column - 1, 0), max(whole.location, NSMaxRange(whole) - 1)), length: 0)
    }
}
