import Foundation

/// A notification in the words everything else uses: what happened to which thing as the title
/// ("api is down"), why and where under it. The installation sends a label with a name and a whole
/// sentence ("Crashed · api", "api (shop/production) crashed: out of memory"); what does not read like
/// that is shown as it came.
struct PushWords: Equatable {
    let title: String
    let body: String

    init(type: String, title: String, body: String) {
        let sentence = String(body.drop { !$0.isLetter && !$0.isNumber && $0 != "\"" })
        guard let name = title.split(separator: " · ", maxSplits: 1).dropFirst().first.map(String.init),
              let say = Self.titles[type] else {
            (self.title, self.body) = (title, sentence)
            return
        }
        self.title = say.replacing("{name}", with: name)
        // "api (shop/production) failed to deploy: the build failed"
        if let found = sentence.firstMatch(of: /\(([^()]+)\/([^()\/]+)\)[^:]*(?::\s*(.+))?/.dotMatchesNewlines()) {
            let place = found.2 == "production" ? String(found.1) : "\(found.1), \(found.2)"
            self.body = [found.3.map { Self.reason(String($0)) }, place].compactMap { $0 }.joined(separator: " · ")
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

    private static func reason(_ text: String) -> String { capital(text.hasSuffix(".") ? String(text.dropLast()) : text) }
    private static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}
