import Foundation

// What is kept of a database or a volume, and what a page of backups says of it first: from when the
// data can be brought back, or what stands in the way. The same words as the dashboard's
// (web/src/features/backups/words.ts).

// MARK: - As the server lists it

/// One backup: `logical` of a database, `volume` of an app's files, or `base`, the full copy that
/// point-in-time recovery starts from.
struct KeptBackup: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let kind: String
    let status: String
    let statusDetail: String?
    let trigger: String?
    let sizeBytes: Double?
    let createdAt: Date
    let finishedAt: Date?
    let offsiteStatus: String?
    let offsiteAt: Date?
    let offsiteDetail: String?
    /// Of an app, the volume it is of. An older installation backs up only the first, and does not say.
    let volumeId: UUID?

    /// One people restore. A base backup is not one to choose.
    var own: Bool { kind != "base" }
    var running: Bool { status == "running" || status == "pending" }
    var good: Bool { status == "succeeded" }
    var failed: Bool { status == "failed" }

    /// Why it was made, when not by the schedule.
    var triggerWord: String? {
        switch trigger {
        case "manual": "Manual"
        case "pre-restore": "Before a restore"
        case "pre-import": "Before an import"
        case "pre-delete": "Before a delete"
        case "pre-move": "Before a move"
        case "pre-upgrade": "Before an upgrade"
        default: nil
        }
    }
}

/// GET /services/{id}/recovery.
struct RecoveryState: Decodable, Sendable, Equatable {
    /// Data being brought back now, or how the last time ended. An older installation does not say.
    struct Restore: Decodable, Sendable, Equatable {
        /// backup, moment or import.
        let kind: String
        var to: Date?
        let startedAt: Date
        var finishedAt: Date?
        var error: String?
        /// The new database ends before the moment that was chosen, and where.
        var short: Bool?
        var reached: Date?
        /// The new database, once a restore to a moment has made it.
        var serviceId: UUID?
        /// What an import has copied, once it is done.
        var imported: ImportResult?
    }
    struct Log: Decodable, Sendable, Equatable {
        let enabled: Bool?
        let latest: Date?
        let shippedAt: Date?
        let error: String?
    }
    struct Shipping: Decodable, Sendable, Equatable {
        let archiveBytes: Double?
        let lastShippedAt: Date?
        let lastError: String?
    }
    var pitr = false
    var pitrSetting: Bool?
    var pitrDays: Int?
    /// Postgres: whether what runs keeps its log.
    var archiving: Bool?
    var earliest: Date?
    /// Where the log is whole again after a gap, when it reaches back less far than it is set to for that.
    var wholeSince: Date?
    var binlog: Log?
    var offsite = true
    var walShipping: Shipping?
    var restore: Restore?
}

/// One test restore.
struct RestoreTest: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let status: String
    let detail: String?
    let tables: Int?
    let rows: Int?
    let durationMs: Double?
    let startedAt: Date
    let finishedAt: Date?

    var running: Bool { status == "running" }
    var failed: Bool { status == "failed" }

    /// What was counted: "28 tables, 1,330 rows", "5 keys"; nil where nothing was.
    func counted(engine: String?) -> String? {
        let (thing, item) = Holds.of(engine)
        let words = [engine != "redis" && (tables ?? 0) > 0 ? Format.plural(tables!, thing) : nil, (rows ?? 0) > 0 ? Format.plural(rows!, item) : nil].compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: ", ")
    }
}

/// What each engine keeps, and what that is made of.
private enum Holds {
    static func of(_ engine: String?) -> (thing: String, item: String) {
        switch engine {
        case "mongo": ("collection", "document")
        case "redis": ("database", "key")
        default: ("table", "row")
        }
    }
}

// MARK: - Schedules

/// A schedule is a cron expression in UTC; the presets cover what most people want.
enum BackupSchedule: String, CaseIterable {
    case daily, sixHours, hourly, off

    var cron: String {
        switch self {
        case .daily: "17 3 * * *"
        case .sixHours: "17 */6 * * *"
        case .hourly: "17 * * * *"
        case .off: ""
        }
    }

    static func of(_ cron: String?) -> BackupSchedule? { allCases.first { $0.cron == (cron ?? "").trimmingCharacters(in: .whitespaces) } }

    /// "Every day at 06:17" in the time of whoever reads it, "On 0 3 * * 1".
    static func words(_ cron: String?, now: Date = .now) -> String {
        switch of(cron) {
        case .daily: "Every day" + (next(cron, after: now).map { " at \(Format.time($0, seconds: false))" } ?? "")
        case .sixHours: "Every 6 hours"
        case .hourly: "Every hour"
        case .off: "Never"
        case nil: Schedule.words(cron ?? "").sentence
        }
    }

    private static let aliases = ["@hourly": "0 * * * *", "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@weekly": "0 0 * * 0",
                                  "@monthly": "0 0 1 * *", "@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *"]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    /// The numbers a field of a cron expression names; nil when it cannot be read.
    private static func values(_ text: String, _ range: ClosedRange<Int>, names: [String] = []) -> [Int]? {
        func number(_ s: Substring) -> Int? { names.firstIndex(of: String(s)).map { $0 + range.lowerBound } ?? (s.allSatisfy(\.isNumber) ? Int(s) : nil) }
        var out = Set<Int>()
        for part in text.lowercased().split(separator: ",", omittingEmptySubsequences: false) {
            let halves = part.split(separator: "/", omittingEmptySubsequences: false)
            guard halves.count <= 2, let span = halves.first else { return nil }
            var by = 1
            if halves.count == 2 {
                guard let step = Int(halves[1]), step >= 1 else { return nil }
                by = step
            }
            var from = range.lowerBound, to = range.upperBound
            if span != "*", span != "?" {
                let ends = span.split(separator: "-", omittingEmptySubsequences: false)
                guard ends.count <= 2, let first = number(ends[0]) else { return nil }
                from = first
                if ends.count == 2 {
                    guard let last = number(ends[1]) else { return nil }
                    to = last
                } else if halves.count == 1 { to = first }
            }
            guard range.contains(from), range.contains(to), from <= to else { return nil }
            out.formUnion(stride(from: from, through: to, by: by))
        }
        return out.sorted()
    }

    /// When a schedule runs next after `from`; nil when it never does or cannot be read.
    static func next(_ cron: String?, after from: Date) -> Date? {
        let text = (cron ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fields = (aliases[text.lowercased()] ?? text).split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count == 5, let minutes = values(fields[0], 0...59), let hours = values(fields[1], 0...23), let days = values(fields[2], 1...31),
              let inMonths = values(fields[3], 1...12, names: months), let onWeekdays = values(fields[4], 0...6, names: weekdays) else { return nil }
        // With both a day of the month and a weekday given, either will do.
        let anyDay = "*?".contains(fields[2].prefix(1)), anyWeekday = "*?".contains(fields[4].prefix(1))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = calendar.startOfDay(for: from)
        for i in 0...(366 * 4) {
            guard let day = calendar.date(byAdding: .day, value: i, to: start) else { return nil }
            let parts = calendar.dateComponents([.day, .month, .weekday], from: day)
            guard inMonths.contains(parts.month!) else { continue }
            let month = days.contains(parts.day!), week = onWeekdays.contains(parts.weekday! - 1)
            guard anyDay || anyWeekday ? month && week : month || week else { continue }
            for h in hours {
                for m in minutes {
                    let at = day.addingTimeInterval(Double(h * 60 + m) * 60)
                    if at > from { return at }
                }
            }
        }
        return nil
    }
}

// MARK: - Times, in words

enum BackupTime {
    /// "Today, 03:17"
    static func moment(_ date: Date, now: Date = .now) -> String { "\(Format.dayLabel(date, now: now)), \(Format.time(date, seconds: false))" }

    /// "today", "yesterday", "12 December", with its year when that is another one.
    static func day(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return "yesterday" }
        let style = Date.FormatStyle(locale: Format.locale).day().month(.wide)
        return date.formatted(calendar.component(.year, from: date) == calendar.component(.year, from: now) ? style : style.year())
    }

    /// The same inside a sentence: "today, 03:17". A line never breaks within it.
    static func inSentence(_ date: Date, now: Date = .now, seconds: Bool = false) -> String {
        "\(day(date, now: now)), \(Format.time(date, seconds: seconds))".replacing(" ", with: "\u{00a0}")
    }

    /// When something began, after "since" or "from": today it is the time alone.
    static func sinceThen(_ date: Date, now: Date = .now) -> String {
        Calendar.current.isDate(date, inSameDayAs: now) ? Format.time(date, seconds: false) : inSentence(date, now: now)
    }

    /// A start, to the minute, never earlier than it is: 14:02:11 is "14:03".
    static func start(_ date: Date) -> Date { Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.up) * 60) }

    /// "5 hr ago", "yesterday", "on 4 Mar 2026"
    static func when(_ date: Date, now: Date = .now) -> String {
        let r = Format.ago(date, now: now)
        return r.contains(/^\d+ [A-Z]/) ? "on \(r)" : r
    }

    /// "at 06:17", "tomorrow at 06:17", "on 4 January at 06:17"
    static func ahead(_ date: Date, now: Date = .now) -> String {
        let clock = Format.time(date, seconds: false), calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "at \(clock)" }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: t) { return "tomorrow at \(clock)" }
        return "on \(day(date, now: now)) at \(clock)"
    }

    /// An error of the server, as a sentence; what a tool printed stays as it is.
    static func sentence(_ text: String) -> String { BackupReason.sentence(text) }
}

// MARK: - What is wrong

struct BackupTrouble: Equatable, Identifiable {
    enum Kind { case restore, gap, backup, changes, base, test, copy, log }
    let id: Kind
    let words: String
    /// When it happened, or since when it has.
    var since: Date?
    /// Empty where the one before it gave the same.
    var reason: String
    /// What still holds, where that is known better than from the backups.
    var still: String?

    /// It goes on failing, rather than having failed once.
    var lasts: Bool { [.changes, .copy, .log].contains(id) }

    /// "3 hr ago"; of what goes on failing, "since yesterday, 04:17": the last time it worked.
    func time(now: Date = .now) -> String? {
        since.map { lasts ? "since \(BackupTime.sinceThen($0, now: now))" : BackupTime.when($0, now: now) }
    }
}

/// A server that does not answer: whether what is on it runs, nobody can say.
struct ServerAway: Equatable {
    var server = "Its server"
    /// When it was last heard; only the installation's admins are told.
    var since: Date?
}

/// From when the data can be brought back.
struct BackupReach: Equatable {
    /// The first moment of point-in-time recovery, when there is one to choose.
    var from: Date?
    /// The last one, when it does not reach to now: the log is not copied, or the database is stopped.
    var to: Date?
    /// The newest backup that can be put back.
    var good: KeptBackup?

    /// "any second since 12 December, 14:03", "any second from … to today, 09:12", after "go back to".
    func anySecond(now: Date = .now) -> String? {
        guard let from else { return nil }
        let start = BackupTime.sinceThen(BackupTime.start(from), now: now)
        return to.map { "any second from \(start) to \(BackupTime.inSentence($0, now: now))" } ?? "any second since \(start)"
    }
}

struct BackupFact: Equatable, Identifiable {
    enum Kind { case why, still, gap, test, start, next, `where` }
    let id: Kind
    let text: String
}

struct BackupHeadline: Equatable {
    var tone: Tone
    var busy = false
    var title: String
    /// When it happened, beside the title.
    var aside: String?
    var trouble: BackupTrouble?
    var facts: [BackupFact] = []
    /// Everything else that is wrong.
    var more: [BackupTrouble] = []
}

/// The one thing to do first.
enum BackupStep: Equatable { case daily, backup, base, test, copy, restore }

/// Everything known of how something is backed up.
struct Protection: Equatable {
    /// Newest first, as the server lists them.
    var list: [KeptBackup] = []
    var recovery: RecoveryState?
    /// Newest first; nil where restores are not tested (a volume), or not known yet.
    var tests: [RestoreTest]?
    var rules = ServiceConfig.Backup()
    /// Whether what is backed up runs: only then are backups made.
    var running = true
    var away: ServerAway?
    /// One was asked for that the server does not list yet.
    var asked = false

    private static let hour = 3600.0

    // MARK: What is wrong

    /// The worst first: what keeps the data from being brought back at all, then from being brought
    /// back when the server is lost.
    func troubles(now: Date = .now) -> [BackupTrouble] {
        var out: [BackupTrouble] = []
        // A restore somebody asked for: news for a day, not a state that lasts; for an hour where all is as it was.
        if let r = recovery?.restore, let end = r.finishedAt, now.timeIntervalSince(end) < 24 * Self.hour {
            if let error = r.error, !error.isEmpty {
                let (reason, unchanged) = BackupReason.restore(r.kind, error)
                let still = r.kind == "moment" ? "The database itself was not changed." : unchanged ? "Nothing was changed." : nil
                if still == nil || now.timeIntervalSince(end) < Self.hour {
                    out.append(BackupTrouble(id: .restore, words: r.kind == "import" ? "The last import failed" : "The last restore failed", since: end, reason: reason, still: still))
                }
            } else if r.short == true {
                let goes = r.reached.map { "The new database goes only up to \(BackupTime.inSentence($0, now: now, seconds: true))" } ?? "The new database ends before the moment you chose"
                out.append(BackupTrouble(id: .gap, words: "The last restore ended early", since: end, reason: "\(goes): a part of the log is missing."))
            }
        }
        let own = list.filter(\.own)
        if let newest = own.first(where: { !$0.running }), newest.failed {
            out.append(BackupTrouble(id: .backup, words: "The last backup failed", since: newest.createdAt, reason: BackupReason.of(newest.statusDetail)))
        }
        if let log = recovery?.binlog, log.enabled == true, let error = log.error, !error.isEmpty {
            out.append(BackupTrouble(id: .changes, words: "Changes are not being copied", since: log.shippedAt, reason: BackupReason.of(error)))
        }
        if recovery?.pitr == true, let base = list.first(where: { !$0.own && !$0.running }), base.failed {
            out.append(BackupTrouble(id: .base, words: "The last full copy failed", since: base.createdAt, reason: BackupReason.of(base.statusDetail)))
        }
        if let test = tests?.first(where: { !$0.running }), test.failed {
            out.append(BackupTrouble(id: .test, words: "The last test restore failed", since: test.finishedAt ?? test.startedAt, reason: BackupReason.of(test.detail)))
        }
        if recovery?.offsite == true {
            if let good = own.first(where: \.good), good.offsiteStatus == "failed" {
                let copied = own.first { $0.offsiteStatus == "uploaded" }
                out.append(BackupTrouble(id: .copy, words: "Copies elsewhere are failing", since: copied?.offsiteAt ?? copied?.createdAt, reason: BackupReason.elsewhere(good.offsiteDetail ?? "")))
            } else if let wal = recovery?.walShipping, let error = wal.lastError, !error.isEmpty {
                out.append(BackupTrouble(id: .log, words: "Copies elsewhere are failing", since: wal.lastShippedAt, reason: BackupReason.elsewhere(error)))
            }
        }
        return out
    }

    // MARK: From when

    var reach: BackupReach {
        let good = list.first { $0.own && $0.good }
        guard let recovery, recovery.pitr, let earliest = recovery.earliest else { return BackupReach(good: good) }
        // A stopped database's log is only what was copied of it; without a copy it cannot be read at all.
        // One on a server that does not answer has its whole log there, up to when it was last heard.
        let to: Date?
        if let away { to = away.since } else if running {
            guard let log = recovery.binlog, let error = log.error, !error.isEmpty else { return BackupReach(from: earliest, good: good) }
            to = log.shippedAt
        } else if let log = recovery.binlog { to = log.latest } else { to = recovery.offsite ? recovery.walShipping?.lastShippedAt : nil }
        guard let to, to > earliest else { return BackupReach(good: good) }
        return BackupReach(from: earliest, to: to, good: good)
    }

    // MARK: What the page says first

    /// Never better than it is: only what was made, tested or copied counts.
    func headline(now: Date = .now) -> BackupHeadline {
        let all = troubles(now: now), can = reach, span = can.anySecond(now: now)
        let facts = [awayFact, startFact, gapFact(can), nextFact(can, now), testFact(now), whereFact(all)].compactMap { $0 }

        if let doing = recovery?.restore, doing.finishedAt == nil {
            let what: String? = switch (doing.kind, doing.to) {
            case ("moment", let to?): "A new database, as it was \(BackupTime.inSentence(to, now: now, seconds: true))"
            case ("backup", let to?): "The backup from \(BackupTime.inSentence(to, now: now))"
            default: nil
            }
            return BackupHeadline(tone: .warning, busy: true, title: doing.kind == "import" ? "Importing…" : "Restoring…",
                                  facts: [what.map { BackupFact(id: .why, text: $0) }, BackupFact(id: .next, text: "Started \(Format.ago(doing.startedAt, now: now))")].compactMap { $0 },
                                  more: all)
        }
        // A reason that was just given is not given again.
        let more = zip(all.dropFirst(), all).map { t, before in
            var t = t
            if t.reason == before.reason { t.reason = "" }
            return t
        }
        if let trouble = all.first {
            // What goes on failing says below since when.
            return BackupHeadline(tone: .danger, title: trouble.words, aside: trouble.lasts ? nil : trouble.time(now: now), trouble: trouble, facts: [stillFact(trouble, can, now)], more: more)
        }
        if let span { return BackupHeadline(tone: can.to == nil ? .success : .neutral, title: "Can go back to \(span)", facts: facts) }
        if let good = can.good { return BackupHeadline(tone: tone(of: good, now), title: "Backed up \(BackupTime.when(good.createdAt, now: now))", facts: facts) }
        if asked || list.contains(where: { $0.own && $0.running }) {
            return BackupHeadline(tone: .warning, busy: true, title: "Making the first backup…", facts: facts.filter { $0.id == .where })
        }
        return BackupHeadline(tone: .neutral, title: rules.scheduled || !running ? "No backup yet" : "Not backed up", facts: facts.filter { $0.id != .test })
    }

    /// What mends the page, and where all is well, bringing something back.
    static func firstStep(_ trouble: BackupTrouble.Kind?, _ can: BackupReach, scheduled: Bool, storage: Bool, restore: Bool) -> BackupStep? {
        if trouble == .base { return .base }
        if can.from == nil, can.good == nil { return scheduled ? .backup : .daily }
        if trouble == .backup { return .backup }
        if trouble == .test { return .test }
        if trouble == .copy || trouble == .log, storage { return .copy }
        return restore ? .restore : nil
    }

    /// Green while the schedule keeps up; a backup older than that waits for the next one.
    private func tone(of good: KeptBackup, _ now: Date) -> Tone {
        guard rules.scheduled, running else { return .neutral }
        guard let due = BackupSchedule.next(rules.schedule, after: good.createdAt) else { return .success }
        return now < due.addingTimeInterval(2 * Self.hour) ? .success : .warning
    }

    /// Why nothing can be done here now.
    private var awayFact: BackupFact? { away.map { BackupFact(id: .why, text: "\($0.server) does not answer") } }

    /// What the last test restore showed; a failed one is a trouble.
    private func testFact(_ now: Date) -> BackupFact? {
        guard let tests else { return nil }
        if let last = tests.first {
            if last.failed { return nil }
            return BackupFact(id: .test, text: last.running ? "Testing a restore…" : "Test restore passed \(BackupTime.when(last.finishedAt ?? last.startedAt, now: now))")
        }
        guard rules.scheduled else { return nil }
        return BackupFact(id: .test, text: (rules.drillIntervalDays ?? 0) < 0 ? "Restores are not tested" : "No test restore yet")
    }

    /// Point-in-time recovery that is on but has nothing to start from yet: that is made at once.
    private var startFact: BackupFact? {
        guard running, let recovery, recovery.pitr, recovery.earliest == nil, recovery.archiving != false else { return nil }
        // MySQL starts from a backup, and none is made.
        if recovery.binlog != nil, !rules.scheduled { return nil }
        return BackupFact(id: .start, text: recovery.wholeSince == nil ? "Point-in-time recovery is starting" : "Point-in-time recovery is starting again")
    }

    /// Why it reaches back less far than it is set to.
    private func gapFact(_ can: BackupReach) -> BackupFact? {
        can.from != nil && recovery?.wholeSince != nil ? BackupFact(id: .gap, text: "Before that, a part of the log is missing") : nil
    }

    /// When the next backup is made, where the last one does not say enough.
    private func nextFact(_ can: BackupReach, _ now: Date) -> BackupFact? {
        if can.from != nil { return nil }
        if let good = can.good, tone(of: good, now) == .success { return nil }
        let has = can.good != nil
        guard rules.scheduled else { return has ? BackupFact(id: .next, text: "No backups are scheduled") : nil }
        if away != nil { return nil }
        guard running else { return BackupFact(id: .next, text: has ? "The next one is made when it runs again" : "The first one is made when it runs") }
        // A new database has its first within minutes, where point-in-time recovery needs one to start from.
        // Whether MySQL keeps the log for it is known once it was asked.
        if !has {
            if startFact != nil { return nil }
            if let log = recovery?.binlog, log.shippedAt == nil, (log.error ?? "").isEmpty { return nil }
        }
        return BackupSchedule.next(rules.schedule, after: now).map {
            BackupFact(id: .next, text: "The \(has ? "next" : "first") one is made \(BackupTime.ahead($0, now: now))")
        }
    }

    private func whereFact(_ all: [BackupTrouble]) -> BackupFact? {
        // That nothing is copied elsewhere at all is said by the row that leads to where it is set up.
        guard recovery?.offsite == true, all.isEmpty, list.contains(where: \.good) else { return nil }
        return list.contains { $0.offsiteStatus == "uploaded" } ? nil : BackupFact(id: .where, text: "Not copied elsewhere yet")
    }

    /// What still holds while something is wrong.
    private func stillFact(_ t: BackupTrouble, _ can: BackupReach, _ now: Date) -> BackupFact {
        func still(_ text: String) -> BackupFact { BackupFact(id: .still, text: text) }
        if let away { return still("\(away.server) does not answer: nothing can be restored until it does.") }
        if t.id == .test {
            if tests?.first?.running == true { return still("Testing again…") }
            return still(tests?.first { $0.status == "succeeded" }.map { "One passed \(BackupTime.when($0.finishedAt ?? $0.startedAt, now: now))." } ?? "None has passed yet.")
        }
        if let holds = t.still { return still(holds) }
        if t.id == .copy || t.id == .log {
            return still("No \(t.id == .copy ? "backup has" : "changes have") reached it \(t.since.map { "since \(BackupTime.sinceThen($0, now: now))" } ?? "yet").")
        }
        if t.id == .gap {
            // The restore had a new full copy made: replay does not pass the gap from an older one.
            let begun = recovery?.restore?.startedAt ?? .distantPast
            let again = list.first { !$0.own && $0.good && $0.finishedAt != nil && $0.createdAt >= begun }?.finishedAt
            return still(again.map { "Any second since \(BackupTime.sinceThen(BackupTime.start($0), now: now)) can be reached." } ?? "From the next full copy on, any second can be reached again.")
        }
        if let span = can.anySecond(now: now) { return still("You can still go back to \(span).") }
        if let good = can.good { return still("The newest good backup is from \(BackupTime.inSentence(good.createdAt, now: now)).") }
        return still("There is no good backup yet.")
    }
}

extension ServiceConfig.Backup {
    var scheduled: Bool { !(schedule ?? "").isEmpty }
}

// MARK: - What an import brought

/// The answer of an import: what was counted on both sides.
struct ImportResult: Decodable, Sendable, Equatable {
    struct Count: Decodable, Sendable, Equatable {
        let name: String
        let source: Int
        let target: Int
    }
    let counts: [Count]?
    let warnings: [String]?

    /// What arrived, and what did not arrive as it was.
    func words(engine: String?) -> (held: String?, doubt: String?) {
        let (thing, item) = Holds.of(engine)
        let counted = (counts ?? []).filter { $0.target >= 0 }
        let less = counted.filter { $0.source >= 0 && $0.source != $0.target }
        let more = less.count > 2 ? ", and \(less.count - 1) other \(thing)s differ" : less.count > 1 ? ", and 1 other \(thing) differs" : ""
        let doubts = less.prefix(1).map { "\($0.name) has \(Format.plural($0.target, item)) here and \(Format.count($0.source)) there\(more)." } + (warnings ?? [])
        return (counted.isEmpty ? nil : "\(Format.plural(counted.count, thing)), \(Format.plural(counted.reduce(0) { $0 + $1.target }, item))",
                doubts.isEmpty ? nil : doubts.joined(separator: " "))
    }
}

// MARK: - What a storage elsewhere answers

/// What a storage answers when it does not take a copy, in words a person can act on.
struct StorageProblem: Equatable {
    let summary: String
    let fix: String

    private static let known: [(String, String, String)] = [
        ("does not match the pinned key", "It shows another identity than the one you trusted", "If it was reinstalled or moved, that is why. Otherwise somebody else may be answering for it."),
        ("no key found|passphrase protected|cannot decode|private key: ", "The private key cannot be read", "Paste all of it, in OpenSSH or PEM form and without a passphrase."),
        ("unable to authenticate", "It refuses this user or password", "Check both. A private key has to be known there first."),
        ("no such host|server misbehaving", "There is no server with this name", "Check how it is written."),
        ("connection refused", "It refuses the connection", "Check that it is switched on there, and the port."),
        ("i/o timeout|deadline exceeded|no route to host|network is unreachable", "It does not answer", "Check the address, and that it lets this server in."),
        ("region '[^']*' is wrong; expecting '([^']+)'", "The bucket is in $1", "Enter that as its region."),
        ("bucket does not exist|NoSuchBucket", "There is no bucket with this name", "Create it there first, or check its name and region."),
        ("access key id you provided does not exist|InvalidAccessKeyId", "It does not know this access key", "Check it, and that it has not been deleted there."),
        ("signature we calculated does not match|SignatureDoesNotMatch", "The secret key is not the one of this access key", "Enter it again."),
        ("access denied|AccessDenied", "The key may not use this bucket", "It has to read, write, list and delete there."),
        ("permission denied", "The user may not write to this folder", "Choose another one under Advanced, or let the user write there."),
        ("no space left|quota", "It is full", "Make room there, or keep backups for fewer days."),
        ("reduce your request rate|slow ?down|service unavailable|too many requests", "It is too busy right now", ""),
        ("HTTP response to HTTPS client", "It does not speak HTTPS", "Turn on Plain HTTP under Advanced if it stands on your own network. The access key then travels in the open."),
        ("x509|certificate", "Its certificate is not valid", "Check the address: the certificate has to be for it."),
    ]

    /// The known ones; nil for an answer nobody has put into words yet.
    init?(_ answer: String) {
        for (pattern, summary, fix) in Self.known {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: answer, range: NSRange(answer.startIndex..., in: answer)) else { continue }
            let found = match.numberOfRanges > 1 ? Range(match.range(at: 1), in: answer).map { String(answer[$0]) } ?? "" : ""
            self.summary = summary.replacing("$1", with: found)
            self.fix = fix
            return
        }
        return nil
    }

    init(summary: String, fix: String = "") {
        self.summary = summary
        self.fix = fix
    }

    /// The answer itself, without what Servera says before it.
    static func answer(_ message: String) -> String {
        message.replacing(#/^(the target did not pass the write/read test|could not read the server's host key): /#.ignoresCase(), with: "")
    }

    /// It was asked over HTTPS and answered without.
    static func speaksPlain(_ answer: String) -> Bool { answer.localizedCaseInsensitiveContains("HTTP response to HTTPS client") }

    /// An error without the names of the files a storage was asked for: they say nothing to a person.
    static func withoutFiles(_ error: String) -> String {
        error.replacing(#/^(upload \S+|binlog\.\d+): /#.ignoresCase(), with: "").replacing(#/\b(s3|sftp) (put|get|open) \S+: /#.ignoresCase(), with: "")
            .replacing(#/ {2,}/#, with: " ")
    }

    /// What is wrong, where the storage has not been named: "The storage does not answer".
    static func fault(_ answer: String) -> String {
        StorageProblem(answer)?.summary.replacing(#/^It /#, with: "The storage ").replacing(#/^Its /#, with: "The storage’s ") ?? withoutFiles(answer)
    }

    /// The same with what to do about it.
    static func reason(_ answer: String) -> String {
        guard let known = StorageProblem(answer) else { return withoutFiles(answer) }
        return "\(fault(answer)). \(known.fix)".trimmingCharacters(in: .whitespaces)
    }
}
