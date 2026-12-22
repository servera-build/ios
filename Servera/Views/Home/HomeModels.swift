import Foundation

// What the Projects tab's top, the new-project flow and the imports read from the API, named as the
// OpenAPI document names them. Only the fields the screens show; anything not always present is
// optional.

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

/// The address the installation is reached at, as the dashboard's own origin: no trailing slash. For
/// this Mac's own the one whose links to the apps work in a browser too.
func homeOrigin(_ installation: Installation) -> String {
    var text = installation.dashboardURL.absoluteString
    while text.hasSuffix("/") { text.removeLast() }
    return text
}
