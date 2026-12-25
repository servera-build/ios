import Foundation

/// What is wrong with a Compose file, or worth saying about it: one sentence, and the line it stands on
/// when that is known.
struct ComposeRemark: Equatable, Identifiable {
    var line: Int?
    var text: String
    /// Variables without which the file cannot be read.
    var needs: [String]?
    /// Nothing in the file is wrong: a link that did not answer, or Servera itself.
    var again = false
    var id: String { text }
}

/// The server's message about a file, in words for the person who has to mend it. The parser says where
/// it gave up ("line 5: did not find expected key"), not what to change; anything not known here is said
/// as it came. The rules are the dashboard's (features/compose/problem.ts).
struct ComposeProblem {
    private let file: ComposeLines

    init(_ content: String) { file = ComposeLines(content) }

    func read(_ message: String) -> ComposeRemark {
        var msg = Pattern.replace("^this is not a valid Compose file: ", in: message, with: "", caseless: true)
        msg = Pattern.replace(#"\s+"#, in: msg, with: " ").trimmingCharacters(in: .whitespaces)
        let spot = file.spot(msg)
        for (pattern, say) in Self.rules {
            guard let groups = Pattern.first(pattern, msg, caseless: pattern.hasPrefix("^circular")) else { continue }
            if var found = say(groups.map { $0 ?? "" }, file, spot) {
                found.text = found.text.replacingOccurrences(of: "{n}", with: found.line.map(String.init) ?? "")
                return found
            }
        }
        var rest = Pattern.replace(#"^((construct errors|validating compose\.yaml|line \d+): )+"#, in: msg, with: "")
        rest = Pattern.replace(": invalid compose project$", in: rest, with: "")
        if let last = rest.last { rest = rest.prefix(1).uppercased() + rest.dropFirst() + (".!?".contains(last) ? "" : ".") }
        return ComposeRemark(line: spot.line, text: rest)
    }

    /// What of a sound file does not come along: services of a profile, what it includes, and what only another
    /// Servera knows.
    func leftOut(_ plan: ComposePlan) -> [ComposeRemark] {
        let names = (plan.skipped ?? []).map(\.name)
        var out: [ComposeRemark] = []
        if let first = names.first {
            let text = switch names.count {
            case 1: "“\(first)” is not imported: it has a profile."
            case 2: "“\(first)” and “\(names[1])” are not imported: they have a profile."
            default: "\(names.count) services are not imported: they have a profile."
            }
            out.append(ComposeRemark(line: file.line(of: "services.\(first).profiles"), text: text))
        }
        if let line = file.find({ $0.hasPrefix("include:") }) { out.append(ComposeRemark(line: line, text: "The files this one includes are not imported.")) }
        for note in plan.notes ?? [] {
            if let key = Pattern.first(#"^(x-servera\.[^:]+): "#, note)?[1] { out.append(ComposeRemark(line: file.line(of: key), text: note)) }
        }
        return out
    }

    // MARK: Rules

    private typealias Rule = (String, @Sendable (_ m: [String], _ file: ComposeLines, _ spot: ComposeLines.Spot) -> ComposeRemark?)

    private static let takes = ["mapping": "settings below it, not a value", "array": "a list", "string": "a text", "integer": "a whole number",
                                "number": "a number", "boolean": "true or false"]
    private static let sections = ["volume": "volumes", "network": "networks", "secret": "secrets", "config": "configs"]
    private static let indented = "Line {n} is not indented like the ones above it."
    private static let quoted = "A quote is opened on line {n} and not closed."

    private static func list(_ names: [String]) -> String {
        names.count < 2 ? names.first ?? "" : "\(names.dropLast().joined(separator: ", ")) and \(names.last!)"
    }

    /// An odd number of quotes of one kind, an apostrophe in a word aside.
    private static func openQuote(_ l: String) -> Bool {
        let l = l.replacingOccurrences(of: "\\\"", with: "")
        return ["\"", #"(?<!\w)'|'(?!\w)"#].contains { Pattern.count($0, l) % 2 == 1 }
    }

    private static let rules: [Rule] = [
        (#"\(it needs ([^)]+)\)$"#, { m, f, _ in
            let needs = m[1].components(separatedBy: ", ")
            return ComposeRemark(line: f.find { l in needs.contains { l.contains("${\($0)") || l.contains("$\($0)") } }, text: "Give \(list(needs)) a value first.", needs: needs)
        }),
        (#"mapping key "(.+?)" already defined at line (\d+)"#, { m, _, s in ComposeRemark(line: s.line, text: "“\(m[1])” is here twice: it is already on line \(m[2]).") }),
        ("unknown anchor '(.+?)' referenced", { m, _, s in ComposeRemark(line: s.line, text: "“\(m[1])” is not defined in this file.") }),
        (#"expected ',' or '([\]}])'"#, { m, _, s in
            let opened = m[1] == "]" ? "[" : "{"
            return ComposeRemark(line: s.above.contains(opened) && !s.above.contains(m[1]) ? s.aboveLine : s.line, text: "A “\(m[1])” is missing on line {n}.")
        }),
        ("did not find expected node content", { _, _, s in
            guard let opened = Pattern.first(#"[\[{](?=[^\]}]*$)"#, s.at)?[0] else { return nil }
            return ComposeRemark(line: s.line, text: "A “\(opened == "[" ? "]" : "}")” is missing on line {n}.")
        }),
        ("expected '-' indicator", { _, _, s in ComposeRemark(line: s.line, text: "Line {n} is in a list: it starts with “-”.") }),
        // A quote left open is noticed further down, as something else.
        ("did not find expected|cannot start any token|could not find expected|are not allowed in this context|end of stream", { _, _, s in
            openQuote(s.above) ? ComposeRemark(line: s.aboveLine, text: quoted) : openQuote(s.at) ? ComposeRemark(line: s.line, text: quoted) : nil
        }),
        ("cannot start any token", { _, _, s in
            if Pattern.has(#"^ *\t"#, s.at) { return ComposeRemark(line: s.line, text: "Line {n} is indented with a tab: use spaces.") }
            let first = Pattern.first(#"(?::|^\s*-)\s+([^\s\w"'])"#, s.at)?[1]
            return ComposeRemark(line: s.line, text: first.map { "A value that starts with “\($0)” goes in quotes." } ?? "The value on line {n} goes in quotes.")
        }),
        ("could not find expected ':'", { _, f, s in ComposeRemark(line: f.nameless(s.line ?? 0), text: "A “:” is missing on line {n}.") }),
        ("mapping values are not allowed", { _, _, s in
            if !s.above.isEmpty, !Pattern.has(#":(\s|$)"#, s.above), !Pattern.has(#"^\s*- "#, s.above) { return ComposeRemark(line: s.aboveLine, text: "A “:” is missing on line {n}.") }
            if Pattern.count(#":\s"#, s.at) > 1 { return ComposeRemark(line: s.line, text: "The value on line {n} has a “:” in it: put it in quotes.") }
            return ComposeRemark(line: s.line, text: indented)
        }),
        ("did not find expected|are not allowed in this context", { _, _, s in ComposeRemark(line: s.line, text: indented) }),
        ("cannot (?:construct|unmarshal)", { _, _, s in s.line == 1 ? ComposeRemark(line: 1, text: "This is not a Compose file.") : nil }),
        ("^it has no services$", { _, _, _ in ComposeRemark(text: "This file has no services.") }),
        // Then what the file says, against what Compose knows.
        (#"(services\.\S+) must be an? (\w+)"#, { m, f, _ in ComposeRemark(line: f.line(of: m[1]), text: "“\(ComposeLines.last(m[1]))” takes \(takes[m[2]] ?? m[2]).") }),
        (#"(services\.\S+) false schema"#, { m, f, _ in ComposeRemark(line: f.line(of: m[1]), text: "Compose does not know “\(ComposeLines.last(m[1]))”.") }),
        (#"(services\S*) additional properties '(.+?)'"#, { m, f, _ in
            ComposeRemark(line: f.line(of: "\(m[1]).\(m[2])"), text: m[1] == "services" ? "A service cannot be called “\(m[2])”." : "Compose does not know “\(m[2])”.")
        }),
        (#"service "(.+?)" has neither an image"#, { m, f, _ in ComposeRemark(line: f.line(of: "services.\(m[1])"), text: "“\(m[1])” needs an image or a build.") }),
        (#"service "(.+?)" depends on undefined service "(.+?)""#, { m, f, _ in
            ComposeRemark(line: f.line(of: "services.\(m[1]).depends_on"), text: "“\(m[2])” is not a service of this file.")
        }),
        (#"service "(.+?)" refers to undefined (\w+) (.+?):"#, { m, f, _ in
            let section = sections[m[2]] ?? m[2]
            return ComposeRemark(line: f.line(of: "services.\(m[1]).\(section)"), text: "“\(m[3])” is not among the file's \(section).")
        }),
        (#"'services\[(.+?)\]\.(\S+)' invalid \w+: '(.*?)'"#, { m, f, _ in
            ComposeRemark(line: f.line(of: "services.\(m[1]).\(m[2])"), text: "“\(ComposeLines.last(m[2]))” cannot be “\(m[3])”.")
        }),
        (#"interpolating (services\.\S+): failed to cast.*parsing "(.*?)""#, { m, f, _ in
            ComposeRemark(line: f.only(m[2]) ?? f.line(of: m[1]), text: "“\(ComposeLines.last(m[1]))” cannot be “\(m[2])”.")
        }),
        (#"invalid interpolation format for (services\.\S+?)\.? "#, { m, f, _ in ComposeRemark(line: f.line(of: m[1]), text: "A “$” that starts no variable is written “$$”.") }),
        (#"invalid (?:host|container)Port: (.+)$"#, { m, f, _ in ComposeRemark(line: f.only(m[1]), text: "“\(m[1])” is not a port.") }),
        (#"open /?(.+?): no such file"#, { m, f, _ in ComposeRemark(line: f.only(m[1]), text: "\(m[1]) is not part of this import: put what it holds in this file.") }),
        ("^circular reference", { _, _, _ in ComposeRemark(text: "These services extend each other in a circle.") }),
    ]
}

/// The file by its lines, counted from 1 as the parser counts them.
struct ComposeLines: Sendable {
    /// Where the parser stopped: that line, and the one above it that says something.
    struct Spot { var line: Int?; var at = ""; var above = ""; var aboveLine: Int? }

    private let lines: [String]

    init(_ content: String) { lines = content.components(separatedBy: "\n") }

    /// A line that says nothing: empty, or a comment.
    private static func blank(_ l: String) -> Bool { l.first { !$0.isWhitespace }.map { $0 == "#" } ?? true }
    private static func indent(_ l: String) -> Int { l.prefix { $0.isWhitespace }.count }
    private static func steps(_ path: String) -> [String] { path.components(separatedBy: ".").filter { !$0.hasPrefix("[") } }
    static func last(_ path: String) -> String { steps(path).last ?? "" }

    /// The parser stops after the last line when something was left open: the last that says something
    /// is meant.
    func spot(_ msg: String) -> Spot {
        guard let said = Pattern.first(#"\bline (\d+)\b"#, msg)?[1].flatMap(Int.init), said > 0 else { return Spot() }
        let line = max(up(to: said), 1), above = up(to: line - 1)
        return Spot(line: line, at: lines[line - 1], above: above > 0 ? lines[above - 1] : "", aboveLine: above > 0 ? above : nil)
    }

    private func up(to n: Int) -> Int {
        var line = min(n, lines.count)
        while line > 0, Self.blank(lines[line - 1]) { line -= 1 }
        return line
    }

    /// The setting without its colon: this line, or the one whose list or text runs down to it.
    func nameless(_ line: Int) -> Int? {
        for i in stride(from: line, to: 0, by: -1) {
            let l = lines[i - 1]
            if Self.blank(l) || Pattern.has(#"^\s*- "#, l) { continue }
            if !Pattern.has(#":(\s|$)"#, l) { return i }
            if i < line { break }
        }
        return line > 0 ? line : nil
    }

    func find(_ test: (String) -> Bool) -> Int? { lines.firstIndex { !Self.blank($0) && test($0) }.map { $0 + 1 } }

    /// The one line that holds a word of the message.
    func only(_ word: String) -> Int? {
        let hits = word.isEmpty ? [] : lines.indices.filter { lines[$0].contains(word) }
        return hits.count == 1 ? hits[0] + 1 : nil
    }

    /// The line of a setting, by its path ("services.web.ports"), or of the last part of it that is there.
    func line(of path: String) -> Int? {
        var from = 0, parent = -1, line: Int?
        for key in Self.steps(path) {
            let pattern = #"^\s*(?:- )?["']?\#(NSRegularExpression.escapedPattern(for: key))["']?\s*:(\s|$)"#
            var at: Int?
            for i in from..<max(from, lines.count) where !Self.blank(lines[i]) {
                // The block has ended.
                if Self.indent(lines[i]) <= parent { break }
                if Pattern.has(pattern, lines[i]) { at = i; break }
            }
            guard let at else { return line }
            line = at + 1
            parent = Self.indent(lines[at])
            from = at + 1
        }
        return line
    }
}
