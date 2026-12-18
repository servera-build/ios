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

/// A line of a service's output, from GET /services/{id}/logs.
struct RuntimeLogLine: Decodable, Sendable {
    let ts: Date
    let stream: String?
    let level: String?
    let line: String
    /// The container that wrote it, srv-<slug>-<deployment>-<replica>: the Mac marks the replica.
    var source: String?
}

/// A line of a deployment's build or start, from GET /deployments/{id}/logs.
struct DeploymentLogLine: Decodable, Sendable {
    let seq: Int
    let ts: Date
    let stream: String
    let line: String
}

/// GET /deployments/{id}?format=json&after=…: a deployment's lines so far.
struct DeploymentLogs: Decodable, Sendable {
    let deployment: Deployment
    let lines: [DeploymentLogLine]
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

/// What a service is, in words (lib/serviceKind.ts): "PostgreSQL", "GitHub repository", "Bun function".
func serviceKindLabel(_ item: CanvasService) -> String {
    let engines = ["postgres": "PostgreSQL", "redis": "Redis", "valkey": "Redis", "mysql": "MySQL", "mariadb": "MariaDB", "mongo": "MongoDB"]
    if item.service.template == "bucket" { return "S3 bucket" }
    if let engine = engines[item.service.template ?? ""] ?? engines[item.service.icon ?? ""] { return engine }
    let source = item.config?.source
    switch source?.type {
    case "repo":
        let repo = source?.repo ?? ""
        if repo.contains("gitlab") { return "GitLab repository" }
        if repo.contains("github") || repo.range(of: #"^[\w.-]+/[\w.-]+$"#, options: .regularExpression) != nil { return "GitHub repository" }
        return "Git repository"
    case "image": return "Docker image"
    case "code":
        let runtimes = ["bun": "Bun", "node": "Node", "python": "Python", "deno": "Deno", "go": "Go", "php": "PHP"]
        return "\(runtimes[source?.runtime ?? ""] ?? "A") function"
    default: return "Empty service"
    }
}

func formatBytes(_ bytes: Double) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var value = bytes
    var unit = 0
    while value >= 1024, unit < units.count - 1 { value /= 1024; unit += 1 }
    return unit == 0 ? "\(Int(value)) B" : String(format: value < 10 ? "%.1f %@" : "%.0f %@", value, units[unit])
}

func formatMegabytes(_ mb: Double) -> String {
    mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: mb < 10 ? "%.1f MB" : "%.0f MB", mb)
}

func formatPercent(_ value: Double) -> String {
    if value == 0 { return "0%" }
    if value < 0.1 { return "<0.1%" }
    if value < 10 { return String(format: "%.1f%%", value) }
    return "\(Int(value.rounded()))%"
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let s = Int(seconds.rounded())
    if s < 60 { return "\(s)s" }
    if s < 3600 { return "\(s / 60)m \(s % 60)s" }
    return "\(s / 3600)h \((s % 3600) / 60)m"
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
