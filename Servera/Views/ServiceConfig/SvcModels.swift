import Foundation

// What a service's Settings tab and the change bars read from the API, named as the
// OpenAPI document names it. Anything not always present is optional.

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

// MARK: Scale, image and source

struct SvcRegistries: Decodable, Sendable {
    struct Credential: Decodable, Sendable { let registry: String; let username: String }
    let registries: [Credential]?
}
