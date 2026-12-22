import Foundation

/// The search of the logs, on this side of the server: words, "phrases" and `@field:value`, all of which
/// must fit; `OR` between two ways, `-` before what must not be.
enum LogQuery {
    static let levels = ["error", "warn", "info", "debug"]
    static let tags = ["service", "level", "deployment", "replica"]

    /// What stands between spaces, a phrase in quotes counting as one.
    static func tokens(_ q: String) -> [String] { q.matches(of: /(?:[^\s"]|"[^"]*"?)+/).map { String($0.output) } }

    /// The words a search looks for in the messages, to mark them where they are.
    static func words(in q: String) -> [String] {
        let words = tokens(q).filter { t in
            !t.hasPrefix("@") && !t.hasPrefix("-@") && !(t.hasPrefix("-") && t.count > 1) && !["and", "or"].contains(t.lowercased())
        }.flatMap { $0.replacing("\"", with: "").split(separator: "*").map(String.init) }
        // The longest first: "timeouts" before "time", or only the beginning would be marked.
        return Array(Set(words)).sorted { $0.count > $1.count }
    }

    /// A value as a filter can hold it: the start of a long one, * where a quote stands or a line ends.
    static func filter(_ name: String, _ value: String, not: Bool = false) -> String {
        var v = value.replacing(/["\n\r]+/, with: "*")
        if v.count > 80 { v = v.prefix(80) + "*" }
        return "\(not ? "-" : "")@\(name):\(v.contains(where: \.isWhitespace) ? "\"\(v)\"" : v)"
    }

    /// The search with one more condition; between the ways of an OR it belongs to each of them.
    static func narrowed(_ q: String, by filter: String) -> String {
        var ways: [[String]] = [[]]
        for t in tokens(q) { if t.lowercased() == "or" { ways.append([]) } else { ways[ways.count - 1].append(t) } }
        return ways.enumerated().filter { !$1.isEmpty || $0 == 0 }.map { ($1.contains(filter) ? $1 : $1 + [filter]).joined(separator: " ") }.joined(separator: " OR ")
    }

    struct Suggestion: Equatable, Identifiable {
        let text: String
        /// Complete as it stands: choosing it searches. A tag without its value goes on to its values.
        let whole: Bool
        var id: String { text }
    }

    /// What a search can name. It is asked for only once suggestions show.
    struct Vocabulary {
        /// Left empty where there is one service only.
        var services: [String] = []
        /// Fields of recent structured lines.
        var fields: () -> [String] = { [] }
        /// The values a field, or a tag, was seen with.
        var values: (String) -> [String] = { _ in [] }
    }

    /// The word at the end of the field, which is the one being written.
    static func lastWord(_ text: String) -> String {
        var quoted = false, word = ""
        for c in text {
            if c == "\"" { quoted.toggle() }
            if c.isWhitespace, !quoted { word = "" } else { word.append(c) }
        }
        return word
    }

    private static func starts(_ a: String, _ b: String) -> Bool { a.lowercased().hasPrefix(b.lowercased()) }
    private static func values(_ name: String, _ v: Vocabulary) -> [String] { name == "service" ? v.services : name == "level" ? levels : v.values(name) }

    /// Whether a search can be tried as it stands, or its last word is still being written: a tag, or
    /// the beginning of a value it has.
    static func readable(_ text: String, _ v: Vocabulary? = nil) -> Bool {
        let w = lastWord(text)
        if w.filter({ $0 == "\"" }).count % 2 == 1 { return false }
        if w == "-" || w.wholeMatch(of: /-?@[^:]*:?/) != nil { return false }
        guard let v, let m = w.wholeMatch(of: /-?@([^:]+):(.+)/) else { return true }
        let part = String(m.2).replacing("\"", with: ""), known = values(String(m.1), v)
        return known.contains(part) || !known.contains { starts($0, part) }
    }

    static func suggestions(_ text: String, _ v: Vocabulary) -> [Suggestion] {
        let word = lastWord(text), not = word.hasPrefix("-")
        let bare = not ? String(word.dropFirst()) : word
        let dash = not ? "-" : ""
        let fields = v.fields().filter { !tags.contains($0) }
        let known = tags.filter { $0 != "service" || !v.services.isEmpty }
        func tag(_ t: String) -> Suggestion { Suggestion(text: "\(dash)@\(t):", whole: false) }

        if bare.hasPrefix("@") {
            if let colon = bare.firstIndex(of: ":"), colon > bare.index(after: bare.startIndex) {
                let name = String(bare[bare.index(after: bare.startIndex)..<colon])
                let part = String(bare[bare.index(after: colon)...]).replacing("\"", with: "")
                return values(name, v).filter { starts($0, part) && $0 != part }.prefix(50).map { Suggestion(text: filter(name, $0, not: not), whole: true) }
            }
            return (known + fields).filter { starts($0, String(bare.dropFirst())) }.map(tag)
        }
        if bare.isEmpty {
            return (text.trimmingCharacters(in: .whitespaces).isEmpty ? [Suggestion(text: "@level:error", whole: true)] : []) + (known + fields).map(tag)
        }
        if bare.count < 2 || bare.contains("\"") { return [] }
        // A plain word may be the name of something: the search it probably means, below the one it is.
        let meant = levels.filter { starts($0, bare) }.map { Suggestion(text: filter("level", $0, not: not), whole: true) }
            + v.services.filter { starts($0, bare) }.map { Suggestion(text: filter("service", $0, not: not), whole: true) }
            + fields.filter { starts($0, bare) }.map(tag)
        return Array(meant.prefix(6))
    }

    /// The text of the field once a suggestion is taken in place of the word being written.
    static func taken(_ text: String, _ s: Suggestion) -> String { text.dropLast(lastWord(text).count) + s.text + (s.whole ? " " : "") }
}

extension [LogRecord] {
    /// The fields of some lines.
    var fieldNames: [String] { Set(flatMap { $0.attributes.map(\.name) }).sorted() }

    /// The values a field, or a tag, has in some lines, the ones used last first.
    func values(of name: String) -> [String] {
        var seen: [String] = [], known: Set<String> = []
        for l in reversed() where seen.count < 50 {
            let v: String? = switch name {
            case "deployment": l.deployment
            case "replica": l.replica
            case "stream": l.stream
            default:
                switch l.attributes.first(where: { $0.name == name })?.value {
                case .string(let s)?: s.count <= 200 ? s : nil
                case .number(let n)?: n
                case .bool(let b)?: b ? "true" : "false"
                default: nil
                }
            }
            if let v, !v.isEmpty, known.insert(v).inserted { seen.append(v) }
        }
        return seen
    }
}
