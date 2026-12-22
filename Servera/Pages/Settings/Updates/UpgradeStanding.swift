import Foundation

/// Where an installation stands: the one thing Updates says.
enum UpgradeStanding {
    case upgrading(to: String, serversOnly: Bool)
    case failed(to: String, why: String, log: String)
    case new(SetRelease)
    /// Servera is current and these servers are not.
    case behind([SetUpgrade.Node])
    case source, off, unchecked, current
    case unreachable(String)

    /// What stands above everything else, first: an upgrade under way, one that failed, a newer
    /// release, servers left behind, and why nobody can say whether there is a newer release.
    init(_ v: SetVersion, _ u: SetUpgrade?, now: Date = .now) {
        let failed = u.flatMap { Self.failure(v, $0, now) }
        if let u, failed == nil, u.underWay {
            // The servers' own upgrade has no part of Servera's in it.
            let serversOnly = u.nodesRunning && !(u.plan?.phase == "servera" || u.plan?.phase == "servers")
            self = .upgrading(to: serversOnly ? v.current : u.plan?.version ?? u.status?.version ?? v.current, serversOnly: serversOnly)
        } else if let failed, !v.updateAvailable || v.latest == nil || Version.same(v.latest?.version, failed.to) {
            // One that failed is said for as long as it is the newest there is to go to.
            self = .failed(to: failed.to, why: failed.why, log: failed.log)
        } else if v.updateAvailable, let release = v.latest {
            self = .new(release)
        } else if let servers = u?.lagging(v), !servers.isEmpty {
            self = .behind(servers)
        } else if !Version.isRelease(v.current) {
            self = .source
        } else if !v.checkEnabled {
            self = .off
        } else if let why = v.checkError, !why.isEmpty {
            self = .unreachable(why)
        } else {
            self = v.checkedAt == nil ? .unchecked : .current
        }
    }

    /// How long a started upgrade may be without any word of it: its first step can pull an image for minutes.
    private static let silent = 30.0 * 60
    private static let quiet = "It stopped without saying why."

    /// The last upgrade's failure, while the installation still runs what it ran before it.
    private static func failure(_ v: SetVersion, _ u: SetUpgrade, _ now: Date) -> (to: String, why: String, log: String)? {
        let status = u.freshStatus
        guard let to = status?.version ?? u.plan?.version, !Version.same(to, v.current) else { return nil }
        func failed(_ why: String) -> (String, String, String) { (to, why.isEmpty ? quiet : why, status?.log ?? "") }
        if status != nil, u.stale { return failed(quiet) }
        switch status?.state {
        case "rolled-back": return failed("It did not start, so Servera went back to \(Version.plain(v.current)) by itself. Nothing is lost.")
        case "failed": return failed(Version.reason(status!.detail.isEmpty ? status!.step : status!.detail))
        case "running": return nil
        default: break
        }
        if u.plan?.phase == "failed" { return failed(Version.reason(u.plan?.detail ?? "")) }
        if u.plan?.phase == "servera", let started = u.plan?.startedAt, now.timeIntervalSince(started) > silent { return failed(quiet) }
        return nil
    }
}

/// The steps of an upgrade, in order (ADR 0070).
enum UpgradeStep: CaseIterable {
    case download, backup, restart, servers

    var label: String {
        switch self {
        case .download: "Download"
        case .backup: "Back up"
        case .restart: "Restart"
        case .servers: "Other servers"
        }
    }

    /// Which step it is on, from the upgrader's own step line and the servers' progress.
    init(_ u: SetUpgrade, away: Bool, to target: String) {
        if u.nodesRunning || u.plan?.phase == "servers" { self = .servers; return }
        if u.status?.state == "succeeded", Version.same(u.status?.version, target) { self = .servers; return }
        if away { self = .restart; return }
        let step = (u.freshStatus?.step ?? "").lowercased()
        if step.hasPrefix("backing up") { self = .backup; return }
        self = step.contains("healthy") || ["switching", "starting servera", "waiting", "checking"].contains(where: step.hasPrefix) ? .restart : .download
    }
}

extension SetUpgrade {
    /// Whether an upgrade is under way: Servera's own, or the other servers' after it.
    var underWay: Bool { (status?.state == "running" && !stale) || nodesRunning || plan?.phase == "servera" || plan?.phase == "servers" }

    /// What the upgrader last reported, unless it is about the try before this one. Its times are whole seconds.
    var freshStatus: Status? {
        guard let status, let started = plan?.startedAt, let told = Version.date(status.updatedAt), told < started.addingTimeInterval(-2) else { return status }
        return nil
    }

    var others: [Node] { nodes.filter { !$0.controlPlane } }

    /// The servers whose agent is of another version than Servera. One that never connected has none.
    func lagging(_ v: SetVersion) -> [Node] {
        Version.isRelease(v.current) ? others.filter { !$0.version.isEmpty && !Version.same($0.version, v.current) } : []
    }

    /// The servers that an upgrade of theirs alone is about: the ones it has been to, and the ones still to come.
    func ownServers(_ v: SetVersion) -> [String] {
        nodesDone.map(\.node) + lagging(v).map(\.name).filter { name in !nodesDone.contains { $0.node == name } }
    }

    /// Why a server stayed behind, when it was tried.
    func why(_ name: String) -> String? {
        let now = nodesDone.first { $0.node == name && !$0.ok }?.detail
        let then = plan?.phase == "failed" && plan?.detail?.hasPrefix("\(name): ") == true ? plan?.detail.map { String($0.dropFirst(name.count + 2)) } : nil
        return (now ?? then).map(Version.reason).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The last upgrade in a sentence or two: from where to where, when, and how it ended.
    var last: String {
        guard let status else { return "" }
        let way = "\(status.from.isEmpty ? "To" : "From \(Version.plain(status.from)) to") \(Version.plain(status.version))"
        let told = Version.date(status.updatedAt)
        let auto = plan?.auto == true && Version.same(plan?.version, status.version)
        let head = "\(way), \(Format.ago(told))\(auto ? ", by itself" : "")."
        if status.state == "succeeded" {
            guard let told, let started = Version.date(status.startedAt) else { return head }
            return "\(head) It took \(Format.duration(told.timeIntervalSince(started)))."
        }
        let why = status.state == "rolled-back" ? "The new version did not start, so Servera went back to \(Version.plain(status.from))."
            : Version.reason(status.detail.isEmpty ? status.step : status.detail)
        return "\(head) It failed. \(why)"
    }
}

extension SetVersion {
    /// Whether there is an upgrade to greet: one that ended in the last half hour, on every server, and was not seen yet.
    func justUpgraded(_ u: SetUpgrade, now: Date = .now) -> Bool {
        guard !Version.same(notice?.seen, current) else { return false }
        func recent(_ at: Date?) -> Bool { at.map { now.timeIntervalSince($0) < 30 * 60 } ?? false }
        if let plan = u.plan, Version.same(plan.version, current) { return plan.phase == "done" && recent(plan.finishedAt) }
        return recent(upgradedAt) && u.status?.state == "succeeded" && Version.same(u.status?.version, current)
    }

    /// Why this one should not wait (ADR 0069).
    var urgency: String {
        let fixes = ReleaseNews(behind).items.count(where: \.security)
        if fixes > 0 { return fixes == 1 ? "It fixes a security issue." : "It fixes \(fixes) security issues." }
        return "You are \(Format.plural(behind.count, "release")) behind."
    }
}

/// Versions, and what their upgraders say, in words.
enum Version {
    /// Said without the "v" of the tag: "0.2.0".
    static func plain(_ version: String?) -> String {
        let version = version ?? ""
        return version.hasPrefix("v") ? String(version.dropFirst()) : version
    }

    static func same(_ a: String?, _ b: String?) -> Bool { plain(a) == plain(b) }

    /// A build that has releases to compare itself with; one from source is named by its commit.
    static func isRelease(_ version: String) -> Bool { version.wholeMatch(of: /v?\d+\.\d+\.\d+(-[0-9A-Za-z.\-]+)?/) != nil }

    static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    /// What stopped an upgrade, in words: the upgrader's own line names images and files.
    static func reason(_ detail: String) -> String {
        let said = detail.lowercased()
        func says(_ any: String...) -> Bool { any.contains(where: said.contains) }
        if says("cannot pull", "pull the upgrader") { return "The new version could not be downloaded. Check that the server reaches the registry and has room on its disk." }
        if says("backup failed", "backup is empty", "backup is not readable") { return "The backup before it failed, so nothing was changed." }
        if says("rolled back", "went back") { return "The new version did not start, so it went back." }
        if says("is offline") { return "It was offline." }
        if says("cannot run the upgrader") { return "Its agent is too old to upgrade itself." }
        if says("did not come back") { return "It did not come back within 15 minutes." }
        let text = String(detail.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240)).asSentence
        return text.isEmpty || text.last.map({ ".!?…".contains($0) }) == true ? text : "\(text)."
    }

    /// Why nobody can say whether there is a newer release, from what the check ran into.
    static func unreachable(_ error: String) -> String {
        let host = error.firstMatch(of: /https?:\/\/([^\/\s":]+)/).map { String($0.1) } ?? "GitHub"
        if error.contains(/(?i)rate limit|\b(403|429)\b/) { return "\(host) asks to wait before the next check. Servera looks again by itself." }
        if error.contains(/(?i)no such host|dial |timeout|deadline|refused|unreachable|reset by peer|certificate|tls:|EOF/) { return "The server cannot reach \(host)." }
        return reason(error)
    }
}

/// When Servera may update itself (ADR 0104): hours in UTC, and the days, 0 for Sunday; none for every day.
struct AutoHours: Codable, Sendable, Equatable {
    var days: [Int]?
    var startHour = 2
    var endHour = 5

    /// The week as the calendar reads it here, Monday first.
    static let week: [(day: Int, letter: String, name: String)] = [
        (1, "M", "Monday"), (2, "T", "Tuesday"), (3, "W", "Wednesday"), (4, "T", "Thursday"), (5, "F", "Friday"), (6, "S", "Saturday"), (0, "S", "Sunday"),
    ]

    static func clock(_ hour: Int) -> String { hour < 10 ? "0\(hour):00" : "\(hour):00" }

    var dayWords: String {
        switch Set(days ?? []) {
        case []: "Every day"
        case [1, 2, 3, 4, 5]: "Weekdays"
        case [0, 6]: "Weekends"
        case let some: Self.week.filter { some.contains($0.day) }.map { String($0.name.prefix(3)) }.joined(separator: ", ")
        }
    }

    /// Nothing when it is open all day.
    var hourWords: String? { startHour == endHour ? nil : "\(Self.clock(startHour))–\(Self.clock(endHour)) UTC" }

    /// What the hours mean, where that is not plain.
    var note: String? {
        if startHour == endHour { return "Any time of the day." }
        let offset = TimeZone.current.secondsFromGMT()
        func here(_ hour: Int) -> String {
            let minutes = ((hour * 60 + offset / 60) % 1440 + 1440) % 1440
            return String(format: "%02d:%02d", minutes / 60, minutes % 60)
        }
        let parts = [startHour > endHour ? "Past midnight, into the next day." : nil, offset == 0 ? nil : "\(here(startHour))–\(here(endHour)) your time."]
        return parts.contains { $0 != nil } ? parts.compactMap(\.self).joined(separator: " ") : nil
    }

    /// When the window opens next: the day and the hour, or nil when it is open now.
    func next(after now: Date = .now) -> (day: String, hour: String)? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        for i in 0..<(8 * 24) {
            let at = utc.dateComponents([.weekday, .hour], from: now.addingTimeInterval(Double(i) * 3600))
            let weekday = (at.weekday ?? 1) - 1, hour = at.hour ?? 0
            // The hours past midnight belong to the evening they began in.
            let day = startHour > endHour && hour < endHour ? (weekday + 6) % 7 : weekday
            let open = startHour == endHour || (startHour < endHour ? hour >= startHour && hour < endHour : hour >= startHour || hour < endHour)
            guard open, days?.isEmpty != false || days!.contains(day) else { continue }
            return i == 0 ? nil : (Self.week.first { $0.day == weekday }?.name ?? "", "\(Self.clock(hour)) UTC")
        }
        return nil
    }
}

/// The row of updating by itself: when it goes next, or its window, and what it leaves to a person.
struct AutoLine {
    var value: String
    /// The hours, which a phone has no room for.
    var hours: String?
    var note: String?
    var tone: Tone?

    init(_ v: SetVersion, _ u: SetUpgrade) {
        guard let auto = u.auto else { value = "Off"; return }
        value = auto.window.dayWords
        hours = auto.window.hourWords.map { ", \($0)" }
        if !v.checkEnabled {
            note = "It cannot, because checks for updates are off."
            tone = .warning
        } else if let next = auto.next, !next.isEmpty {
            if let opens = auto.window.next() {
                value = "\(Version.plain(next)), \(opens.day)"
                hours = " \(opens.hour)"
            } else {
                value = "\(Version.plain(next)), in a few minutes"
                hours = nil
            }
        } else if let asks = auto.asks, !asks.isEmpty {
            note = "\(Version.plain(asks)) waits for you. Something has to be done or known first."
            tone = .warning
        } else if let plan = u.plan, plan.auto == true, plan.phase == "failed", !Version.same(plan.version, v.current), !Version.same(plan.version, v.latest?.version) {
            // One that failed is the head's to say while it is the newest there is.
            note = "\(Version.plain(plan.version)) failed \(Format.ago(plan.finishedAt ?? plan.startedAt))."
            tone = .danger
        }
    }
}
