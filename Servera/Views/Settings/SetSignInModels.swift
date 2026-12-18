import Foundation

/// An identity provider as it is saved (SaveSignInProviderRequest, UpdateSignInProviderRequest):
/// what SignInSection.tsx's ProviderForm sends. What does not apply to the kind stays out; an empty
/// client secret on a change keeps the stored one.
struct SetSaveSignInProvider: Encodable, Sendable {
    let kind: String
    let name: String
    var issuer: String?
    var clientId: String?
    var clientSecret: String?
    let allowedDomains: [String]
    let trustEmail: Bool
    var joinWorkspaceId: UUID?
    let joinRole: String
    var samlMetadataUrl: String?
    var samlMetadata: String?
    var groupsClaim: String?
    let groupMappings: [SetSignInProvider.Mapping]
    let requireGroup: Bool
}

/// Whether passwords stay for everyone or only the installation's administrators (SignInPolicy).
struct SetSignInPolicy: Codable, Sendable {
    let providersOnly: Bool
}

/// A provider's SCIM token and the base URL to give it (ScimTokenResponse): shown once.
struct SetScimToken: Decodable, Sendable, Identifiable {
    let token: String
    let url: String
    var id: String { token }
}
