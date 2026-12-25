import Foundation

// What Add reads from the API, named as the OpenAPI document names it.

/// A database the installation runs (GET /templates).
struct AddDatabase: Decodable, Sendable, Hashable {
    let key: String
    let name: String
    var icon: String?
    var image: String?
    var license: String?
    var versions: [String]?
}

/// A ready-made app with its databases (GET /stacks).
struct AddTemplate: Decodable, Sendable, Hashable {
    let key: String
    let name: String
    var description: String
    var category: String
    var icon: String?
    var license: String?
    var website: String?
    /// It is no template of the installation but one a workspace saved.
    var saved: SavedTemplate?
}

/// A project a workspace saved to create again (GET /workspaces/{id}/templates).
struct SavedTemplate: Decodable, Sendable, Hashable, Identifiable {
    struct Service: Decodable, Sendable, Hashable { let name: String }
    /// A value it was saved without.
    struct Ask: Decodable, Sendable, Hashable, Identifiable {
        let id: String
        let key: String
        let secret: Bool
        /// The services that use it; none for a shared variable.
        let `for`: [String]

        var hint: String { `for`.isEmpty ? "For every service" : "For \(`for`.joined(separator: ", "))" }
    }
    let id: UUID
    let name: String
    let description: String
    let services: [Service]
    let asks: [Ask]

    static let category = "Your Templates"

    var parts: String { services.map(\.name).joined(separator: ", ") }
    /// What is said of it: its own words, or what is in it.
    var about: String { description.isEmpty ? parts : description }

    /// As one of the list of templates.
    var listed: AddTemplate { AddTemplate(key: id.uuidString.lowercased(), name: name, description: about, category: Self.category, saved: self) }

    /// What is sent when it is used: the server wants an answer to each, and an empty one can be set later.
    func answers(_ given: [String: String]) -> [String: String] { Dictionary(asks.map { ($0.id, given[$0.id] ?? "") }) { $1 } }
}

/// A repository the workspace's Git accounts can deploy (GET /git/repos).
struct AddRepo: Decodable, Sendable, Hashable {
    let fullName: String
    var defaultBranch: String?
    var cloneUrl: String?
    var pushedAt: Date?
    var provider: String?
    var connection: String?

    var host: AddProvider { provider.flatMap(AddProvider.init) ?? .github }
    /// What it becomes in a service's source: GitHub's owner/name, or the address.
    var source: String { host == .github ? fullName : cloneUrl ?? fullName }
}

/// A language functions are written in (GET /functions/runtimes).
struct AddRuntime: Decodable, Sendable, Hashable {
    let key: String
    let name: String
    var version: String?
    var entry: String?
}

/// Everything there is to add by name.
struct AddCatalogue: Sendable {
    var databases: [AddDatabase] = []
    var templates: [AddTemplate] = []
    var repos: [AddRepo] = []
    var runtimes: [AddRuntime] = []
}

/// The installation's GitHub App, for its administrator (GET /github).
struct AddGitHub: Decodable, Sendable {
    struct App: Decodable, Sendable { var `public`: Bool?; var advancedUrl: String? }
    struct Account: Decodable, Sendable { let account: String }
    struct Shared: Decodable, Sendable { let id: UUID; var accounts: [String]? }
    var configured: Bool?
    var app: App?
    var installations: [Account]?
    var workspaces: [Shared]?
}

/// What is in a repository (GET /git/tree); an older installation does not say its apps.
struct AddTree: Decodable, Sendable {
    struct Folder: Decodable, Sendable { let path: String; let extensions: [String]? }
    var folders: [Folder]?
    var apps: [String]?
}

/// A Compose file as the server reads it (POST /compose/preview).
struct AddComposePreview: Decodable, Sendable {
    struct Plan: Decodable, Sendable {
        struct Service: Decodable, Sendable { let name: String; var managed: Bool?; var database: String?; var notCarried: [Note]? }
        struct Note: Decodable, Sendable { let what: String; let why: String }
        struct Variable: Decodable, Sendable { let name: String; var required: Bool? }
        var services: [Service]
        var variables: [Variable]?
        var notes: [String]?

        /// What a file may ask for and Servera answers in its own way; a host's folder becomes a volume,
        /// unless it brings settings.
        private static let answered = AddPattern(#"^(?:[A-Z_]+ |container_name|label_file|healthcheck|routing labels|extra_hosts and dns|platform|sysctls and ulimits|network_mode: (?!host)|host directory (?!.* /(?:etc|usr|docker-entrypoint)))"#)

        /// Whether a person should see the plan first: a value is missing, or something would not come along.
        var needsALook: Bool {
            (variables ?? []).contains { $0.required == true } || services.contains { ($0.notCarried ?? []).contains { !Self.answered.fits("\($0.what) \($0.why)") } }
                // Of the file as a whole, only its networks have their answer here.
                || (notes ?? []).contains { !$0.hasPrefix("Networks: ") }
        }
    }
    let content: String
    let plan: Plan
}

struct AddComposeFile: Codable, Sendable, Hashable {
    var content: String?
    var url: String?
    var projectId: UUID?
}

/// One service to make (POST /projects/{id}/services).
struct AddNewService: Encodable, Sendable {
    struct Source: Encodable, Sendable {
        let type: String
        var repo: String?
        var branch: String?
        var rootDir: String?
        var image: String?
        var runtime: String?
        var request: Request?
        let autoDeploy: Bool
    }
    /// What a cron job sends that only calls a URL (ADR 0118).
    struct Request: Encodable, Sendable { let url: String; let method: String }
    var name: String
    var source: Source?
    var template: String?
    var version: String?
    var starter: String?
    /// What it runs and when come with it: one that exists without its schedule would run all the time.
    var startCommand: String?
    var cronSchedule: String?
    var canvasX: Double?
    var canvasY: Double?
}

/// Something that is read elsewhere: there, on its way, or why it is not.
struct AddReading<T: Sendable>: Sendable {
    var data: T?
    var error: String?
    /// The server did not get to answer, so the question itself may be fine.
    var unanswered = false
    var pending: Bool { data == nil && error == nil }
}
