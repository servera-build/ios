import Foundation

/// Code told apart by its parts, so that it can be coloured where it is written and where it is shown:
/// the dashboard's web/src/lib/syntax.ts, with the same languages and the same rules. Each language is
/// read closely enough for a field or a snippet: nothing here is checked, and what no part names is
/// only text.
enum Syntax {
    enum Lang: String, CaseIterable, Sendable {
        case shell, json, yaml, env, headers
        /// Headers side by side, a comma between them, as a list of changes shows them.
        case headerList
        case sql
        /// A document or a filter as mongosh writes it.
        case mongo
        case xml, markdown
        /// One value: an address, a number, JSON, or just text.
        case value
        /// What a program or a server printed: JSON in it is read, the rest is text.
        case output
        /// No code: nothing in it is coloured but references.
        case text
    }

    enum Kind: String, Sendable { case key, string, number, literal, comment, punct, variable, reference }

    struct Part: Equatable, Sendable {
        /// Counted as NSString counts, for a text view.
        let range: NSRange
        let kind: Kind
    }

    /// Longer than this it is shown as it is: nobody reads colours in it, and each letter typed would wait for them.
    static let most = 60_000

    /// The parts of a text that have a colour, in order.
    static func parts(_ text: String, _ lang: Lang) -> [Part] {
        let length = text.utf16.count
        guard length > 0, length <= most else { return [] }
        // A ${{reference}} is one part wherever it stands: the language reads over it, and it is put back.
        let refs = text.contains("${{") ? Reference.split(text).filter { $0.reference != nil }.map(\.range) : []
        guard !refs.isEmpty else {
            var reader = Reader(text)
            reader.read(lang)
            return reader.out
        }
        let masked = NSMutableString(string: text)
        for r in refs { masked.replaceCharacters(in: r, with: String(repeating: "\u{E000}", count: r.length)) }
        var reader = Reader(masked as String)
        reader.read(lang)
        var out: [Part] = [], next = 0
        for part in reader.out {
            var at = part.range.location
            let end = NSMaxRange(part.range)
            while next < refs.count, refs[next].location < end {
                let r = refs[next]
                if r.location > at { out.append(Part(range: NSRange(location: at, length: r.location - at), kind: part.kind)) }
                out.append(Part(range: r, kind: .reference))
                at = max(at, NSMaxRange(r))
                next += 1
            }
            if end > at { out.append(Part(range: NSRange(location: at, length: end - at), kind: part.kind)) }
        }
        out += refs[next...].map { Part(range: $0, kind: .reference) }
        return out
    }

    /// Whether it is written as JSON, as far as it goes: a line that begins with [time] is not.
    static func looksJSON(_ text: String) -> Bool { Reader(text).has(Patterns.jsonStart, NSRange(location: 0, length: text.utf16.count)) }
}

// MARK: - The patterns

/// The dashboard's own, written for this engine. A `$` here also stands before a last line's end, so the
/// end of a text is `\z`. What repeats never gives back (`++`): the engine would keep a step for every
/// letter of a long text, and nothing here needs one back.
private enum Patterns {
    /// Letters of a name; `\w` would be those of every script here.
    private static let w = "A-Za-z0-9_"

    private static func made(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // A pattern written here is right, or the tests do not get past the first text.
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    static let filled = made(#"(\$\{[^}]*+\}?)"#)

    static let json = made(#"("(?:[^"\\\n]++|\\.)*+"(?=\s*+:))|("(?:[^"\\\n]++|\\.)*+"?)|(-?\b[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\b)|\b(true|false|null)\b|([{}\[\],:])"#)
    // Where a pattern begins is looked for this far back only: the engine has to know how far.
    static let mongo = made(#"((?:"[^"\n]*+"|'[^'\n]*+'|(?<![\#(w)$.])[\#(w)$.]++)(?=\s*+:))|("(?:[^"\\\n]++|\\.)*+"?|'(?:[^'\\\n]++|\\.)*+'?|(?=/)(?<=[:,\[(]\s{0,40})/(?:[^/\\\n]|\\.)++/[\#(w)]*+)|(-?\b[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\b)|\b(true|false|null|undefined|[A-Z][\#(w)]*+(?=\())|([{}\[\](),:])"#)

    static let jsonStart = made(#"^\s*+(?:\{\s*+(?:"|\}|\z)|\[\s*+(?:["{\[\]]|-?[0-9]+(?:\.[0-9]+)?\s*+[,\]]|(?:true|false|null)\b|\z))"#)
    static let xmlStart = made(#"^\s*+<(?:[A-Za-z][\#(w):.-]*+[\s/>]|[?!])"#)

    static let number = made(#"^-?[0-9]+(?:\.[0-9]+)?\z"#)
    static let literal = made(#"^(?:true|false|null)\z"#, .caseInsensitive)
    static let address = made(#"^([a-z][a-z0-9+.-]*+)(://)([^/?#\s]*+)([^?#\s]*+)(\?[^#\s]*+)?(#\S*+)?\z"#, .caseInsensitive)
    /// One that begins with a reference: ${{Postgres.DATABASE_URL}}?sslmode=require.
    static let after = made(#"^(\x{E000}[^?#\s]*+)(\?[^#\s]*+)\z"#)
    static let port = made(#"(:)([0-9]+)\z"#)
    static let query = made(#"((?<=[?&])[^?&=]++(?==))|([?&=])"#)
    static let middle = made(#"^…([^"]*+"(?=\s*+(?:[,:}\]]|\z)))?+([\s\S]*+)\z"#)
    static let named = made(#""\s*+:"#)

    static let env = made(#"(^[^\S\n]*+#.*$)|(^[^\S\n]*+)(export[^\S\n]++)?([^\s=#:]++)([^\S\n]*+(?:=|:(?=\s))(?:[^\S\n]*+(?!#))?+)("(?:[^"\\]++|\\[\s\S])*+"|'[^']*+'|`[^`]*+`|(?:(?![^\S\n]#).)*+)"#, .anchorsMatchLines)
    static let rest = made(#"([^\S\n]#.*+)"#)

    /// A line that goes on with a \ is only space.
    static let word = made(#"((?:\s++|\\\r?\n)++)|(#.*+)|('[^']*+'?|"(?:[^"\\]++|\\[\s\S])*+"?)|(\|\||&&|[|;&<>()]++)|(\$\{[^}]*+\}?|\$[\#(w)]++|\$\([^)]*+\)?)|((?:[^\s'"|;&<>()$\\]++|\\[\s\S]|\$(?![\#(w){(]))++)"#)
    static let assigned = made(#"^[\#(w)]++="#)
    static let before = made(#"^(?:sudo|exec|env|export|time|nohup|then|do|else|if|while)\z"#)
    static let option = made(#"^--?[A-Za-z]"#)
    static let redirect = made(#"[<>]&?\z"#)
    /// Options that take the next word, of what stands before a command.
    static let takes = ["sudo": made(#"^-[ughpCDRT]\z"#), "env": made(#"^-[uC]\z"#), "exec": made(#"^-a\z"#), "time": made(#"^-[fo]\z"#)]

    static let header = made(#"^(\s*+[^\s:]++)(\s*+:)([^\n]*+)\z"#)
    static let headerStart = made(#"(?<=, )(?=[\#(w)-]++: )"#)

    static let sql = made(#"(--.*+|/\*[\s\S]*?(?:\*/|\z))|('(?:[^']++|'')*+'?|"[^"]*+"?|`[^`]*+`?)|\b([0-9]+(?:\.[0-9]+)?)\b|\b(true|false|null)\b|\b(select|from|where|and|or|not|in|is|as|on|join|left|right|inner|outer|full|cross|lateral|group|order|by|having|limit|offset|union|all|distinct|insert|into|values|update|set|delete|create|alter|drop|table|index|view|if|exists|primary|foreign|key|references|unique|default|returning|with|recursive|case|when|then|else|end|like|ilike|between|asc|desc|begin|commit|rollback|explain|analyze|vacuum|using|over|partition|for|do|nothing|conflict|show|grant|revoke|to|cascade|constraint|add|column|truncate|copy|interval)\b|((?:[(),;=<>*+%|!]|-(?!-)|/(?!\*))++)"#, .caseInsensitive)

    static let xml = made(#"(<!--[\s\S]*?(?:-->|\z))|(<[?!][^>]*+>?)|(</?[\#(w):.-]++|/?>)|((?<![\#(w):.-])[\#(w):.-]++(?==["']))|((?<==)(?:"[^"<>]*+"|'[^'<>]*+'))"#)

    static let heading = made(#"^#{1,6}\s"#)
    static let point = made(#"^\s*+(?:[-*]|[0-9]++\.)\s"#)
    static let inline = made(#"(`[^`]++`)|(https?://[^\s`)]++)"#)

    static let jsonLine = made(#"^\s*+(?:"(?:[^"\\]++|\\.)*+"\s*+(?::.*+|,)?|[}\]],?)\s*+\z"#)

    static let yamlKey = made(#"^("[^"]*+"\s*+|'[^']*+'\s*+|[^\s#'"\-\[\]{},][^:#]*+|-(?=\S)[^:#]*+)(:)(?=\s|\z)"#)
    /// A value in quotes, or a list or map on one line: quotes, & and * mean something where one begins.
    static let yamlFlow = made(#"(\s#[^\n]*+\z)|(?:^|(?<=[\s,\[{:]))("(?:[^"\\]++|\\.)*+"?|'(?:[^']++|'')*+'?)|(\$\{[^}]*+\}?)|(?:^|(?<=[\s,\[{:]))([&*][\#(w).-]++)|(?:^|(?<=[\s,\[{]))(-?[0-9]+(?:\.[0-9]+)?(?=[\s,\]}]|\z))|(?:^|(?<=[\s,\[{]))(true|false|null|yes|no|on|off|~)(?=[\s,\]}]|\z)|([\[\]{},])"#, .caseInsensitive)
    /// An &anchor, an *alias or a !tag before a value.
    static let yamlName = made(#"^\s*+(?:[&*][^\s,\[\]{}]++|!\S*+)(?=\s|\z)"#)
    static let yamlOpens = made(#"^\s*+["'\[{]"#)
    static let yamlNote = made(#"\s#"#)
    static let yamlWord = made(#"^(?:true|false|null|yes|no|on|off|~)\z"#, .caseInsensitive)
}

// MARK: - Reading

/// Reads a text or a stretch of it, and keeps the parts it finds. `^` and `\z` are the ends of the
/// stretch, so each can be read as if it were alone.
private struct Reader {
    private let text: String
    private let ns: NSString
    private(set) var out: [Syntax.Part] = []

    init(_ text: String) {
        // Counted in the text's own units from here on; a Swift string would count its way to each place.
        // Not `NSString(string:)`: that leaves out a byte order mark, and each place would be one too early.
        ns = text as NSString
        self.text = ns as String
    }

    mutating func read(_ lang: Syntax.Lang) {
        let all = NSRange(location: 0, length: ns.length)
        switch lang {
        case .shell: shell(all)
        case .json: json(all)
        case .yaml: eachLine(all) { $0.yaml($1) }
        case .env: env(all)
        case .headers: eachLine(all) { $0.header($1) }
        case .headerList: headerList(all)
        case .sql: by(Patterns.sql, [.comment, .string, .number, .literal, .key, .punct], all)
        case .mongo: by(Patterns.mongo, [.key, .string, .number, .literal, .punct], all)
        case .xml: xml(all)
        case .markdown: eachLine(all) { $0.markdown($1) }
        case .value: value(all)
        case .output: output(all)
        case .text: break
        }
    }

    // MARK: Its tools

    /// Neighbours of one kind are one part.
    private mutating func add(_ range: NSRange, _ kind: Syntax.Kind) {
        guard range.location != NSNotFound, range.length > 0 else { return }
        if let last = out.last, last.kind == kind, NSMaxRange(last.range) == range.location {
            out[out.count - 1] = Syntax.Part(range: NSRange(location: last.range.location, length: last.range.length + range.length), kind: kind)
        } else {
            out.append(Syntax.Part(range: range, kind: kind))
        }
    }

    private func first(_ pattern: NSRegularExpression, _ range: NSRange) -> NSTextCheckingResult? { pattern.firstMatch(in: text, range: range) }
    func has(_ pattern: NSRegularExpression, _ range: NSRange) -> Bool { first(pattern, range) != nil }

    private func character(_ at: Int) -> UInt16 { ns.character(at: at) }
    private func isSpace(_ at: Int) -> Bool { UnicodeScalar(ns.character(at: at)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false }
    private func from(_ at: Int, to end: Int) -> NSRange { NSRange(location: at, length: max(0, end - at)) }

    private func trimmed(_ range: NSRange) -> NSRange {
        var start = range.location, end = NSMaxRange(range)
        while start < end, isSpace(start) { start += 1 }
        while end > start, isSpace(end - 1) { end -= 1 }
        return from(start, to: end)
    }

    /// Reads by a pattern whose groups are kinds, in the order given; what it leaves out is text.
    private mutating func by(_ pattern: NSRegularExpression, _ kinds: [Syntax.Kind], _ range: NSRange) {
        guard range.length > 0 else { return }
        for m in pattern.matches(in: text, range: range) {
            guard let n = kinds.indices.first(where: { m.range(at: $0 + 1).location != NSNotFound }) else { continue }
            add(m.range, kinds[n])
        }
    }

    private mutating func eachLine(_ range: NSRange, _ read: (inout Reader, NSRange) -> Void) {
        var at = range.location
        let end = NSMaxRange(range)
        while at < end {
            let found = ns.range(of: "\n", options: .literal, range: from(at, to: end))
            let stop = found.location == NSNotFound ? end : found.location
            if stop > at { read(&self, from(at, to: stop)) }
            at = stop + 1
        }
    }

    /// A string whose ${VARIABLES} are filled in.
    private mutating func string(_ range: NSRange) {
        var at = range.location
        for m in Patterns.filled.matches(in: text, range: range) {
            add(from(at, to: m.range.location), .string)
            add(m.range, .variable)
            at = NSMaxRange(m.range)
        }
        add(from(at, to: NSMaxRange(range)), .string)
    }
    private mutating func filled(_ range: NSRange) { by(Patterns.filled, [.variable], range) }

    // MARK: JSON and a value

    private mutating func json(_ range: NSRange) { by(Patterns.json, [.key, .string, .number, .literal, .punct], range) }
    private mutating func xml(_ range: NSRange) { by(Patterns.xml, [.comment, .comment, .key, .literal, .string], range) }
    private mutating func query(_ range: NSRange) { if range.location != NSNotFound { by(Patterns.query, [.literal, .punct], range) } }

    private mutating func address(_ range: NSRange) {
        if let m = first(Patterns.after, range) { return query(m.range(at: 2)) }
        guard let m = first(Patterns.address, range) else { return }
        add(m.range(at: 1), .key)
        add(m.range(at: 2), .punct)
        if let port = first(Patterns.port, m.range(at: 3)) {
            add(port.range(at: 1), .punct)
            add(port.range(at: 2), .number)
        }
        query(m.range(at: 5))
        add(m.range(at: 6), .comment)
    }

    /// The middle of a long JSON text, from the "…" it was cut at: that may have been within a string.
    private mutating func middle(_ range: NSRange) -> Bool {
        guard range.length > 0, character(range.location) == 0x2026, let m = first(Patterns.middle, range), has(Patterns.named, range) else { return false }
        add(m.range(at: 1), .string)
        json(m.range(at: 2))
        return true
    }

    private mutating func value(_ range: NSRange) {
        guard range.length > 0, !middle(range) else { return }
        if has(Patterns.jsonStart, range) { return json(range) }
        if has(Patterns.xmlStart, range) { return xml(range) }
        let inner = trimmed(range)
        guard inner.length > 0 else { return }
        if has(Patterns.number, inner) { add(inner, .number) }
        else if has(Patterns.literal, inner) { add(inner, .literal) }
        else { address(inner) }
    }

    // MARK: .env

    /// The lines of a .env file; a value in quotes may go on over several.
    private mutating func env(_ range: NSRange) {
        var last = range.location
        for m in Patterns.env.matches(in: text, range: range) {
            // What follows a value on its line: a comment.
            by(Patterns.rest, [.comment], from(last, to: m.range.location))
            last = NSMaxRange(m.range)
            if m.range(at: 1).location != NSNotFound { add(m.range(at: 1), .comment); continue }
            add(m.range(at: 3), .literal)
            add(m.range(at: 4), .key)
            add(m.range(at: 5), .punct)
            let what = m.range(at: 6)
            guard what.length > 0 else { continue }
            switch character(what.location) {
            case 34: add(what, .string)
            case 39, 96: quoted(what)
            default: value(what)
            }
        }
        by(Patterns.rest, [.comment], from(last, to: NSMaxRange(range)))
    }

    /// JSON stands in quotes there, to keep its own.
    private mutating func quoted(_ range: NSRange) {
        let inner = from(range.location + 1, to: NSMaxRange(range) - 1)
        guard inner.length > 0, has(Patterns.jsonStart, inner) else { return add(range, .string) }
        add(NSRange(location: range.location, length: 1), .punct)
        json(inner)
        add(NSRange(location: NSMaxRange(range) - 1, length: 1), .punct)
    }

    // MARK: A shell command

    /// Whether a line ends in the space between two words, and not only goes on after a \.
    private func ends(_ space: NSRange) -> Bool {
        (space.location..<NSMaxRange(space)).contains { at in
            guard character(at) == 10 else { return false }
            let back = at > space.location && character(at - 1) == 13 ? at - 1 : at
            return back == space.location || character(back - 1) != 92
        }
    }

    private mutating func shell(_ range: NSRange) {
        // Where a command begins: at the start, after an operator or a line's end, and after what stands before one.
        var begins = true, apart = true
        /// sudo and the like, while the command after it has not come; and whether the next word belongs to an option of that.
        var led = "", taken = false
        for m in Patterns.word.matches(in: text, range: range) {
            let whole = m.range, end = NSMaxRange(whole)
            func took(_ group: Int) -> Bool { m.range(at: group).location != NSNotFound }
            if took(1) {
                if ends(whole) { begins = true; led = ""; taken = false }
                apart = true
                continue
            }
            let free = apart && begins && !taken
            var next = apart && taken // the command comes after it
            if apart { taken = false }
            if took(2), apart { add(whole, .comment) }
            else if took(3) { if character(whole.location) == 34 { string(whole) } else { add(whole, .string) } }
            else if took(4) {
                add(whole, .punct)
                begins = !has(Patterns.redirect, whole)
                led = ""
                taken = false
                apart = true
                continue
            } else if took(5) { add(whole, .variable) }
            else if free, let name = first(Patterns.assigned, whole)?.range {
                add(from(name.location, to: NSMaxRange(name) - 1), .literal)
                add(NSRange(location: NSMaxRange(name) - 1, length: 1), .punct)
                value(from(NSMaxRange(name), to: end))
                apart = false
                continue // the command comes after it
            } else if free, character(whole.location) != 45 {
                add(whole, .key)
                begins = has(Patterns.before, whole)
                led = begins ? ns.substring(with: whole) : ""
                apart = false
                continue
            } else if apart, has(Patterns.option, whole) {
                let sign = ns.range(of: "=", options: .literal, range: whole)
                add(sign.location == NSNotFound ? whole : from(whole.location, to: sign.location), .literal)
                if sign.location != NSNotFound {
                    add(sign, .punct)
                    value(from(NSMaxRange(sign), to: end))
                }
                if free, !led.isEmpty { next = true }
                taken = next && Patterns.takes[led].map { has($0, whole) } == true
            } else if apart { value(whole) }
            // A word that goes on, as in a"b", changes nothing about what comes.
            if apart { begins = next }
            apart = false
        }
    }

    // MARK: The others

    private mutating func header(_ line: NSRange) {
        guard let m = first(Patterns.header, line) else { return }
        add(m.range(at: 1), .key)
        add(m.range(at: 2), .punct)
        value(m.range(at: 3))
    }

    private mutating func headerList(_ range: NSRange) {
        var at = range.location
        for start in Patterns.headerStart.matches(in: text, range: range).map(\.range.location) + [NSMaxRange(range)] {
            let ends = start - at >= 2 && ns.substring(with: NSRange(location: start - 2, length: 2)) == ", "
            if start > at { header(from(at, to: ends ? start - 2 : start)) }
            if ends { add(NSRange(location: start - 2, length: 2), .punct) }
            at = start
        }
    }

    private mutating func markdown(_ line: NSRange) {
        if has(Patterns.heading, line) { return add(line, .key) }
        let point = first(Patterns.point, line)?.range ?? NSRange(location: line.location, length: 0)
        add(point, .punct)
        by(Patterns.inline, [.string, .number], from(NSMaxRange(point), to: NSMaxRange(line)))
    }

    private mutating func output(_ range: NSRange) {
        if has(Patterns.xmlStart, range) { return xml(range) }
        // A line that is JSON, or a line of JSON spread over several.
        eachLine(range) { if $0.has(Patterns.jsonStart, $1) || $0.has(Patterns.jsonLine, $1) { $0.json($1) } }
    }

    private mutating func yaml(_ line: NSRange) {
        var at = line.location
        let end = NSMaxRange(line)
        while at < end, isSpace(at) { at += 1 }
        guard at < end else { return }
        if character(at) == 35 { return add(from(at, to: end), .comment) }
        // A list item: "- ", or one in another, "- - ".
        while at < end, character(at) == 45, at + 1 == end || isSpace(at + 1) {
            let dash = at
            at += 1
            while at < end, isSpace(at) { at += 1 }
            add(from(dash, to: at), .punct)
        }
        guard at < end else { return }
        if let m = first(Patterns.yamlKey, from(at, to: end)) {
            add(trimmed(m.range(at: 1)), .key)
            add(m.range(at: 2), .punct)
            at = NSMaxRange(m.range)
        }
        yamlValue(from(at, to: end))
    }

    /// What stands after a key or a dash. Without quotes it is one value up to a comment, whatever is in it.
    private mutating func yamlValue(_ whole: NSRange) {
        var range = whole
        while let name = first(Patterns.yamlName, range)?.range {
            add(name, .literal)
            range = from(NSMaxRange(name), to: NSMaxRange(whole))
        }
        guard has(Patterns.yamlOpens, range) else {
            let note = first(Patterns.yamlNote, range)?.range.location ?? NSMaxRange(range)
            let plain = from(range.location, to: note), one = trimmed(plain)
            if has(Patterns.number, one) { add(plain, .number) } else if has(Patterns.yamlWord, one) { add(plain, .literal) } else { filled(plain) }
            return add(from(note, to: NSMaxRange(range)), .comment)
        }
        let start = out.count
        by(Patterns.yamlFlow, [.comment, .string, .variable, .literal, .number, .literal, .punct], range)
        // The strings among them are read once more, for the ${VARIABLES} in them.
        guard out[start...].contains(where: { $0.kind == .string }) else { return }
        let found = Array(out[start...])
        out.removeSubrange(start...)
        for part in found { if part.kind == .string { string(part.range) } else { add(part.range, part.kind) } }
    }
}
