import Foundation

/// What Deploy sends of a planned folder: every value that was given, and by name what stays empty on
/// purpose (web/src/features/add/drop/values.ts, whose cases FolderAnswersTests holds this to).
struct FolderAnswers: Equatable, Sendable {
    var values: [String: String] = [:]
    /// By kind: a new one, or the id of one the project has.
    var databases: [String: String] = [:]
    /// Start commands by app.
    var start: [String: String] = [:]
    var without: [String] = []
    /// A new version of what is there.
    var update = false
}

/// The questions of a planned folder, with what its own .env files say.
struct FolderQuestions {
    typealias Variable = FolderPlan.Variable

    /// Where one of the folder's databases is.
    struct Where: Hashable {
        enum Kind: Hashable { case new, own, service(UUID) }
        let kind: Kind
        let name: String
    }
    struct Choice: Identifiable {
        let id, name: String
        /// The first is where it is unless somebody chooses.
        let among: [Where]
    }

    let planned: PlannedFolder
    let env: PackedFolder.Env
    let update: Bool
    /// What only a person knows, in the order the folder names it.
    private(set) var needed: [Variable] = []
    /// What was found in the folder's own .env.
    private(set) var own: [Variable] = []
    /// What the app starts without.
    private(set) var optional: [Variable] = []

    init(_ planned: PlannedFolder, env: PackedFolder.Env, update: Bool) {
        (self.planned, self.env, self.update) = (planned, env, update)
        for v in planned.plan.variables {
            // Of a new version only what is new since.
            if update, planned.update?.ask.contains(v.name) != true { continue }
            // These follow the database that is chosen.
            if v.from == "database" || v.from == "secret" { continue }
            if v.own == true, value(v) != nil { own.append(v) }
            else if v.from != "person" { continue }
            else if v.optional == true { optional.append(v) }
            else { needed.append(v) }
        }
    }

    /// The value a variable has in the folder's own .env: the app's folder first, then the ones around it.
    func value(_ v: Variable) -> String? {
        let dirs = v.apps.map { name in planned.plan.apps.first { $0.name == name }?.dir ?? "" }
        for var dir in dirs.isEmpty ? [""] : dirs {
            while true {
                if let value = env[dir]?[v.name], !value.isEmpty { return value }
                if dir.isEmpty { break }
                dir = dir.lastIndex(of: "/").map { String(dir[..<$0]) } ?? ""
            }
        }
        return nil
    }

    /// The apps whose start command nobody knows.
    var starts: [FolderPlan.App] { planned.plan.apps.filter { $0.askStart == true && !(update && planned.update?.services[$0.name] != nil) } }

    var databases: [Choice] {
        planned.plan.databases.map { database in
            let own = database.elsewhere == true ? planned.plan.variables.lazy.filter { $0.of == database.name && $0.from == "database" && $0.own == true }.compactMap(value).first : nil
            return Choice(id: database.kind, name: database.name,
                          among: (own.map { [Where(kind: .own, name: Self.host(of: $0))] } ?? []) + [Where(kind: .new, name: "A new \(database.name)")]
                              + planned.databases.filter { $0.kind == database.kind }.map { Where(kind: .service($0.serviceId), name: $0.name) })
        }
    }

    /// The server a database's address names; what is not an address is only called by where it is from.
    private static func host(of address: String) -> String {
        address.firstMatch(of: /^(?i:[a-z][a-z0-9+.-]*):\/\/(?:[^\/@\s]*@)?([^\/:?#\s]+)/).map { String($0.1) } ?? "The one in your .env"
    }

    func answers(values: [String: String], start: [String: String], databases chosen: [String: Where.Kind]) -> FolderAnswers {
        var out = FolderAnswers(start: start, update: update)
        for v in own { out.values[v.name] = value(v) }
        for (name, value) in values { out.values[name] = value.isBlank ? nil : value }
        if !update {
            for database in databases {
                switch chosen[database.id] ?? database.among[0].kind {
                case .new: out.databases[database.id] = "new"
                case .service(let id): out.databases[database.id] = id.uuidString.lowercased()
                case .own:
                    // With it go the secrets that what is in it was written with.
                    for v in planned.plan.variables where v.of == database.name && v.own == true { out.values[v.name] = value(v) ?? "" }
                }
            }
        }
        out.without = (needed + own).map(\.name).filter { out.values[$0]?.isBlank != false }
        return out
    }

    /// The files with secrets that did not go along. The .env is named where its values are.
    func secrets(_ left: [PackedFolder.Left]) -> [String] {
        var seen: Set<String> = []
        return (left.filter { $0.why == .secret }.map(\.path) + planned.plan.left.filter { $0.why == "secret" }.compactMap(\.path)).filter { path in
            !path.isEmpty && !(!own.isEmpty && FolderRules.base(path).lowercased().hasPrefix(".env")) && seen.insert(path).inserted
        }
    }

    /// What the main button says while values are missing: it goes on without them.
    static func deploys(missing: Int, of needed: Int) -> String {
        switch missing {
        case 0: "Deploy"
        case 1: "Deploy Without It"
        case needed: "Deploy Without Them"
        default: "Deploy Without \(missing) of Them"
        }
    }

    /// Several lines pasted into a value: a whole .env fills all it names, anything else is this one's.
    /// None for a single line.
    static func pasted(_ text: String, into name: String, known: [String]) -> [String: String]? {
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard whole.contains(where: \.isNewline) else { return nil }
        let named = FolderEnv.read(text).filter { known.contains($0.name) }
        return named.isEmpty ? [name: whole] : Dictionary(named.map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
    }

    /// A command is one line, however it was broken.
    static func oneLine(_ text: String) -> String { text.replacing(/\s*\\?\R\s*/, with: " ").trimmingCharacters(in: .whitespaces) }

    /// A comment begins like a sentence; an example value stays as it is written.
    static func hint(_ text: String) -> String {
        text.firstMatch(of: /^\p{L}+(?:[\s,]|:\s)/) == nil ? text : text.prefix(1).uppercased() + text.dropFirst()
    }
}
