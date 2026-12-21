import Foundation

// The parts of Servera's API types the app shows, named as the OpenAPI document names them.

struct PairRequest: Encodable, Sendable {
    let code: String
    let name: String
    let model: String
}

struct PairResponse: Decodable, Sendable {
    let token: String
    let deviceId: UUID
    let installationId: UUID
    let version: String
}

struct Me: Decodable, Sendable {
    struct User: Decodable, Sendable {
        let name: String
        let email: String
    }
    let user: User
}

extension Installation {
    /// It answers on this Mac only (ADR 0099): another device would not find it.
    var isPrivate: Bool { local != nil }
}

struct EnvironmentSummary: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let services: Int
    let running: Int
    let failing: Int
    let deploying: Int
}

struct ProjectSummary: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let workspaceId: UUID?
    let name: String
    let description: String?
    /// The address of the project's logo on its installation (/api/v1/projects/…/logo?v=…).
    let logo: String?
    var favorite: Bool?
    let updatedAt: Date?
    let services: Int
    let running: Int
    let failing: Int
    let deploying: Int
    let environments: [EnvironmentSummary]?
    let preview: [ServicePreview]?

    /// When something last happened in the project: its newest deployment, or its own last change.
    var lastActivity: Date {
        let deployed = (preview ?? []).compactMap(\.at).max() ?? .distantPast
        return max(deployed, updatedAt ?? .distantPast)
    }
}

/// A service as a project card shows it: what it is and its latest deployment's state.
struct ServicePreview: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let kind: String
    let template: String
    let icon: String
    let sourceType: String
    let repo: String?
    let status: String?
    let at: Date?
}

struct Canvas: Decodable, Sendable {
    let services: [CanvasService]
    let connections: [Connection]?
}

struct CanvasService: Decodable, Sendable, Identifiable {
    let service: Service
    let config: ServiceConfig?
    let deployment: Deployment?
    /// A newer deployment on its way, while one runs.
    let next: Deployment?
    let domains: [DomainSummary]?
    let volumes: [VolumeSummary]?
    let replicas: [Replica]?
    let cpuPercent: Double?
    let memoryMB: Double?
    let idle: Bool?
    let asleep: Bool?
    /// What waits for a deploy: settings or variables edited since the live deployment.
    let settingsChanged: Bool?
    let variablesChanged: Bool?
    let changes: Int?
    /// What works but needs a person (a domain not pointing here, a reference that resolves to nothing).
    let attention: [ProjAttention]?
    var id: UUID { service.id }
}

struct Service: Decodable, Sendable, Hashable {
    let id: UUID
    let name: String
    let slug: String?
    let kind: String
    let template: String?
    let icon: String?
    /// The database this one follows as a standby, when it is one.
    let standbyOf: UUID?
    let canvasX: Double?
    let canvasY: Double?
}

struct ServiceConfig: Decodable, Sendable {
    struct Source: Decodable, Sendable {
        let type: String?
        let repo: String?
        let image: String?
        let branch: String?
        let runtime: String?
    }
    struct Deploy: Decodable, Sendable {
        struct Resources: Decodable, Sendable {
            let memoryMB: Double?
            let cpus: Double?
        }
        let cronSchedule: String?
        let resources: Resources?
        /// Set when a function scales with its requests (serverless): its instances come and go.
        let scale: JSONValue?
    }
    struct Networking: Decodable, Sendable {
        let port: Int?
        let aliases: [String]?
    }
    let source: Source?
    let deploy: Deploy?
    let networking: Networking?
}

struct DomainSummary: Decodable, Sendable, Identifiable {
    struct DNS: Decodable, Sendable {
        let state: String?
        /// Where the name points when it is not here ("elsewhere").
        let provider: String?
    }
    let id: UUID?
    let hostname: String
    /// generated or custom.
    let kind: String?
    let dns: DNS?
    /// Its name on the computer a private installation runs on (ADR 0099), until it is published.
    let localHostname: String?
    var identity: String { hostname }
    var openable: Bool { !hostname.hasPrefix("*.") }
    /// The name it opens under now.
    var shown: String { localHostname ?? hostname }
    func url(_ installation: Installation) -> URL? { installation.url(hostname, localHostname: localHostname) }
    func address(_ installation: Installation) -> String { installation.address(hostname, localHostname: localHostname) }
    /// Whether requests to it reach the service: its DNS points here, or it is a local address.
    var serves: Bool { ["live", "local", "proxied"].contains(dns?.state ?? "") }
}

extension [DomainSummary] {
    /// In the order to show them, as the dashboard does: custom domains that work, then generated
    /// ones that work, then custom domains still waiting for their DNS, then the rest; the order
    /// they were added otherwise.
    var ordered: [DomainSummary] {
        func rank(_ d: DomainSummary) -> Int { (d.kind == "custom" ? 0 : 1) + (d.serves ? 0 : 2) }
        return enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// The service's address on its card and in its panel: the first in show order that is not a wildcard.
    var primary: DomainSummary? { ordered.first(where: \.openable) }
}

/// A service's volume as the canvas has it: shown in a strip under its card, opened in its own sheet.
struct VolumeSummary: Decodable, Sendable {
    let id: UUID?
    let name: String?
    let mountPath: String?
    let nodeId: UUID?
    let usedBytes: Int64?
    let createdAt: Date?

    /// The whole volume, for its sheet, once the canvas gave all of it.
    var volume: SvcVolume? {
        guard let id, let name, let mountPath, let createdAt else { return nil }
        return SvcVolume(id: id, name: name, mountPath: mountPath, nodeId: nodeId, usedBytes: usedBytes, createdAt: createdAt)
    }
}

struct Replica: Decodable, Sendable {
    let name: String?
    let state: String?
    let restarts: Int?
    let oomKilled: Bool?
    let node: String?
    // What the Mac's Replicas section shows (OverviewTab.tsx). The start time stays text, so a
    // format the date parser does not know cannot fail the canvas.
    let detail: String?
    let cpuPercent: Double?
    let memoryBytes: Double?
    let startedAt: String?
}

struct Deployment: Decodable, Sendable, Hashable, Identifiable {
    struct Source: Decodable, Sendable, Hashable {
        let repo: String?
        let branch: String?
        let commit: String?
        let message: String?
        let authorName: String?
        let authorLogin: String?
        let image: String?
    }
    let id: UUID
    let status: DeploymentStatus
    let statusDetail: String?
    let trigger: String?
    let source: Source?
    let image: String?
    let nodeId: UUID?
    /// The server of each replica, by index, when they are spread (ADR 0031); else `nodeId`.
    let replicaNodes: [UUID]?
    let changeMessage: String?
    /// The configuration it was deployed with: the deployment sheet's Configuration.
    let config: JSONValue?
    let createdAt: Date
    let updatedAt: Date?
    let buildStartedAt: Date?
    let buildFinishedAt: Date?
    let startedAt: Date?
    let finishedAt: Date?
    let liveAt: Date?

    var inProgress: Bool { [.waiting, .moving, .queued, .building, .deploying].contains(status) }

    /// What it deployed, as its title: the commit's first line, the commit, or the image.
    var title: String {
        if let line = source?.message?.split(separator: "\n").first, !line.isEmpty { return String(line) }
        if let sha = shortSHA { return "Commit \(sha)" }
        return source?.image ?? image ?? source?.repo ?? "Deployment"
    }

    var shortSHA: String? { source?.commit.map { String($0.prefix(7)) } }
}

enum DeploymentStatus: String, Decodable, Sendable {
    case waiting, moving, queued, building, deploying, active, failed, crashed, removed, cancelled, skipped
    case unknown

    init(from decoder: Decoder) throws {
        self = DeploymentStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}
