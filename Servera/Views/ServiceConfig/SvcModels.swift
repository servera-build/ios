import Foundation

// What a service's Settings tab and the change bars read from the API, named as the
// OpenAPI document names it. Anything not always present is optional.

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
