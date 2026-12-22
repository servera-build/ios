import Foundation

// References to other variables: ${{KEY}}, ${{shared.KEY}}, ${{Service.KEY}}. What a value can use, the
// one being typed, a match that ranks them the way people type ("pgs" finds Postgres, "pgurl"
// Postgres.DATABASE_URL), and what to write instead of one that leads nowhere. Places in a text are
// counted as NSRange counts them.

struct Reference: Equatable, Sendable {
    /// The service it names, "shared", or nothing for the service the value belongs to.
    var scope: String
    var key: String

    /// What it says between its braces.
    var path: String { scope.isEmpty ? key : "\(scope).\(key)" }
    var isShared: Bool { Reference.same(scope, "shared") }

    static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }

    /// A piece of a value: text, or a reference as it is written.
    struct Part: Equatable, Sendable {
        let text: String
        let at: Int
        var reference: Reference?
        var range: NSRange { NSRange(location: at, length: text.utf16.count) }
    }

    /// The server's syntax (internal/server/vars.go refRe).
    private static let pattern = try! NSRegularExpression(pattern: #"\$\{\{\s*(?:([^{}]+?)\.)?([A-Za-z_][A-Za-z0-9_]*)\s*\}\}"#)

    /// A value in the order it is written: its text, and the references in it.
    static func split(_ value: String) -> [Part] {
        let all = value as NSString
        var out: [Part] = []
        var last = 0
        for match in pattern.matches(in: value, range: NSRange(location: 0, length: all.length)) {
            if match.range.location > last { out.append(Part(text: all.substring(with: NSRange(location: last, length: match.range.location - last)), at: last)) }
            let scope = match.range(at: 1).location == NSNotFound ? "" : named(all.substring(with: match.range(at: 1)))
            out.append(Part(text: all.substring(with: match.range), at: match.range.location, reference: Reference(scope: scope, key: all.substring(with: match.range(at: 2)))))
            last = match.range.upperBound
        }
        if last < all.length { out.append(Part(text: all.substring(from: last), at: last)) }
        return out
    }

    /// The one reference a value is, when it is that and nothing else.
    static func whole(_ value: String) -> Reference? {
        let parts = split(value.trimmingCharacters(in: .whitespacesAndNewlines))
        return parts.count == 1 ? parts[0].reference : nil
    }

    /// The name in a scope, without the quotes Railway puts around one with dots or spaces.
    private static func named(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 2, let mark = s.first, mark == "\"" || mark == "'", s.last == mark else { return s }
        return s.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// GET /projects/{id}/references: every variable a value in the environment can lead to.
struct References: Decodable, Sendable, Equatable {
    struct Scope: Decodable, Sendable, Equatable, Identifiable {
        let id: String
        let name: String
        let slug: String
        let kind: String
        var template: String?
        var icon: String?
        var sourceType: String?
        var repo: String?
        var own: [String]
        var provided: [String]
    }

    enum Gap: Sendable { case service, variable }

    var shared: [String]
    var services: [Scope]

    /// The service a scope names, by its name or its slug in any case, as the server looks it up.
    func service(_ scope: String) -> Scope? {
        services.first { Reference.same($0.name, scope) } ?? services.first { Reference.same($0.slug, scope) }
    }

    func service(id: String?) -> Scope? { id.flatMap { id in services.first { $0.id == id } } }

    /// The same with the names a list holds right now: the server's answer is a moment older than an
    /// edit. `of` is the service the list belongs to, none for the shared variables.
    func with(_ names: [String], of own: String?) -> References {
        var out = self
        guard let own else {
            out.shared = names
            return out
        }
        for i in out.services.indices where out.services[i].id == own {
            out.services[i].own = names
            out.services[i].provided.removeAll(where: names.contains)
        }
        return out
    }

    /// What a reference names that does not exist here; nothing when it leads somewhere.
    func gap(_ r: Reference, in own: String?) -> Gap? {
        if r.isShared { return shared.contains(r.key) ? nil : .variable }
        guard let service = r.scope.isEmpty ? service(id: own) : service(r.scope) else {
            // In a shared value a name alone belongs to whichever service uses it, so nobody can say here.
            return r.scope.isEmpty ? nil : .service
        }
        return service.own.contains(r.key) || service.provided.contains(r.key) ? nil : .variable
    }

    struct Candidate: Equatable, Sendable, Identifiable {
        enum Kind: Sendable { case own, provided, shared, service }
        /// What goes between ${{ and }}.
        let path: String
        let kind: Kind
        let key: String
        /// The service a `.service` one belongs to.
        var service: String?
        let rank: Int
        var id: String { path }
        /// The part before the key, with its dot.
        var scope: String { String(path.dropLast(key.count)) }
    }

    /// The references a value can use: for a service's own value its variables, the shared ones, and
    /// every other service's, by name unless the name cannot be written in a reference or is not the
    /// only one, then by slug. `except` is the variable being written: it cannot lead to itself.
    func candidates(for own: String?, except: String? = nil) -> [Candidate] {
        // What is offered first while nothing typed says more. What others reach a service by, its private
        // name or a bucket's keys, comes before the rest; Servera's facts come last.
        let databaseAddress = 0, reachedBy = 1, sharedOne = 2, ofAnother = 3, itsOwn = 4, fact = 5
        var out: [Candidate] = []
        let me = service(id: own)
        if let me {
            for key in me.own where key != except { out.append(Candidate(path: key, kind: .own, key: key, rank: itsOwn)) }
            for key in me.provided where key != except { out.append(Candidate(path: key, kind: .provided, key: key, rank: fact)) }
        }
        for key in shared where me != nil || key != except { out.append(Candidate(path: "shared.\(key)", kind: .shared, key: key, rank: sharedOne)) }
        for s in services where s.id != own {
            let writable = !s.name.isEmpty && !s.name.contains(where: { "{}.'\"".contains($0) }) && !Reference.same(s.name, "shared")
                && services.count { Reference.same($0.name, s.name) } == 1
            let scope = writable ? s.name : s.slug
            let address = s.kind == "database" ? s.own.first { $0.hasSuffix("_URL") && !$0.contains("PUBLIC") } : nil
            for key in s.own { out.append(Candidate(path: "\(scope).\(key)", kind: .service, key: key, service: s.id, rank: key == address ? databaseAddress : ofAnother)) }
            for key in s.provided {
                let reaches = !VariableList.isFact(key) || (key == "SERVERA_PRIVATE_DOMAIN" && address == nil && s.kind != "bucket")
                out.append(Candidate(path: "\(scope).\(key)", kind: .service, key: key, service: s.id, rank: reaches ? reachedBy : fact))
            }
        }
        return out
    }

    /// Below this two names are different things, not one of them misspelt.
    private static let near = 0.6

    /// What a reference that leads nowhere most likely meant: the same variable of a service whose name
    /// is close, or of the only one that has it; else the variable of that name nearest to it.
    func repair(_ r: Reference, among candidates: [Candidate]) -> String? {
        func best(_ list: [Candidate], _ score: (Candidate) -> Double) -> (path: String, n: Double)? {
            list.map { ($0.path, score($0)) }.min { a, b in a.1 != b.1 ? a.1 > b.1 : a.0.localizedCompare(b.0) == .orderedAscending }
        }
        let named = !r.scope.isEmpty && !r.isShared
        let service = named ? service(r.scope) : nil
        if named, service == nil {
            let has = candidates.filter { $0.kind == .service && $0.key == r.key }
            guard let found = best(has, { c in
                guard let s = self.service(id: c.service) else { return 0 }
                return max(alike(s.name, r.scope), alike(s.slug, r.scope), alike(s.template ?? "", r.scope))
            }) else { return nil }
            return found.n >= Self.near || has.count == 1 ? found.path : nil
        }
        let kin = candidates.filter { c in
            if let service { return c.service == service.id }
            return r.scope.isEmpty ? c.kind != .service : c.kind == .shared
        }
        guard let found = best(kin, { alike($0.key, r.key) }), found.n >= Self.near else { return nil }
        return found.path
    }
}

// MARK: - The one being typed

struct TypedReference: Equatable, Sendable {
    let range: NSRange
    /// What was typed of it so far.
    let query: String

    private static let open = try! NSRegularExpression(pattern: #"\$\{(?:\{\s*([^{}\n]*))?$"#)
    private static let rest = try! NSRegularExpression(pattern: #"^[^{}\n]*\}\}"#)
    private static let bare = try! NSRegularExpression(pattern: #"(^|[^A-Za-z0-9$])\$([A-Za-z0-9_.-]*)$"#)

    /// The reference at the caret. After "${{" it is anything a service may be called; after a "$" alone
    /// it ends with the word, and a "$" inside a word ("pa$sword") starts none.
    static func at(_ caret: Int, in text: String) -> TypedReference? {
        let all = text as NSString
        guard caret >= 0, caret <= all.length else { return nil }
        let before = all.substring(to: caret), whole = NSRange(location: 0, length: caret)
        if let m = open.firstMatch(in: before, range: whole) {
            // The rest of one that was whole already, or the braces typed before, go with it.
            let after = all.substring(from: caret)
            let tail = rest.firstMatch(in: after, range: NSRange(location: 0, length: all.length - caret))?.range.length ?? 0
            let query = m.range(at: 1).location == NSNotFound ? "" : (before as NSString).substring(with: m.range(at: 1))
            return TypedReference(range: NSRange(location: m.range.location, length: caret + tail - m.range.location), query: query)
        }
        guard let m = bare.firstMatch(in: before, range: whole) else { return nil }
        let start = m.range.location + m.range(at: 1).length
        return TypedReference(range: NSRange(location: start, length: caret - start), query: (before as NSString).substring(with: m.range(at: 2)))
    }
}

// MARK: - Finding one

struct ReferenceMatch: Sendable, Identifiable {
    let candidate: References.Candidate
    let score: Double
    var id: String { candidate.path }

    /// The candidates that match, best first; among equals the ones that suit the variable `name`, then
    /// by rank. A query that names a service matches all its variables alike; one with a "." or one that
    /// names no service matches the whole path.
    static func rank(_ query: String, _ candidates: [References.Candidate], for name: String = "") -> [ReferenceMatch] {
        candidates.compactMap { c -> (ReferenceMatch, Int)? in
            let scope = c.path.count - c.key.count - 1
            if !query.isEmpty, scope > 0, !query.contains("."), let n = fuzzy(query, String(c.path.prefix(scope))) {
                return (ReferenceMatch(candidate: c, score: n + 30), suits(name, c))
            }
            return fuzzy(query, c.path).map { (ReferenceMatch(candidate: c, score: $0), suits(name, c)) }
        }
        .sorted { a, b in
            if a.0.score != b.0.score { return a.0.score > b.0.score }
            if a.1 != b.1 { return a.1 > b.1 }
            if a.0.candidate.rank != b.0.candidate.rank { return a.0.candidate.rank < b.0.candidate.rank }
            return a.0.candidate.path.localizedCompare(b.0.candidate.path) == .orderedAscending
        }
        .map(\.0)
    }

    /// Every character of the query in order, in any case. One at the start of a word (after ".", "_" or
    /// a change of case) and runs of them count more.
    static func fuzzy(_ query: String, _ path: String) -> Double? {
        if query.isEmpty { return 0 }
        let q = Array(query.lowercased().utf16), p = Array(path.lowercased().utf16), raw = Array(path.utf16)
        guard p.count == raw.count else { return nil }
        func starts(_ i: Int) -> Bool {
            i == 0 || raw[i - 1] == 46 || raw[i - 1] == 95 || ((97...122).contains(raw[i - 1]) && (65...90).contains(raw[i]))
        }
        var best: Double?
        for from in p.indices where p[from] == q[0] {
            var hits: [Int] = []
            var i = from
            for ch in q {
                // The next start of a word that matches, else the next character.
                let ahead = p.indices[min(i, p.count)...]
                guard let at = ahead.first(where: { p[$0] == ch && (starts($0) || (hits.last.map { $0 + 1 } == $0)) }) ?? ahead.first(where: { p[$0] == ch }) else { break }
                hits.append(at)
                i = at + 1
            }
            guard hits.count == q.count else { continue }
            var score = 0.0
            for (n, h) in hits.enumerated() {
                score += 1
                if starts(h) { score += 8 }
                if n > 0, h == hits[n - 1] + 1 { score += 5 }
            }
            score -= Double(hits[0]) * 0.5
            score -= Double(p.count - q.count) * 0.05
            if p.starts(with: q) { score += 20 }
            best = max(best ?? score, score)
        }
        return best
    }

    /// How well a candidate suits the variable being written, by name alone: DATABASE_URL most likely
    /// wants another DATABASE_URL, PG_HOST a PGHOST, API_URL something of the service api and
    /// AWS_ACCESS_KEY_ID a bucket's ACCESS_KEY_ID.
    static func suits(_ name: String, _ c: References.Candidate) -> Int {
        let want = flat(name)
        if want.isEmpty { return 0 }
        if flat(c.key) == want { return 10 }
        let scope = flat(c.scope), key = flat(c.key)
        let asked = name.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
        let inKey = asked.count { $0.count > 1 && key.contains($0) }
        let inScope = asked.count { $0.count > 1 && scope != "shared" && scope.contains($0) }
        // One word in common ("URL") says little; together with the service, or all of them, it does.
        if inKey + inScope >= asked.count { return 6 }
        if inScope > 0 { return 3 + inKey }
        return name.uppercased().hasSuffix("_\(c.key.uppercased())") ? 2 : 0
    }
}

private func flat(_ s: String) -> String { s.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) } }

/// How alike two names are, 0 to 1: the share of letter pairs they have in common.
func alike(_ a: String, _ b: String) -> Double {
    let x = Array(flat(a)), y = Array(flat(b))
    if x.isEmpty || y.isEmpty { return 0 }
    if x == y { return 1 }
    func pairs(_ s: [Character]) -> [String] { s.indices.dropLast().map { String(s[$0...($0 + 1)]) } }
    var rest = pairs(y)
    let total = x.count - 1 + rest.count
    var common = 0
    for pair in pairs(x) {
        guard let i = rest.firstIndex(of: pair) else { continue }
        rest.remove(at: i)
        common += 1
    }
    return total > 0 ? Double(2 * common) / Double(total) : 0
}
