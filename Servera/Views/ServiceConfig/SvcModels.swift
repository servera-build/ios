import Foundation

// What a service's Variables and Settings tabs and the change bars read from the API, named as the
// OpenAPI document names it. Anything not always present is optional.

/// One of a service's variables (GET /services/{id}/variables).
struct SvcVariable: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let key: String
    let value: String
    let sealed: Bool?

    var isSealed: Bool { sealed == true }
}

/// A service's variables, their values after references are expanded, and what Servera sets itself.
struct SvcVariables: Decodable, Sendable {
    let variables: [SvcVariable]
    let resolved: [String: String]?
    /// Names whose resolved value is not shown: sealed ones, and those that reference one (ADR 0051).
    let sealed: [String]?
    let warnings: [String]?
    let provided: [String]?
}

/// PATCH /services/{id}/variables.
struct SvcVariablesPatch: Encodable, Sendable {
    var set: [String: String]?
    var remove: [String]?
    var seal: [String]?
}

/// GET /projects/{id}/references: every variable a value in the environment can reference.
struct SvcReferences: Decodable, Sendable {
    struct Scope: Decodable, Sendable, Identifiable {
        let id: UUID
        let name: String
        let slug: String
        let kind: String
        let template: String?
        let icon: String?
        let sourceType: String?
        let repo: String?
        let own: [String]
        let provided: [String]
    }
    let shared: [String]
    let services: [Scope]
}

/// A variable added, edited or removed since the running deployment.
struct SvcVariableChange: Decodable, Sendable, Hashable {
    let key: String
    let change: String
    let by: String?
    let at: Date?
}

/// A setting changed since the running deployment: its path, and what it was and is now.
struct SvcSettingChange: Decodable, Sendable {
    let path: String
    let from: JSONValue?
    let to: JSONValue?
    let by: String?
    let at: Date?
}

/// GET /services/{id}/changes: what a service changed since its deployment.
struct SvcServiceChanges: Decodable, Sendable {
    let fields: [SvcSettingChange]?
    let settings: [String]?
    let variables: [SvcVariableChange]?
    let shared: [SvcVariableChange]?
    let variablesRestorable: Bool?

    var ownList: [SvcVariableChange] { variables ?? [] }
    var sharedList: [SvcVariableChange] { shared ?? [] }
    var sections: [String] { settings ?? [] }
    var fieldList: [SvcSettingChange] { fields ?? [] }
    var restorable: Bool { variablesRestorable == true }
}

/// GET /projects/{id}/changes: every service with changes waiting in the environment.
struct SvcEnvironmentChanges: Decodable, Sendable {
    struct Entry: Decodable, Sendable, Identifiable {
        struct Named: Decodable, Sendable { let id: UUID; let name: String }
        let service: Named
        let changes: SvcServiceChanges
        var id: UUID { service.id }
    }
    let services: [Entry]?
}

/// POST /projects/{id}/changes/deploy.
struct SvcDeployChangesRequest: Encodable, Sendable {
    let services: [UUID]
    var message: String?
}

struct SvcDeployChangesResponse: Decodable, Sendable {
    struct Started: Decodable, Sendable { let id: UUID }
    struct Failure: Decodable, Sendable { let name: String; let error: String }
    let deployments: [Started]?
    let failed: [Failure]?
}

/// POST /services/{id}/changes/discard: some changes by key or path, or all with an empty body.
struct SvcDiscardRequest: Encodable, Sendable {
    var keys: [String]?
    var paths: [String]?
}

/// What the canvas says waits for a deploy, per service (the fields the app's own canvas model leaves out).
struct SvcPendingCanvas: Decodable, Sendable {
    struct Node: Decodable, Sendable, Identifiable {
        struct Named: Decodable, Sendable { let id: UUID; let name: String; let kind: String }
        struct Latest: Decodable, Sendable { let id: UUID; let status: DeploymentStatus }
        let service: Named
        let deployment: Latest?
        let settingsChanged: Bool?
        let variablesChanged: Bool?
        let changes: Int?
        var id: UUID { service.id }
    }
    let services: [Node]
}

// MARK: Networking

struct SvcTCPProxy: Decodable, Sendable, Identifiable {
    let id: UUID
    let domain: String
    let publicPort: Int
    let applicationPort: Int
    let protocolName: String?
    let requireTls: Bool?

    enum CodingKeys: String, CodingKey {
        case id, domain, publicPort, applicationPort, requireTls
        case protocolName = "protocol"
    }
}

// MARK: Storage

struct SvcVolume: Decodable, Sendable, Identifiable {
    let id: UUID
    let name: String
    let mountPath: String
    let nodeId: UUID?
    let usedBytes: Int64?
    let createdAt: Date
}

struct SvcBackup: Decodable, Sendable, Identifiable {
    let id: UUID
    let kind: String
    let status: String
    let statusDetail: String?
    let trigger: String
    let sizeBytes: Int64?
    let createdAt: Date
    let offsiteStatus: String?
    let offsiteDetail: String?
}

/// GET /projects/{id}/observability: values over time, one series per volume for "disk".
struct SvcSeriesResult: Decodable, Sendable {
    struct Series: Decodable, Sendable {
        let id: UUID
        let name: String
        let values: [Double?]
    }
    let times: [Date]?
    let series: [Series]
}

// MARK: Scale, image and source

/// A server as GET /nodes lists it; an installation admin also sees its capacity.
struct SvcNode: Decodable, Sendable, Identifiable {
    struct Capacity: Decodable, Sendable {
        let cpus: Double?
        let memoryBytes: Double?
        let diskBytes: Double?
        let diskFree: Double?
    }
    let id: UUID
    let name: String
    let online: Bool?
    let schedulable: Bool?
    let meshIndex: Int?
    let capacity: Capacity?
}

struct SvcRegistries: Decodable, Sendable {
    struct Credential: Decodable, Sendable { let registry: String; let username: String }
    let registries: [Credential]?
}
