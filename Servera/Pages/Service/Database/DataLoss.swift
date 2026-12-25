import Foundation

/// Tables whose rows disappeared from a database (GET /projects/{id}/losses, ADR 0107 and 0126).
struct DataLoss: Decodable, Sendable, Identifiable, Equatable {
    /// The database beside the live one in which they are open again.
    struct Copy: Decodable, Sendable, Equatable {
        /// preparing, ready or failed.
        let state: String
        /// Missing until it is made, and after it is deleted.
        var serviceId: UUID?
        var detail: String?
    }

    /// Their way back into the live database.
    struct Back: Decodable, Sendable, Equatable {
        /// running, done or failed.
        let state: String
        var detail: String?
    }

    let id: UUID
    let serviceId: UUID
    /// The database's name.
    let service: String
    /// open, copied or dismissed.
    let state: String
    /// A deploy dropped them, or it is known to happen: a line in the activity, no alarm.
    var quiet: Bool?
    let title: String
    let detail: String
    let happenedAt: Date
    /// The time is read from the database's own log; otherwise it is the minute they were first missing.
    let exact: Bool
    /// Why they cannot be opened again right now.
    var problem: String?
    var copy: Copy?
    var bringBack: Back?
    var endedWhy: String?

    /// It is about a single table or database: "Open It Again".
    var one: Bool { title.hasPrefix("The ") }
    var them: String { one ? "It" : "Them" }
    var busy: Bool { copy?.state == "preparing" || bringBack?.state == "running" }
    /// "The lost tables are back in postgres"
    var backIn: String { "The lost \(title.hasPrefix("The database ") ? "database is" : one ? "table is" : "tables are") back in \(service)" }
}

/// What bringing them back would do, read from both databases (GET /losses/{id}/bring-back).
struct BackPlan: Decodable, Sendable, Equatable {
    struct Table: Decodable, Sendable, Equatable, Identifiable {
        let database, schema, name: String
        /// create, fill or skip.
        let action: String
        var why: String?
        var id: [String] { [database, schema, name] }
    }
    struct Other: Decodable, Sendable, Equatable { let kind: String }

    let tables: [Table]
    let others: [Other]
    /// Why it cannot be done now.
    var problem: String?

    /// "users", "audit.entries"; with the database's name where there is more than one.
    func name(_ t: Table) -> String {
        let name = t.schema == "public" || t.schema.isEmpty ? t.name : "\(t.schema).\(t.name)"
        return Set(tables.map(\.database)).count > 1 ? "\(t.database): \(name)" : name
    }

    /// What would happen, in a sentence or two (web/src/features/database/losses.ts).
    func words(_ service: String) -> String {
        if let problem, !problem.isEmpty { return BackupReason.sentence(problem.whole) }
        func count(_ action: String) -> Int { tables.count { $0.action == action } }
        let made = count("create"), filled = count("fill"), one = made + filled == 1
        let all = [made > 0 ? "\(Format.plural(made, "table")) \(made == 1 ? "is" : "are") created again" : nil,
                   filled > 0 ? "\(made > 0 ? Format.count(filled) : Format.plural(filled, "empty table")) \(filled == 1 ? "is" : "are") filled" : nil]
            .compactMap(\.self).joined(separator: " and ")
        // A key to or from a table that stayed is checked against its rows, which must not change meanwhile.
        let keys = others.contains { $0.kind == "foreign key" }
        // MySQL, which has no schemas, cannot take the making of a table back: they come first, at once, and the rows after.
        let inTwo = made > 0 && filled > 0 && tables.contains(where: \.schema.isEmpty)
        let how = inTwo ? "Those that are gone come back first, all or none, and the empty ones are filled right after" : "It is all or nothing"
        return [
            "\(all.isEmpty ? "What belongs to them is made again" : all), with everything \(one ? "it" : "they") held then. \(how)\(keys ? "" : ", and nothing else in \(service) changes").",
            keys ? "\(one ? "Its" : "Their") foreign keys to and from other tables come back too, and writes to those wait until it is done." : nil,
            filled > 0 ? "Writes to \(filled == 1 ? "the table that is" : "the tables that are") filled wait until it is done." : nil,
        ].compactMap(\.self).joined(separator: " ")
    }
}

/// One loss as it is now, and the one thing to do next.
struct LossWords: Equatable {
    enum Step { case reopen, back }

    let title: String
    var note = ""
    /// The last try went wrong.
    var failed = false
    /// Why nothing can be done now.
    var problem: String?
    /// What its button does next; none where nothing can be done.
    var step: Step?
    /// That is being done.
    var busy = false

    /// On the database's own page its name is said already; `elsewhere` is the copy's.
    init(_ l: DataLoss, now: Date = .now, elsewhere: Bool = false) {
        let end = " from \(l.service)"
        let own = l.title.hasSuffix(end) ? String(l.title.dropLast(end.count)) : l.title.replacingOccurrences(of: " in \(l.service) ", with: " ")
        title = "\(elsewhere ? l.title : own) \(Format.at(l.happenedAt, now: now, about: !l.exact))"
        let they = l.one ? "It" : "They", theyAre = l.one ? "It is" : "They are"
        func because(_ detail: String?) -> String { (detail ?? "").whole }
        if l.bringBack?.state == "running" {
            (note, step, busy) = ("\(theyAre) being brought back.", .back, true)
        } else if l.copy?.state == "preparing" {
            (note, step, busy) = ("\(theyAre) being opened again in a copy beside this database.", .reopen, true)
        } else if l.copy?.state == "ready" {
            step = .back
            failed = l.bringBack?.state == "failed"
            note = failed ? "\(they) could not be brought back: \(because(l.bringBack?.detail))"
                : ["\(theyAre) open again in a copy beside this database.", because(l.copy?.detail)].filter { !$0.isEmpty }.joined(separator: " ")
        } else if let why = l.problem, !why.isEmpty {
            // Why it cannot be done at all says more than why it did not work the last time.
            (note, problem) = (l.detail, why.whole)
        } else {
            step = .reopen
            failed = l.copy?.state == "failed"
            note = failed ? "The copy could not be made: \(because(l.copy?.detail))" : l.detail
        }
    }
}

extension [DataLoss] {
    /// What needs somebody on a database's own page: what is open there, and was no deploy's doing.
    func open(in service: UUID) -> [DataLoss] { filter { $0.serviceId == service && $0.state == "open" && $0.quiet != true } }

    /// What a copy still has that its database misses, whoever looked at it meanwhile.
    func missing(besides copy: UUID) -> DataLoss? { first { $0.copy?.serviceId == copy && $0.copy?.state == "ready" && $0.endedWhy != "back" } }

    /// The one that was brought back from a copy, which has done its work with it.
    func broughtBack(from copy: UUID) -> DataLoss? { first { $0.copy?.serviceId == copy && $0.endedWhy == "back" } }
}

private extension String {
    /// What the server says, with its full stop.
    var whole: String { last.map { ".!?…".contains($0) } ?? true ? self : self + "." }
}

/// What a project knows of lost tables, of the environment in view: a database and the copy of it show
/// the same ones.
@MainActor
@Observable
final class Losses {
    private(set) var all: [DataLoss] = []
    /// It was read: until then nobody can say that no table is missing, nor what a copy is for.
    private(set) var known = false
    /// Why it could not be.
    private(set) var failure: String?
    /// When it was last read: "yesterday at 14:02" holds from then.
    private(set) var now = Date.now
    private var environment: UUID?
    /// An installation from before it looked.
    @ObservationIgnored private var unknown = false
    /// The installation looks for them.
    var looks: Bool { known && !unknown }

    /// Work goes on: look again soon.
    var busy: Bool { all.contains(where: \.busy) }

    /// Read along with an environment's services: a database's page has them above its address, and later
    /// than the page they would push it down.
    func begin(_ project: ProjectModel) {
        guard project.environmentID != environment else { return }
        Task { await load(project) }
    }

    /// `changed` hears what was known before and what is now.
    func load(_ project: ProjectModel, changed: (([DataLoss], [DataLoss]) -> Void)? = nil) async {
        let environment = project.environmentID
        if environment != self.environment { (all, known, failure, self.environment) = ([], unknown, nil, environment) }
        guard !unknown else { return }
        do {
            // Its first version compares the environment letter by letter, and knows no capitals.
            let query = project.query.mapValues { $0.lowercased() }
            let fresh: [DataLoss] = try await project.client.get("/projects/\(project.id.uuidString)/losses", query: query)
            guard environment == self.environment else { return }
            now = .now
            (known, failure) = (true, nil)
            let before = all
            if fresh != before { all = fresh }
            changed?(before, fresh)
        } catch let error as APIError where error.status == 404 {
            (unknown, known, failure) = (true, true, nil)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if !known, environment == self.environment { failure = Unread.why(error) }
        }
    }

    /// Shows what the server answered to a press, before the next reading.
    func put(_ loss: DataLoss) {
        guard let at = all.firstIndex(where: { $0.id == loss.id }) else { return }
        all[at] = loss
    }
}
