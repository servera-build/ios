import Foundation

struct ListedVariable: Decodable, Sendable, Equatable {
    let key: String
    var value: String
    var sealed: Bool?
    var isSealed: Bool { sealed == true }
}

/// What a variable is since the last deploy.
struct VariableChange: Decodable, Sendable, Equatable {
    enum Kind: String, Decodable, Sendable {
        case added, edited, removed

        /// Whatever else a newer installation says, the variable is not what it was.
        init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .edited
        }
    }
    let key: String
    let change: Kind
    var by: String?
    var at: Date?
}

/// PATCH of a service's or a project's shared variables.
struct VariablePatch: Encodable, Sendable, Equatable {
    var set: [String: String]?
    var remove: [String]?
    var seal: [String]?

    /// The variables it is about.
    var touched: Set<String> { Set(set.map { Array($0.keys) } ?? []).union(remove ?? []).union(seal ?? []) }
}

/// A list of variables, and what an edit does to it.
struct VariableList: Sendable, Equatable {
    var variables: [ListedVariable]
    /// What the app gets, with every reference followed; a shared variable's is not known here.
    var resolved: [String: String] = [:]
    /// Names whose value nobody may read: the sealed ones, and those that lead to one (ADR 0051).
    var unreadable: Set<String> = []
    var provided: [String] = []
    /// The names it gets from its project.
    var shared: [String] = []
    /// What the server could not follow, in its words. None: it was not asked (shared variables).
    var warnings: [String]?
    /// Names somebody said are meant to be public: no deployment is held back for them (ADR 0105).
    var isPublic: Set<String> = []
    /// What waits for a deploy, by name.
    var changes: [String: VariableChange] = [:]

    /// What a service receives that is neither its own nor Servera's: its project shares it.
    static func shared(variables: [ListedVariable], resolved: [String: String], unreadable: Set<String>, provided: [String]) -> [String] {
        unreadable.union(resolved.keys).subtracting(variables.map(\.key)).subtracting(provided).sorted(by: byName)
    }

    subscript(key: String) -> ListedVariable? { variables.first { $0.key == key } }

    static func byName(_ a: String, _ b: String) -> Bool {
        let order = a.localizedCompare(b)
        return order == .orderedSame ? a < b : order == .orderedAscending
    }

    /// The list as a patch leaves it, before the server has answered. `deployed`: something runs with
    /// what the list held, so that a change waits for a deploy.
    func patched(_ patch: VariablePatch, deployed: Bool) -> VariableList {
        var out = self
        var held = Dictionary(variables.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        func changed(_ key: String, _ kind: VariableChange.Kind) { if deployed { out.changes[key] = VariableChange(key: key, change: kind) } }
        for key in patch.remove ?? [] {
            guard held.removeValue(forKey: key) != nil else { continue }
            out.resolved[key] = nil
            out.unreadable.remove(key)
            if out.changes[key]?.change == .added { out.changes[key] = nil } else { changed(key, .removed) }
        }
        for (key, value) in patch.set ?? [:] {
            let old = held[key]
            if old == nil { changed(key, out.changes[key] == nil ? .added : .edited) } else if out.changes[key]?.change != .added { changed(key, .edited) }
            let sealed = old?.isSealed == true
            held[key] = ListedVariable(key: key, value: sealed ? "" : value, sealed: old?.sealed)
            // What a reference leads to is the server's to say.
            out.resolved[key] = Self.leads(value) || sealed ? nil : value
            if !sealed { out.unreadable.remove(key) }
        }
        for key in patch.seal ?? [] where held[key] != nil {
            held[key] = ListedVariable(key: key, value: "", sealed: true)
            out.resolved[key] = nil
            out.unreadable.insert(key)
        }
        out.variables = held.values.sorted { Self.byName($0.key, $1.key) }
        return out
    }

    /// A patch on its way, with what it does to each variable it is about, as of when it was made.
    struct Edit: Sendable {
        let patch: VariablePatch
        let did: [String: VariableChange]
    }

    func edit(_ patch: VariablePatch, deployed: Bool) -> Edit {
        let changes = patched(patch, deployed: deployed).changes
        return Edit(patch: patch, did: changes.filter { patch.touched.contains($0.key) })
    }

    /// The list with an edit on top. The server answers in two halves, what there is and what was
    /// changed, and either may come first; so what an edit did is not worked out again from a list that
    /// has it already.
    func with(_ edit: Edit, deployed: Bool) -> VariableList {
        var out = patched(edit.patch, deployed: deployed)
        for key in edit.patch.touched { out.changes[key] = edit.did[key] }
        return out
    }

    /// What puts a patch back, from what the list held before it; none when that is not known, because
    /// a sealed value was replaced or deleted.
    func inverse(_ patch: VariablePatch) -> VariablePatch? {
        var set: [String: String] = [:], remove: [String] = []
        for key in Array((patch.set ?? [:]).keys) + (patch.remove ?? []) {
            let old = self[key]
            if old?.isSealed == true { return nil }
            if let old { set[key] = old.value } else if patch.set?[key] != nil { remove.append(key) }
        }
        return VariablePatch(set: set, remove: remove)
    }

    /// Another name for a variable: the new one with its value, the old one gone, and in the same list
    /// whatever led to the old name leads to the new one.
    func renamed(_ from: String, to: String, _ refs: References?, of own: String?) -> VariablePatch {
        func here(_ r: Reference) -> Bool {
            guard own != nil else { return r.isShared }
            return r.scope.isEmpty || refs?.service(r.scope).map { $0.id == own } == true
        }
        var set: [String: String] = [:]
        for v in variables where !v.isSealed {
            let value = Reference.split(v.value).map { p in
                if let r = p.reference, r.key == from, here(r) { "${{\(Reference(scope: r.scope, key: to).path)}}" } else { p.text }
            }.joined()
            if v.key == from { set[to] = value } else if value != v.value { set[v.key] = value }
        }
        return VariablePatch(set: set, remove: [from])
    }

    /// The values that differ from the list's. A sealed one always does: nobody can compare it.
    func news(_ values: [String: String]) -> [String: String] {
        values.filter { key, value in
            guard let old = self[key] else { return true }
            return old.isSealed || !Self.same(old.value, value)
        }
    }

    /// Exactly the same, not only the same to read: "é" can be written in two ways.
    static func same(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }

    /// Whether a value follows others, or stands for itself.
    static func leads(_ value: String) -> Bool { Reference.split(value).contains { $0.reference != nil } }

    // MARK: In words

    struct Counts: Equatable {
        var added = 0, updated = 0, deleted = 0

        /// "5 variables added", "5 added, 2 updated".
        var said: String {
            let parts = [(added, "added"), (updated, "updated"), (deleted, "deleted")].filter { $0.0 > 0 }
            if parts.isEmpty { return "Nothing changed" }
            if parts.count == 1 { return "\(parts[0].0) \(parts[0].0 == 1 ? "variable" : "variables") \(parts[0].1)" }
            return parts.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
        }

        /// What would be done: "2 to add, 1 to change".
        var ahead: String {
            [(added, "add"), (updated, "change"), (deleted, "delete")].filter { $0.0 > 0 }.map { "\($0.0) to \($0.1)" }.joined(separator: ", ")
        }
    }

    func counts(_ patch: VariablePatch) -> Counts {
        let set = patch.set ?? [:]
        let updated = set.keys.count { self[$0] != nil }
        return Counts(added: set.count - updated, updated: updated, deleted: patch.remove?.count ?? 0)
    }

    /// The lines of a paste that are not among the variables, in words.
    static func leftOut(_ errors: [Dotenv.Refusal]) -> String? {
        switch errors.count {
        case 0: nil
        case 1: "Line \(errors[0].line) was left out: \(errors[0].why)"
        case 2...4: "Lines \(errors.dropLast().map { "\($0.line)" }.joined(separator: ", ")) and \(errors.last!.line) were left out"
        default: "\(errors.count) lines were left out"
        }
    }

    // MARK: Rows

    struct Row: Equatable, Identifiable {
        let key: String
        var variable: ListedVariable?
        /// It is deleted here, and still in what runs.
        var gone: VariableChange?
        let id: String

        init(key: String, variable: ListedVariable? = nil, gone: VariableChange? = nil, id: String? = nil) {
            self.key = key
            self.variable = variable
            self.gone = gone
            self.id = id ?? key
        }

        /// By its name, or by what it leads to. A hidden value is never searched.
        func found(_ looked: String) -> Bool {
            if VariableList.named(key, looked) { return true }
            guard let variable, !variable.isSealed, VariableList.leads(variable.value) else { return false }
            return variable.value.localizedCaseInsensitiveContains(looked.trimmingCharacters(in: .whitespaces))
        }
    }

    /// The variables by name, with the deleted ones among them where they can be put back. `ids`: the
    /// rows of names that were renamed.
    func rows(withDeleted: Bool, ids: [String: String] = [:]) -> [Row] {
        var out = variables.map { Row(key: $0.key, variable: $0, id: ids[$0.key]) }
        if withDeleted {
            let held = Set(out.map(\.key))
            out += changes.values.filter { $0.change == .removed && !held.contains($0.key) }.map { Row(key: $0.key, gone: $0, id: ids[$0.key]) }
        }
        return out.sorted { Self.byName($0.key, $1.key) }
    }

    /// Whether a name is looked for: "api key" finds API_KEY.
    static func named(_ name: String, _ looked: String) -> Bool {
        let wanted = asName(looked.trimmingCharacters(in: .whitespaces)).lowercased()
        return wanted.isEmpty || name.lowercased().contains(wanted)
    }

    // MARK: As text

    /// The list as .env text to edit, by name; a sealed one is a comment in its place, since nobody can
    /// read its value.
    var asText: String {
        variables.sorted { Self.byName($0.key, $1.key) }.map { $0.isSealed ? "# \($0.key) is sealed" : Dotenv.write([$0.key: $0.value]) }.joined(separator: "\n")
    }

    /// What the edited text changes: a line that is gone deletes its variable, except a sealed one.
    func fromText(_ text: String) -> (patch: VariablePatch, errors: [Dotenv.Refusal]) {
        let parsed = Dotenv.parse(text)
        let remove = variables.filter { !$0.isSealed && parsed.values[$0.key] == nil }.map(\.key)
        return (VariablePatch(set: news(parsed.values), remove: remove.isEmpty ? nil : remove), parsed.errors)
    }

    /// The values as the app gets them, as .env text, and how many are sealed and left out.
    var toCopy: (text: String, count: Int, left: Int) {
        let readable = variables.filter { !unreadable.contains($0.key) && !$0.isSealed }
        let values = Dictionary(readable.map { ($0.key, resolved[$0.key] ?? $0.value) }, uniquingKeysWith: { $1 })
        return (Dotenv.write(values), readable.count, variables.count - readable.count)
    }

    /// One value as the app gets it; none when nobody may read it, or it is empty.
    func copy(_ v: ListedVariable) -> String? {
        if v.isSealed || unreadable.contains(v.key) { return nil }
        let value = resolved[v.key] ?? v.value
        return value.isEmpty ? nil : value
    }

    // MARK: A value in the open

    /// A value with its secret hidden: a URL's password, or all but its first few characters.
    static func hushed(_ value: String) -> String {
        if value.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*://", options: .regularExpression) != nil {
            return value.replacingOccurrences(of: "(?s)(://[^:/@]*:).*@", with: "$1•••@", options: .regularExpression)
        }
        return value.count > 6 ? "\(value.prefix(4))•••" : "•••"
    }

    private static let dots = "••••"

    /// What stands beside a reference, with all of it that could be a secret behind dots: the scheme of
    /// an address and what only separates give nothing away.
    static func veiled(_ text: String) -> String {
        let scheme = text.range(of: "^[a-zA-Z][a-zA-Z0-9+.:-]*://", options: .regularExpression).map { String(text[$0]) } ?? ""
        let rest = text.dropFirst(scheme.count)
        return scheme + (rest.contains { $0.isLetter || $0.isNumber } ? dots : String(rest))
    }

    /// What a person hears where another sees dots, a mark or a lock.
    static func spoken(_ v: ListedVariable, shown: Bool) -> String {
        if v.isSealed { return "sealed" }
        if v.value.isEmpty { return "empty" }
        let parts = Reference.split(v.value)
        if parts.contains(where: { $0.reference != nil }) {
            return parts.map { p in
                p.reference?.path ?? (shown ? p.text : veiled(p.text).replacingOccurrences(of: dots, with: " hidden").trimmingCharacters(in: .whitespaces))
            }.joined(separator: " ")
        }
        return shown ? v.value : "hidden"
    }

    /// Servera's own facts about a service are no secret; a pooler's address and a bucket's keys are.
    static func isFact(_ name: String) -> Bool { name.hasPrefix("SERVERA_") || name.hasPrefix("RAILWAY_") }

    /// The name being typed as it can be: what stands between words becomes "_".
    static func asName(_ typed: String) -> String { typed.replacingOccurrences(of: #"[\s-]+"#, with: "_", options: .regularExpression) }

    /// Why a variable cannot be saved like this. The server's own rules (vars.go).
    static func refusal(_ name: String, _ value: String) -> String? {
        guard let first = name.unicodeScalars.first else { return "It needs a name" }
        if !Dotenv.isNameLetter(first) || ("0"..."9").contains(first) { return "A name starts with a letter" }
        if !name.unicodeScalars.allSatisfy(Dotenv.isNameLetter) { return "A name has only letters, digits and _" }
        if name.utf8.count > 256 { return "The name is longer than 256 characters" }
        if value.utf8.count > 64 * 1024 { return "The value is larger than 64 KB" }
        return nil
    }
}

// MARK: - What is wrong

struct VariableProblem: Equatable, Sendable {
    struct Fix: Equatable, Sendable {
        /// The reference it most likely meant, and the value with it.
        let path: String
        let value: String
    }

    /// A service that was deleted and can still be put back.
    struct Gone: Equatable, Sendable {
        let id: UUID
        let name: String
        var text: String { "\(name) was deleted" }

        /// The one a reference calls by its name.
        static func of(_ deleted: [Gone], _ scope: String) -> Gone? { deleted.first { alike($0.name, scope) == 1 } }
    }

    let text: String
    var fix: Fix?
    /// The service it leads to was deleted: with that put back, nothing is wrong.
    var gone: Gone?
    /// Where the reference stands in the value, to choose another in its place.
    var at: NSRange?

    /// The server's warnings (internal/server/vars.go envResolver), read back.
    private enum Warning: Equatable {
        case service(String)
        case variable(scope: String, key: String)
        case circle(scope: String, key: String)
        case deep

        init?(_ w: String) {
            if let m = w.wholeMatch(of: #/reference to unknown service "(.*)"/#) {
                self = .service(String(m.1).replacing(#/\\(["\\])/#) { String($0.1) })
            } else if let m = w.wholeMatch(of: #/reference to unknown variable (.*)\.([^.]+)/#) {
                self = .variable(scope: String(m.1), key: String(m.2))
            } else if let m = w.wholeMatch(of: #/circular variable reference: (.*)\.([^.]+)/#) {
                self = .circle(scope: String(m.1), key: String(m.2))
            } else if w == "variable references nested too deeply" {
                self = .deep
            } else {
                return nil
            }
        }
    }

    /// What is wrong with each variable, by name, with what mends it; and what the server says about
    /// none of them in particular: a reference that is broken further on, or in a sealed value.
    static func of(_ list: VariableList, _ refs: References, in own: String?, deleted: [Gone] = []) -> (rows: [String: VariableProblem], rest: [String]) {
        var rows: [String: VariableProblem] = [:]
        let me = refs.service(id: own)
        // The server has them in no order, another one each time.
        let warnings = list.warnings?.sorted().map { ($0, Warning($0)) }
        var told: Set<String> = []
        // The server has to say so too: names here may be a moment older than its answer.
        func confirmed(_ r: Reference, _ gap: References.Gap) -> Bool {
            guard let warnings else { return true }
            let scope = r.scope.isEmpty ? me?.slug ?? "" : r.scope
            let same = warnings.filter { $0.1 == (gap == .service ? .service(scope) : .variable(scope: scope, key: r.key)) }
            told.formUnion(same.map(\.0))
            return !same.isEmpty
        }
        for v in list.variables where !v.isSealed {
            for part in Reference.split(v.value) {
                guard let r = part.reference, let gap = refs.gap(r, in: own), confirmed(r, gap), rows[v.key] == nil else { continue }
                if gap == .service, let gone = Gone.of(deleted, r.scope) {
                    // Never another service in its place: that one's database may be another app's.
                    rows[v.key] = VariableProblem(text: gone.text, gone: gone, at: part.range)
                    continue
                }
                let path = refs.repair(r, among: refs.candidates(for: own, except: v.key))
                rows[v.key] = VariableProblem(
                    text: broken(refs, r, gap),
                    fix: path.map { Fix(path: $0, value: (v.value as NSString).replacingCharacters(in: part.range, with: "${{\($0)}}")) },
                    at: part.range)
            }
        }
        var rest: [String] = []
        for (words, warning) in warnings ?? [] where !told.contains(words) {
            if case let .circle(scope, key) = warning {
                let mine = !Reference.same(scope, "shared") && me != nil && refs.service(scope)?.id == me?.id
                let here = list.variables.first { v in
                    mine ? v.key == key : Reference.split(v.value).contains { $0.reference?.path == "\(scope).\(key)" }
                }
                if let here {
                    if rows[here.key] == nil {
                        let inside = Reference.split(here.value).filter { $0.reference != nil }
                        rows[here.key] = VariableProblem(text: mine ? "It leads back to itself" : "\(scope).\(key) leads back to itself", at: inside.count == 1 ? inside[0].range : nil)
                    }
                    continue
                }
            }
            let line = further(warning, words, deleted)
            if !rest.contains(line) { rest.append(line) }
        }
        return (rows, rest)
    }

    private static func broken(_ refs: References, _ r: Reference, _ gap: References.Gap) -> String {
        if gap == .service { return "No service is called \(r.scope)" }
        if r.scope.isEmpty { return "No variable is called \(r.key)" }
        if r.isShared { return "No shared variable is called \(r.key)" }
        return "\(refs.service(r.scope)?.name ?? r.scope) has no variable called \(r.key)"
    }

    private static func further(_ warning: Warning?, _ words: String, _ deleted: [Gone]) -> String {
        switch warning {
        case nil: words
        case let .service(scope): Gone.of(deleted, scope)?.text ?? "A value leads to a service called \(scope), which does not exist"
        case let .variable(scope, key): "A value leads to \(scope).\(key), which does not exist"
        case let .circle(scope, key): "\(scope).\(key) leads back to itself"
        case .deep: "A value leads on through more than ten references"
        }
    }
}
