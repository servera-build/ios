import Foundation

/// What a chart on Health measures.
enum HealthMetric: String, CaseIterable, Sendable {
    case requests, latency, errors, cpu, memory, disk, egress, ingress

    var name: String {
        switch self {
        case .requests: "Requests"
        case .latency: "Response time"
        case .errors: "Failed requests"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .disk: "Disk"
        case .egress: "Data sent"
        case .ingress: "Data received"
        }
    }

    /// What its name leaves open, quieter beside it.
    var aside: String? { self == .latency ? "p95" : self == .errors ? "5xx" : nil }

    var unit: ChartUnit {
        switch self {
        case .requests: .count
        case .latency: .milliseconds
        // All of one core is 100 %, as everywhere else.
        case .errors, .cpu: .percent
        case .memory, .disk, .egress, .ingress: .bytes
        }
    }

    /// From the server's unit to the one it is read in.
    var scale: Double { self == .cpu ? 100 : 1 }
    /// Counted over each step rather than measured in it.
    var isSummed: Bool { [.requests, .egress, .ingress].contains(self) }
    /// Measured where requests come in: a service without a domain has none of it, and a day is kept.
    var isHTTP: Bool { [.requests, .latency, .errors].contains(self) }
    /// Said when there is nothing to draw.
    var empty: String { isHTTP ? "No requests" : "Nothing measured" }
}

/// One block of Health as it is saved. What this app does not know of it is kept as it is.
struct HealthBlock: Identifiable, Hashable, Sendable {
    static let lines = "logs", asked = "http_logs", usage = "usage"
    /// What can be added, in the order of the menu; the first are charts.
    static let kinds = HealthMetric.allCases.map(\.rawValue) + [usage, lines, asked]

    var raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }
    init(_ kind: String, id: String? = nil) { raw = ["id": .string(id ?? kind), "kind": .string(kind), "title": .string(Self.name(kind))] }

    private func text(_ key: String) -> String { raw[key]?.string ?? "" }
    private mutating func put(_ key: String, _ value: String) { raw[key] = value.isEmpty ? nil : .string(value) }

    var id: String { text("id") }
    var kind: String { get { text("kind") } set { raw["kind"] = .string(newValue) } }
    var title: String { get { text("title") } set { raw["title"] = .string(newValue) } }
    var description: String { get { text("description") } set { put("description", newValue) } }
    var query: String { get { text("query") } set { put("query", newValue) } }
    /// Of requests, only some: "5xx".
    var status: String { get { text("status") } set { put("status", newValue) } }
    var wide: Bool { get { raw["wide"] == .bool(true) } set { raw["wide"] = newValue ? .bool(true) : nil } }
    var errorsOnly: Bool { get { raw["errorsOnly"] == .bool(true) } set { raw["errorsOnly"] = newValue ? .bool(true) : nil } }
    /// The services it is about; none is all of them.
    var services: [String] {
        get { if case .array(let all)? = raw["services"] { all.compactMap(\.string) } else { [] } }
        set { raw["services"] = newValue.isEmpty ? nil : .array(newValue.map(JSONValue.string)) }
    }

    var metric: HealthMetric? { HealthMetric(rawValue: kind) }

    /// What a block of lines looks for in the logs.
    var search: String { [errorsOnly ? "@level:error" : "", query].filter { !$0.isEmpty }.joined(separator: " ") }

    // MARK: Names

    /// What a block is called when nobody gave it a name.
    static func name(_ kind: String, errorsOnly: Bool = false) -> String {
        switch kind {
        case usage: "Usage"
        case lines: errorsOnly ? "Errors" : "Logs"
        case asked: "Latest requests"
        default: HealthMetric(rawValue: kind)?.name ?? kind
        }
    }

    /// The same in a menu, where every word has a capital.
    static func inMenu(_ name: String) -> String { name.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }

    /// The names blocks were saved with before they had the ones they have now.
    private static let old: [String: [String]] = [
        "usage": ["Resource Usage"], "cpu": ["CPU Usage"], "memory": ["Memory Usage"], "egress": ["Network Egress"], "ingress": ["Network Ingress"],
        "disk": ["Disk Usage"], "requests": ["HTTP Requests"], "errors": ["HTTP 5xx Rate"], "latency": ["HTTP Latency"],
        "logs": ["Logs", "Error Logs", "Errors"], "http_logs": ["HTTP Logs"],
    ]

    var usual: String { Self.name(kind, errorsOnly: errorsOnly) }
    /// Whether a person gave the block its name.
    var isNamed: Bool { !title.isEmpty && title != usual && Self.old[kind]?.contains(title) != true }
    var shownTitle: String { isNamed ? title : usual }

    // MARK: What stands there by itself

    private static let withDomains = ["requests", "latency", "cpu", "memory"], without = ["cpu", "memory"]
    /// What "Start with a Simple Dashboard" once saved in one press, before Health drew itself.
    private static let simple = ["usage", "logs", "cpu", "memory", "egress", "disk", "requests", "latency"]

    /// The charts Health draws by itself: how it is used and what it uses. Without a domain nobody
    /// asks it anything.
    static func standard(domains: Bool) -> [HealthBlock] { (domains ? withDomains : without).map { HealthBlock($0) } }

    /// Whether nobody arranged anything, or put everything back.
    static func drawsItself(_ blocks: [HealthBlock]) -> Bool {
        let untouched = blocks.allSatisfy { !$0.isNamed && $0.description.isEmpty && $0.services.isEmpty && !$0.wide && $0.query.isEmpty && $0.status.isEmpty }
        return untouched && [[], withDomains, without, simple].contains(blocks.map(\.kind))
    }
}

extension [HealthBlock] {
    /// With one of them at another place.
    func moved(_ id: String, to place: Int) -> [HealthBlock] {
        guard let block = first(where: { $0.id == id }) else { return self }
        var rest = filter { $0.id != id }
        rest.insert(block, at: Swift.min(Swift.max(0, place), rest.count))
        return rest
    }

    /// A block to add: named for what it shows, with an id none of the others has.
    func fresh(_ kind: String) -> HealthBlock {
        var n = count + 1
        while contains(where: { $0.id == "\(kind)-\(n)" }) { n += 1 }
        return HealthBlock(kind, id: "\(kind)-\(n)")
    }
}
