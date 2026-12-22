import Foundation

/// A notification in the words everything else uses: what happened to which thing as the title
/// ("api is down"), why and where under it. The installation sends a label with a name and a whole
/// sentence ("Crashed · api", "api (shop/production) crashed: out of memory"); what does not read like
/// that is shown as it came.
struct PushWords: Equatable {
    let title: String
    let body: String

    /// `sent`: when it was, which gives a time of day in it its day.
    init(type: String, title: String, body: String, sent: Date? = nil) {
        let sentence = Self.durations(String(body.drop { !$0.isLetter && !$0.isNumber && $0 != "\"" }))
        // "High CPU on api (shop/production): cpu is 0.9 (above 0.8)", "Resolved: High CPU on api (shop/production)"
        if type.hasPrefix("monitor."), let found = sentence.firstMatch(of: /^(?:Resolved: )?(.+?) \(([^()]+)\/([^()\/]+)\)(?:: (.+))?$/.dotMatchesNewlines()) {
            self.title = type == "monitor.resolved" ? "\(found.1) is over" : String(found.1)
            self.body = [Self.place(found.2, found.3), found.4.map(String.init)].compactMap { $0 }.joined(separator: " · ")
            return
        }
        // "14 tables disappeared from postgres (shop/production) at 12:02 UTC. users, orders and 12 more. Servera can open them again."
        if type == "database.tables_gone", let found = sentence.firstMatch(of: /^(.+?) (at|around) (\d\d):(\d\d) UTC\.\s*(.*)$/.dotMatchesNewlines()),
           let hour = Int(found.3), let minute = Int(found.4) {
            // The place stands behind the database's name, also in the middle: "The table users in postgres (shop/production) lost its rows".
            let what = String(found.1), at = what.firstMatch(of: /\ \(([^()]+)\/([^()\/]+)\)/)
            let rest = "\(found.2) \(Self.clock(hour, minute, before: sent ?? .now)). \(found.5)".trimmingCharacters(in: .whitespaces)
            self.title = at.map { what.replacingCharacters(in: $0.range, with: "") } ?? what
            self.body = at.map { "\(Self.place($0.1, $0.2)) · \(rest)" } ?? Self.capital(rest)
            return
        }
        guard let name = title.split(separator: " · ", maxSplits: 1).dropFirst().first.map(String.init),
              let say = Self.titles[type] else {
            (self.title, self.body) = (title, sentence)
            return
        }
        // "api (shop/production) failed to deploy: the build failed"
        let found = sentence.firstMatch(of: /\(([^()]+)\/([^()\/]+)\)[^:]*(?::\s*(.+))?/.dotMatchesNewlines())
        let why = found.flatMap(\.output.3).map(String.init)
        // Nothing failed: the new version was not put live (ADR 0105).
        let held = sentence.contains(") was held back")
        self.title = held ? "\(name) was held back" : say.replacing("{name}", with: name)
        if let found {
            self.body = [why.map { Self.reason($0) }, Self.place(found.1, found.2)].compactMap { $0 }.joined(separator: " · ")
        } else if let rest = sentence.firstMatch(of: /^[^:.]*:\s+(.+)$/.dotMatchesNewlines()) {
            self.body = Self.capital(String(rest.1))
        } else {
            self.body = sentence
        }
    }

    private static let titles = [
        "deployment.started": "{name} is deploying",
        "deployment.succeeded": "{name} is live",
        "deployment.failed": "{name} failed",
        "deployment.restored": "{name} failed",
        "deployment.crashed": "{name} is down",
        "deployment.oom_killed": "{name} ran out of memory",
        "deployment.recovered": "{name} is online again",
        "deployment.removed": "{name} is stopped",
        "cron.failed": "A run of {name} failed",
        "backup.failed": "The last backup of {name} failed",
        "backup.drill_failed": "The last backup of {name} cannot be restored",
        "database.rebuilt": "{name} is rebuilt",
        "database.rebuild_failed": "The rebuild of {name} failed",
        "database.taken_over": "The standby of {name} took over",
        "node.offline": "{name} is offline",
        "node.online": "{name} is online again",
        "node.disk_low": "{name} is almost full",
        "node.disk_ok": "{name} has room again",
        "node.memory_high": "{name} is almost out of memory",
        "node.memory_ok": "{name} has memory again",
        "node.raid_degraded": "A disk of {name} is gone",
        "node.raid_ok": "{name} has all its disks again",
        "node.disk_failing": "A disk of {name} is failing",
        "node.disk_healthy": "The disks of {name} are healthy again",
    ]

    /// The environment is named where it is not the usual one.
    private static func place(_ project: Substring, _ environment: Substring) -> String {
        environment == "production" ? String(project) : "\(project), \(environment)"
    }

    /// "2m0s", as the installation writes a duration, is 2 min.
    private static func durations(_ text: String) -> String {
        text.replacing(/\b(?:(\d+)h)?(\d+)m(\d+)s\b/) { m in
            let parts = [(m.1 ?? "0", "hr"), (m.2, "min"), (m.3, "s")].filter { $0.0 != "0" }.map { "\($0.0) \($0.1)" }
            return parts.isEmpty ? "0 s" : parts.joined(separator: " ")
        }
    }

    /// A time of day of the last 24 hours in UTC, as the clock here showed it.
    private static func clock(_ hour: Int, _ minute: Int, before sent: Date) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        var at = utc.date(bySettingHour: hour, minute: minute, second: 0, of: sent) ?? sent
        if at > sent { at = utc.date(byAdding: .day, value: -1, to: at) ?? at }
        return at.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "en_GB")))
    }

    private static func reason(_ text: String) -> String { capital(text.hasSuffix(".") ? String(text.dropLast()) : text) }
    private static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}
