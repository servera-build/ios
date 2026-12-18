import Foundation

// What Settings reads from the API, as the OpenAPI document names it (docs/api/openapi.json):
// optionals for anything not always present.

/// A failed check in the words a person can act on (ChannelProblem).
struct SetProblem: Decodable, Sendable, Equatable {
    let summary: String
    let fix: String?
}

// MARK: - Workspace

/// A project as the list gives it, for what Settings asks of projects: their workspace, name, logo.
struct SetProject: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let workspaceId: UUID?
    let name: String
    let logo: String?
    let preview: [ServicePreview]?
}

struct SetMembers: Decodable, Sendable {
    let members: [SetMember]
    let invites: [SetInvite]?
}

struct SetMember: Decodable, Sendable, Identifiable, Equatable {
    let userId: UUID
    let name: String
    let email: String
    let role: String
    let joinedAt: Date
    let disabled: Bool?
    let managed: Bool?
    var id: UUID { userId }
}

struct SetInvite: Decodable, Sendable, Identifiable, Equatable {
    let id: UUID
    let email: String
    let role: String
    let createdAt: Date
    let expiresAt: Date
    let invitedBy: String?
}

struct SetCreatedInvite: Decodable, Sendable {
    let invite: SetInvite
    let token: String
    let emailed: Bool
    let emailError: String?
}

struct SetRegistries: Decodable, Sendable {
    let registries: [SetRegistry]
}

struct SetRegistry: Decodable, Sendable, Identifiable, Equatable {
    let id: UUID
    let registry: String
    let username: String
    let usedBy: Int
}

struct SetSavedRegistry: Decodable, Sendable {
    let registry: SetRegistry?
    let error: String?
    let problem: SetProblem?
}

struct SetAuditPage: Decodable, Sendable {
    let entries: [SetAuditEntry]
    let actors: [SetAuditActor]?
    let next: String?
}

struct SetAuditActor: Decodable, Sendable, Hashable {
    let id: UUID?
    let kind: String
    let name: String?
    let email: String?
}

struct SetAuditEntry: Decodable, Sendable, Identifiable {
    let id: UUID
    let at: Date
    let actor: SetAuditActor
    let action: String
    let targetKind: String
    let targetName: String?
    let project: String?
    let data: JSONValue?
}

// MARK: - Installation

struct SetBackupOverview: Decodable, Sendable {
    let configured: Bool
    let lastOffsite: Date?
    let waiting: Int
    let failed: Int
    let databases: Int
    let volumes: Int
    let buckets: Int
    let kitSavedAt: Date?
}

struct SetBackupTargetState: Decodable, Sendable {
    let configured: Bool
    let target: SetBackupTarget?
}

struct SetControlPlaneBackup: Decodable, Sendable, Identifiable {
    let location: String
    let createdAt: Date
    let sizeBytes: Int64
    let offsite: String
    let error: String?
    var id: String { location }
}

struct SetSignInSettings: Decodable, Sendable {
    struct Policy: Decodable, Sendable { let providersOnly: Bool }
    let providers: [SetSignInProvider]
    let policy: Policy
    let redirectUri: String
    /// What a SAML identity provider knows Servera by, and where it posts the assertion back.
    let samlEntityId: String
    let samlAcsUrl: String
}

struct SetSignInProvider: Decodable, Sendable, Identifiable {
    /// A group, as the provider sends it, that gives a workspace with a role (GroupMapping).
    struct Mapping: Codable, Sendable, Hashable {
        let group: String
        let workspaceId: UUID
        let role: String
    }
    let id: UUID
    let kind: String
    let name: String
    let issuer: String?
    let clientId: String?
    let hasSecret: Bool
    let samlMetadataUrl: String?
    let hasSamlMetadata: Bool
    let allowedDomains: [String]
    let trustEmail: Bool
    let joinWorkspaceId: UUID?
    let joinRole: String
    let groupsClaim: String
    let groupMappings: [Mapping]
    let requireGroup: Bool
    let scim: Bool
}

struct SetGitHubStatus: Decodable, Sendable {
    struct App: Decodable, Sendable {
        let name: String
        let owner: String
        let htmlUrl: String
        let permissionsUrl: String
        let advancedUrl: String
        let `public`: Bool?
    }
    struct Installation: Decodable, Sendable, Identifiable {
        let id: Int64
        let account: String
        let accountType: String
        let repositorySelection: String
        let htmlUrl: String
        let missingPermissions: [String]?
        let approved: Bool
    }
    struct Workspace: Decodable, Sendable, Identifiable {
        let id: UUID
        let name: String
        let accounts: [String]
    }
    let configured: Bool
    let webhooks: Bool
    let publicUrl: String
    let staticToken: Bool?
    let error: String?
    let app: App?
    let installations: [Installation]?
    let workspaces: [Workspace]?
}

struct SetGitConnection: Decodable, Sendable, Identifiable {
    let id: UUID
    let kind: String
    let flavor: String?
    let name: String
    let account: String
    let baseUrl: String
    let insecure: Bool
    let hookError: String?
}

struct SetCloudflare: Decodable, Sendable {
    let connected: Bool
    let zones: [String]
    let domains: [SetCloudflareDomain]?
    let error: String?
}

struct SetCloudflareDomain: Decodable, Sendable, Identifiable {
    let hostname: String
    let zone: String
    let dnsState: String
    let setUpByServera: Bool
    let projectId: UUID
    let projectName: String
    let environmentId: UUID
    let environmentName: String
    let serviceId: UUID
    let serviceName: String
    let serviceKind: String
    let serviceTemplate: String
    let serviceIcon: String
    let sourceType: String
    let repo: String?
    var id: String { "\(hostname)-\(environmentId)" }
    var live: Bool { dnsState == "live" || dnsState == "ready" || dnsState == "proxied" }
}

struct SetNotifications: Decodable, Sendable {
    let channels: [SetChannel]
    let activeAlerts: [SetAlert]
    let events: [String]
    let platformEvents: [String]
    let smtp: SetSMTP
}

struct SetChannel: Decodable, Sendable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let kind: String
    let target: String
    let events: [String]
    let enabled: Bool
    let lastDeliveryAt: Date?
    let lastError: String
    let lastProblem: SetProblem?
    let chatId: String?
    let chatName: String?
}

struct SetAlert: Decodable, Sendable, Identifiable {
    let key: String
    let message: String
    let since: Date
    var id: String { key }
}

struct SetSMTP: Decodable, Sendable, Equatable {
    let configured: Bool
    let host: String?
    let port: Int?
    let username: String?
    let from: String?
    let tls: String?
}

struct SetCreatedChannel: Decodable, Sendable {
    let channel: SetChannel
    let secret: String?
}

struct SetCheckResult: Decodable, Sendable {
    let error: String
    let problem: SetProblem?
}

struct SetTelegramLookup: Decodable, Sendable {
    struct Bot: Decodable, Sendable { let name: String; let username: String }
    struct Chat: Decodable, Sendable, Identifiable, Hashable { let id: String; let title: String; let type: String }
    let bot: Bot?
    let chats: [Chat]
    let listUnavailable: Bool?
    let problem: SetProblem?
}

struct SetRelease: Decodable, Sendable, Identifiable {
    let version: String
    let notes: String
    let publishedAt: Date
    let url: String
    var id: String { version }
}

struct SetVersion: Decodable, Sendable {
    struct Notice: Decodable, Sendable { let dismissed: String?; let seen: String? }
    let current: String
    let updateAvailable: Bool
    let checkEnabled: Bool
    let checkError: String?
    let checkedAt: Date?
    let command: String?
    let installed: SetRelease?
    let latest: SetRelease?
    let behind: [SetRelease]
    let mustUpdate: Bool
    let notice: Notice?
    let upgradedAt: Date?
}

struct SetUpgrade: Decodable, Sendable {
    struct Status: Decodable, Sendable {
        let state: String
        let version: String
        let from: String
        let step: String
        let detail: String
        let log: String
        let startedAt: String
        let updatedAt: String
    }
    struct Plan: Decodable, Sendable {
        let phase: String
        let version: String
        let from: String?
        let detail: String?
        let startedAt: Date?
        let finishedAt: Date?
    }
    struct Node: Decodable, Sendable, Identifiable {
        let name: String
        let version: String
        let online: Bool
        let controlPlane: Bool
        var id: String { name }
    }
    struct Outcome: Decodable, Sendable { let node: String; let ok: Bool; let detail: String? }
    let available: Bool
    let reason: String?
    let stale: Bool
    let runningDeploys: Int
    let nodes: [Node]
    let nodesRunning: Bool
    let nodesCurrent: String?
    let nodesDone: [Outcome]
    let plan: Plan?
    let status: Status?
}

// MARK: - Your account

struct SetDevice: Decodable, Sendable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let model: String
    let createdAt: Date
    let lastUsedAt: Date?
    let notifications: Bool?

    /// A Mac's app pairs with the Mac's model, e.g. MacBook Pro or Mac mini (DevicesCard.tsx, isMac).
    var isMac: Bool { model.hasPrefix("Mac") || model.hasPrefix("iMac") }
}

/// A code that pairs one app for two minutes: drawn as a QR code for an iPhone, opened as a link on a Mac.
struct SetDevicePairing: Decodable, Sendable, Identifiable {
    let link: String
    let expiresAt: Date
    var id: String { link }
}

// MARK: - Your account's security (ADR 0034, ADR 0079)

struct SetAccountSecurity: Decodable, Sendable {
    let twoStep: Bool
    let enabledAt: Date?
    let recoveryCodesLeft: Int
    let sessions: [SetAccountSession]
    let providers: [SetAccountProvider]
}

/// A browser signed in to the installation.
struct SetAccountSession: Decodable, Sendable, Identifiable, Equatable {
    let id: String
    let userAgent: String
    let ip: String
    let createdAt: Date
    let lastSeenAt: Date
    let current: Bool
}

/// One of the installation's identity providers, and whether this account is connected to it.
struct SetAccountProvider: Decodable, Sendable, Identifiable {
    let id: String
    let kind: String
    let name: String
    let connected: Bool
}

/// What an authenticator app is set up with: the otpauth address its QR code holds, and the key.
struct SetTwoStepSetup: Decodable, Sendable {
    let account: String
    let secret: String
    let uri: String
}

struct SetRecoveryCodes: Decodable, Sendable {
    let recoveryCodes: [String]
}

struct SetToken: Decodable, Sendable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let prefix: String
    let role: String?
    let projects: [UUID]?
    let createdAt: Date
    let lastUsedAt: Date?
    let expiresAt: Date?

    /// `servera login` makes one per sign-in, named "CLI on <host>": a machine, not a token made on
    /// purpose.
    var loginHost: String? {
        name.hasPrefix("CLI on ") && role == nil && projects == nil ? String(name.dropFirst(7)) : nil
    }
}

struct SetCreatedToken: Decodable, Sendable {
    let id: UUID
    let token: String
}

/// The roles of a workspace, with what each may do (MembersSection.tsx, ROLES).
enum SetRole {
    static let all: [(role: String, label: String, hint: String)] = [
        ("viewer", "Viewer", "Sees projects, logs and metrics, not variables; changes nothing."),
        ("member", "Member", "Deploys, and changes services, variables and domains."),
        ("admin", "Admin", "Also invites people and changes project settings."),
        ("owner", "Owner", "Everything, including deleting projects and the workspace."),
    ]

    static func label(_ role: String) -> String { all.first { $0.role == role }?.label ?? role }
}
