import Foundation

/// A block of the environment's dashboard, read from the document it is kept in: the document
/// itself is kept whole and written back, so fields this app does not know are never dropped.
struct ProjBlock: Identifiable, Hashable {
    var raw: JSONValue

    var id: String { raw["id"].string ?? "" }
    var kind: String { raw["kind"].string ?? "cpu" }
    var title: String { raw["title"].string ?? ProjObs.kind(kind).label }
    var description: String? { raw["description"].string.flatMap { $0.isEmpty ? nil : $0 } }
    var services: [UUID] { (raw["services"].array ?? []).compactMap { $0.string.flatMap(UUID.init(uuidString:)) } }
    var wide: Bool { raw["wide"].bool ?? false }
    var query: String { raw["query"].string ?? "" }
    var errorsOnly: Bool { raw["errorsOnly"].bool ?? false }
    var status: String { raw["status"].string ?? "" }
}

/// What a dashboard can show, its ranges and its formats (catalog.tsx).
enum ProjObs {
    struct Kind {
        let kind: String
        let label: String
        let icon: String
        let description: String
        let group: String
    }

    /// What a block can be, in the order the Add Block menu lists them.
    static let kinds = [
        Kind(kind: "usage", label: "Resource Usage", icon: "square.grid.2x2", description: "What the environment uses now, and moved in the range", group: "Overview"),
        Kind(kind: "cpu", label: "CPU Usage", icon: "cpu", description: "vCPU in use by each service", group: "Resources"),
        Kind(kind: "memory", label: "Memory Usage", icon: "memorychip", description: "Memory in use by each service", group: "Resources"),
        Kind(kind: "egress", label: "Network Egress", icon: "arrow.up.to.line", description: "Bytes each service sent", group: "Resources"),
        Kind(kind: "ingress", label: "Network Ingress", icon: "arrow.down.to.line", description: "Bytes each service received", group: "Resources"),
        Kind(kind: "disk", label: "Disk Usage", icon: "internaldrive", description: "Space used on each volume", group: "Resources"),
        Kind(kind: "requests", label: "HTTP Requests", icon: "waveform.path.ecg", description: "Requests through the edge, per service", group: "HTTP"),
        Kind(kind: "errors", label: "HTTP 5xx Rate", icon: "chart.line.uptrend.xyaxis", description: "Share of responses that were server errors", group: "HTTP"),
        Kind(kind: "latency", label: "HTTP Latency", icon: "gauge.with.needle", description: "95th percentile response time", group: "HTTP"),
        Kind(kind: "http_logs", label: "HTTP Logs", icon: "globe", description: "Recent requests, filtered by status", group: "Logs"),
        Kind(kind: "logs", label: "Logs", icon: "text.alignleft", description: "Recent output of the services, filtered", group: "Logs"),
    ]

    static func kind(_ k: String) -> Kind { kinds.first { $0.kind == k } ?? kinds[1] }

    /// The time ranges a dashboard shows; HTTP data reaches back 24 hours, resources 7 days.
    static let ranges = [("15m", "Last 15 min"), ("1h", "Last hour"), ("6h", "Last 6 hours"), ("24h", "Last 24 hours"), ("168h", "Last 7 days")]

    /// "1.2 GB", as the dashboard's bytes().
    static func bytes(_ n: Double, digits: Int = 1) -> String {
        guard n.isFinite else { return "—" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = n
        var i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        return "\(String(format: "%.\(i == 0 ? 0 : digits)f", v)) \(units[i])"
    }

    static func format(_ metric: String) -> (Double) -> String {
        switch metric {
        // Below a hundredth, a third decimal keeps an axis's small steps apart.
        case "cpu": { v in "\(String(format: v < 0.01 && v > 0 ? "%.3f" : v < 0.1 && v > 0 ? "%.2f" : "%.1f", v)) vCPU" }
        case "memory", "disk": { v in bytes(v, digits: v >= 1_073_741_824 ? 2 : 0) }
        case "egress", "ingress": { v in bytes(v, digits: 0) }
        case "requests": { v in v >= 1000 ? String(format: "%.1fk", v / 1000) : "\(Int(v.rounded()))" }
        case "errors": { v in "\(String(format: v < 10 ? "%.1f" : "%.0f", v))%" }
        case "latency": { v in v >= 1000 ? String(format: "%.1f s", v / 1000) : "\(Int(v.rounded())) ms" }
        default: { v in String(format: "%.1f", v) }
        }
    }

    @MainActor private static var seq = 0

    /// A new block's id: unique within the dashboard.
    @MainActor
    static func newID() -> String {
        seq += 1
        return "b\(String(Int(Date.now.timeIntervalSince1970 * 1000), radix: 36))\(String(seq, radix: 36))"
    }

    /// The dashboard an environment starts with when asked for a simple one.
    @MainActor
    static func simpleDashboard() -> [JSONValue] {
        func b(_ kind: String, _ extra: [String: JSONValue] = [:]) -> JSONValue {
            .object(["id": .string(newID()), "kind": .string(kind), "title": .string(self.kind(kind).label)].merging(extra) { $1 })
        }
        return [b("usage"), b("logs", ["title": .string("Error Logs"), "errorsOnly": .bool(true)]), b("cpu"), b("memory"),
                b("egress"), b("disk"), b("requests"), b("latency")]
    }
}

/// GET /projects/{id}/observability: one line per item over the range.
struct ProjSeriesResult: Decodable, Sendable {
    struct Series: Decodable, Sendable {
        let id: String
        let name: String
        let values: [Double?]
    }
    let times: [Date]?
    let series: [Series]
    let warnings: [String]
}

/// GET /projects/{id}/observability/usage.
struct ProjUsage: Decodable, Sendable {
    let cpu: Double
    let memoryBytes: Double
    let diskBytes: Double
    let egressBytes: Double
    let requests: Double
    let errors: Double
    let running: Int
    let services: Int
}

/// A request through the edge (GET /projects/{id}/observability/http-logs).
struct ProjHTTPLog: Decodable, Sendable {
    let ts: Date
    let host: String
    let method: String
    let path: String
    let status: Int
    let durationMs: Double
    let service: String
}
