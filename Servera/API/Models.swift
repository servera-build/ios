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
}

struct CanvasService: Decodable, Sendable, Identifiable {
    let service: Service
    let config: ServiceConfig?
    let deployment: Deployment?
    /// A newer deployment on its way, while one runs.
    let next: Deployment?
    let domains: [DomainSummary]?
    let idle: Bool?
    let asleep: Bool?
    var id: UUID { service.id }
}

struct Service: Decodable, Sendable, Hashable {
    let id: UUID
    let name: String
    let kind: String
    let template: String?
    let icon: String?
    let canvasX: Double?
    let canvasY: Double?
}

struct ServiceConfig: Decodable, Sendable {
    struct Source: Decodable, Sendable {
        let type: String?
        let repo: String?
        let image: String?
    }
    struct Deploy: Decodable, Sendable {
        let cronSchedule: String?
    }
    let source: Source?
    let deploy: Deploy?
}

struct DomainSummary: Decodable, Sendable {
    let hostname: String
}

struct Deployment: Decodable, Sendable, Hashable {
    let id: UUID
    let status: DeploymentStatus
    let statusDetail: String?
    let createdAt: Date
}

enum DeploymentStatus: String, Decodable, Sendable {
    case waiting, queued, building, deploying, active, failed, crashed, removed, cancelled, skipped
    case unknown

    init(from decoder: Decoder) throws {
        self = DeploymentStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}
