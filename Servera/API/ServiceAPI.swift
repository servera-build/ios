import Foundation

// What a service's panel reads besides its canvas node: deployments, metrics and log lines.

/// GET /services/{id}/metrics: CPU and memory over a range.
struct ResourceMetrics: Decodable, Sendable {
    struct Point: Decodable, Sendable {
        let ts: Date
        let cpuPercent: Double
        let memoryBytes: Double
    }
    let points: [Point]
}

/// GET /services/{id}/http-metrics: requests and response times over a range.
struct HTTPMetrics: Decodable, Sendable {
    struct Point: Decodable, Sendable {
        let ts: Date
        let requests: Double
        let errorRate: Double?
        let p95Ms: Double?
    }
    let summary: Point?
    let points: [Point]
}

/// A line of a deployment's build or start, from GET /deployments/{id}/logs.
struct DeploymentLogLine: Decodable, Sendable {
    let seq: Int
    let ts: Date
    let stream: String
    var level: String?
    let line: String
}

struct NodeSummary: Decodable, Sendable {
    let id: UUID
    let name: String
}

/// What started a deployment, in the dashboard's words (lib/triggers.ts).
func triggerName(_ trigger: String?) -> String {
    let names = [
        "manual": "deployed by hand", "push": "from a push", "create": "when created", "import": "imported",
        "redeploy": "redeployed", "rollback": "rolled back", "restore": "restored after a failed deployment",
        "rebuild": "by a database rebuild", "config": "after a settings change", "move": "moved to another server",
        "move-rollback": "moved back to its server", "failover": "took over after its server was lost",
        "standby-follow": "to follow its database", "image-update": "to a newer image",
        "image-auto-update": "to a newer image, in its update window", "schedule": "on schedule",
        "data-import": "after its data was imported", "password-rotation": "after a password change",
        "bucket-credentials": "after new bucket credentials", "bucket-recreated": "after its bucket was recreated",
    ]
    guard let trigger else { return "" }
    return names[trigger] ?? trigger
}

/// Times as the dashboard writes them (lib/format.ts, en-GB): a 24-hour clock, the day before the month.
enum Clock {
    private static let locale = Locale(identifier: "en_GB")

    /// "17:21:54"
    static func time(_ date: Date, seconds: Bool = true) -> String {
        date.formatted(Date.FormatStyle(locale: locale).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
            .second(seconds ? .twoDigits : .omitted))
    }

    /// "16 Dec 2026, 11:40:25"
    static func dateTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .standard, locale: locale))
    }
}
