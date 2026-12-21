import Foundation

// What the Projects tab's top, the new-project flow and the imports read from the API, named as the
// OpenAPI document names them. Only the fields the screens show; anything not always present is
// optional.

/// A project as GET /projects lists it, with the workspace it belongs to: the list the app keeps
/// is the shared ProjectSummary, and the workspace decides which of them the Projects tab shows.
struct HomeProjectRow: Decodable, Sendable {
    let summary: ProjectSummary
    let workspaceId: UUID?
    let createdAt: Date?

    private enum CodingKeys: String, CodingKey { case workspaceId, createdAt }

    init(from decoder: Decoder) throws {
        summary = try ProjectSummary(from: decoder)
        let keyed = try decoder.container(keyedBy: CodingKeys.self)
        workspaceId = try keyed.decodeIfPresent(UUID.self, forKey: .workspaceId)
        createdAt = try? keyed.decodeIfPresent(Date.self, forKey: .createdAt)
    }
}

/// A server as GET /nodes lists it to anyone: enough for the status in the bar.
struct HomeNodeGlance: Decodable, Sendable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let online: Bool?
    let status: String?
}

/// GET /system/version: the release this installation runs, and newer ones.
struct HomeVersionInfo: Decodable, Sendable, Equatable {
    struct Release: Decodable, Sendable, Equatable {
        let version: String
        let notes: String
        let publishedAt: Date?
    }
    struct Notice: Decodable, Sendable, Equatable {
        let dismissed: String?
        let seen: String?
    }
    let current: String
    let updateAvailable: Bool
    let mustUpdate: Bool
    let behind: [Release]?
    let latest: Release?
    let installed: Release?
    let upgradedAt: Date?
    let notice: Notice?
}

/// GET /setup/checklist: what an administrator has left to set up.
struct HomeChecklist: Decodable, Sendable, Equatable {
    struct Item: Decodable, Sendable, Equatable {
        let id: String
        let done: Bool
    }
    let dismissed: Bool
    let items: [Item]
    let offsiteNotice: Bool
}

/// POST /projects's answer: the project and its first environment.
struct HomeCreatedProject: Decodable, Sendable {
    struct Ref: Decodable, Sendable { let id: UUID }
    let project: Ref
    let environment: Ref
}

/// Where a creation leaves the person: the new project, the environment, and the service picked.
struct HomeCreated: Equatable, Sendable {
    let projectID: UUID
    var environmentID: UUID?
    var serviceID: UUID?
    /// A line to say once the project opens (an import's warnings, a fill that failed).
    var note: String?
    var failed = false
}

/// A repository the workspace's Git accounts can deploy (GET /git/repos).
struct HomeGitRepo: Decodable, Sendable, Identifiable {
    let fullName: String
    let `private`: Bool
    let defaultBranch: String?
    let cloneUrl: String?
    let pushedAt: Date?
    let provider: String?
    let connection: String?

    /// What a picked repository becomes in a service's source: GitHub's owner/name, or the address.
    var source: String { provider != nil && provider != "github" && cloneUrl != nil ? cloneUrl! : fullName }
    var id: String { source }
}

/// A database the installation runs (GET /templates).
struct HomeTemplate: Decodable, Sendable, Identifiable {
    let key: String
    let name: String
    let icon: String
    let versions: [String]?
    var id: String { key }
}

/// A ready-made app with its databases (GET /stacks).
struct HomeStack: Decodable, Sendable, Identifiable {
    struct Part: Decodable, Sendable { let name: String }
    struct Mark: Decodable, Sendable { let color: String? }
    let key: String
    let name: String
    let description: String
    let category: String
    let icon: String
    let license: String
    let mark: Mark?
    let services: [Part]
    var id: String { key }
}

/// A service as POST /projects/{id}/services and the stacks answer it.
struct HomeServiceRef: Decodable, Sendable { let id: UUID }

/// POST /projects/{id}/services: a database by its template, or an app from a source.
struct HomeCreateService: Encodable, Sendable {
    struct Source: Encodable, Sendable {
        let type: String
        var repo: String?
        var branch: String?
        var image: String?
        let autoDeploy: Bool
    }
    var template: String?
    var version: String?
    var source: Source?
}

/// Counted words, as the dashboard writes them: "1 service", "3 services".
func homePlural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
    "\(n) \(n == 1 ? one : (many ?? one + "s"))"
}

/// Bytes as the dashboard writes them (lib/format.ts, bytes): "7.7 GB", "512 B".
func homeBytes(_ n: Double?) -> String {
    guard let n, n.isFinite else { return "—" }
    let units = ["B", "KB", "MB", "GB", "TB", "PB"]
    var v = n
    var i = 0
    while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
    return i == 0 ? "\(Int(v)) B" : String(format: "%.1f %@", v, units[i])
}

/// The address the installation is reached at, as the dashboard's own origin: no trailing slash. For
/// this Mac's own the one whose links to the apps work in a browser too.
func homeOrigin(_ installation: Installation) -> String {
    var text = installation.dashboardURL.absoluteString
    while text.hasSuffix("/") { text.removeLast() }
    return text
}
