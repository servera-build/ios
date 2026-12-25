import Foundation

/// The .env files of a folder. Their values stay on this device until Deploy; what goes with the folder
/// is their names (ADR 0106, plan.NamesOnly).
enum FolderEnv {
    private static let line = NSRegularExpression.made(#"^(?:export\s+)?([A-Za-z_][A-Za-z0-9_.]*)\s*(?:=|:\s)\s*(.*)\z"#)

    /// The variables of a .env file. A quoted value may go on over several lines.
    static func read(_ content: String) -> [(name: String, value: String)] {
        let text = content.hasPrefix("\u{FEFF}") ? String(content.unicodeScalars.dropFirst()) : content
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [(String, String)] = []
        var i = 0
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            i += 1
            guard let match = Self.line.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let name = Range(match.range(at: 1), in: line), let rest = Range(match.range(at: 2), in: line) else { continue }
            var value = String(line[rest])
            if let quote = value.unicodeScalars.first, "\"'`".unicodeScalars.contains(quote), closing(value.unicodeScalars.dropFirst(), quote) == nil,
               let more = lines[i...].firstIndex(where: { closing($0.unicodeScalars[...], quote) != nil }) {
                value = ([value] + lines[i...more]).joined(separator: "\n")
                i = more + 1
            }
            out.append((String(line[name]), self.value(value.trimmingCharacters(in: .whitespacesAndNewlines))))
        }
        return out
    }

    /// Where the quote is that ends a value.
    private static func closing(_ text: Substring.UnicodeScalarView, _ quote: Unicode.Scalar) -> String.Index? {
        var i = text.startIndex
        while i < text.endIndex {
            if text[i] == quote { return i }
            if text[i] == "\\", quote == "\"" {
                i = text.index(after: i)
                if i == text.endIndex { return nil }
            }
            i = text.index(after: i)
        }
        return nil
    }

    /// A value without its quotes and without the note behind it.
    private static func value(_ text: String) -> String {
        let all = text.unicodeScalars
        if let quote = all.first, "\"'`".unicodeScalars.contains(quote), let end = closing(all.dropFirst(), quote) {
            let rest = String(all[all.index(after: end)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.isEmpty || rest.hasPrefix("#") && !rest.contains("\n") {
                let inside = all[all.index(after: all.startIndex)..<end]
                return (quote == "\"" ? unescaped(inside) : String(inside)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if text.hasPrefix("#") { return "" }
        return (text.range(of: " #").map { String(text[..<$0.lowerBound]) } ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unescaped(_ text: Substring.UnicodeScalarView) -> String {
        var out = String.UnicodeScalarView()
        var slash = false
        for c in text {
            if slash {
                switch c {
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "t": out.append("\t")
                case "\"", "\\", "$", "`": out.append(c)
                default: out.append("\\"); out.append(c)
                }
                slash = false
            } else if c == "\\" { slash = true } else { out.append(c) }
        }
        return String(out)
    }

    // MARK: Names

    private static let which = NSRegularExpression.made(#"^(?:[A-Z0-9]+_)*(?:DB|DATABASE)_(?:CONNECTION|DRIVER|TYPE|ENGINE|CLIENT|DIALECT|PROVIDER|ADAPTER|VENDOR)\z"#)
    private static let engine = NSRegularExpression.made(#"^(?:postgres.*|pg|pgsql|.*\.postgresql.*|cockroachdb|mysql.*|.*\.mysql|mariadb.*|mongo.*|sqlite.*|better-sqlite3?|.*\.sqlite3|turso|libsql|redis|valkey)\z"#, .caseInsensitive)
    /// The name of a kind of database, and not an address with a password in it.
    private static let word = NSRegularExpression.made(#"^[A-Za-z0-9_.+-]+\z"#)
    private static let here = NSRegularExpression.made(#"^(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[?::1\]?|host\.docker\.internal)(?::[0-9]+)?\z"#, .caseInsensitive)
    private static let plain = NSRegularExpression.made(#"^(?:true|false|yes|no|on|off|[01]|development|production|staging|test|local|debug|info|warn(?:ing)?|error)\z"#, .caseInsensitive)
    private static let hides = NSRegularExpression.made(#"passw|passphrase|secret|token|credential|private|dsn|(?:^|_)pass\z|(?:^|_)pwd\z|(?:^|_)keys?\z|api_?key"#, .caseInsensitive)
    private static let shown = NSRegularExpression.made(#"(?:public|publishable|site)_?key|key_?id\z|anon_key"#, .caseInsensitive)
    private static let page = NSRegularExpression.made(#"^https?://(?:localhost|127\.0\.0\.1|0\.0\.0\.0)(?::[0-9]+)?(?:/[A-Za-z0-9_./-]*)?\z"#, .caseInsensitive)
    private static let port = NSRegularExpression.made(#"(?:^|_)PORT\z"#)
    private static let number = NSRegularExpression.made(#"^[0-9]{2,5}\z"#)
    private static let file = NSRegularExpression.made(#"^file:|^sqlite|\.(?:db|sqlite3?)\z|^:memory:\z"#, .caseInsensitive)
    private static let noPath = NSRegularExpression.made(#"[;=\x{00}-\x{1f}\x{7f}]"#)
    private static let fileStart = NSRegularExpression.made(#"^(?:sqlite[a-z0-9+.-]*|file)://"#, .caseInsensitive)
    private static let scheme = NSRegularExpression.made(#"^[a-z][a-z0-9+.-]*://"#, .caseInsensitive)
    private static let near = NSRegularExpression.made(#"^[a-z][a-z0-9+.-]*://(?:[^/@\s]*@)?(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\]|host\.docker\.internal|[a-z0-9_-]+|10\.[0-9.]+|192\.168\.[0-9.]+)(?::[0-9]+)?(?:[/?#]\S*)?\z"#, .caseInsensitive)

    /// All that leaves this device of a .env before Deploy: the names in it, and of the values only what
    /// cannot be a secret and decides the plan: a switch, a port, an address of this computer, the path of
    /// a database file, what kind of database an address is for.
    static func namesOnly(_ content: String) -> String {
        read(content).map { "\($0.name)=\(told($0.name, $0.value))\n" }.joined()
    }

    private static func told(_ name: String, _ value: String) -> String {
        if value.isEmpty || which.finds(name) && word.finds(value) && engine.finds(value) || here.finds(value) { return value }
        if plain.finds(value) && (!hides.finds(name) || shown.finds(name)) || page.finds(value) || port.finds(name) && number.finds(value) { return value }
        let path = databaseFile(value)
        if !path.isEmpty { return path }
        if let start = scheme.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)).flatMap({ Range($0.range, in: value) }) {
            let kind = String(value[start])
            if !kind.lowercased().hasPrefix("http") { return kind + (near.finds(value) ? "localhost" : "") }
        }
        return "[kept]"
    }

    /// The path of a database file, without what is written behind it: a token may be. A list of settings is none.
    private static func databaseFile(_ value: String) -> String {
        let path = value.prefix { $0 != "?" }.description
        let rest = fileStart.stringByReplacingMatches(in: path, range: NSRange(path.startIndex..., in: path), withTemplate: "")
        return file.finds(path) && !noPath.finds(path) && !rest.contains("://") && !rest.contains("@") ? path : ""
    }
}
