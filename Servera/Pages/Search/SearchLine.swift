import Foundation

/// A line of Search: a thing, a place, a setting or something to do, all of one kind so that one list
/// holds them.
struct SearchLine: Identifiable, Findable {
    let id: String
    var name: String
    var words = ""
    var place: String?
    var within = ""
    var of: [String] = []
    var kind: String?
    var part = false
    var far = false
    var near = 0.0

    var icon: SearchIcon
    /// Where it leads, or what it does.
    var leads: Lead
    var danger = false
    /// It is what is chosen now.
    var on = false

    enum Lead: Equatable {
        case to(Place)
        /// Out of the app.
        case out(URL)
        case does(SearchDeed)
    }

    /// The place it leads to.
    var target: Place? { if case .to(let place) = leads { place } else { nil } }
}

enum SearchIcon {
    case icon(Icons)
    /// A project's or a workspace's own picture.
    case logo(String)
    case service(ServicePreview)
}

enum SearchDeed: Equatable {
    case service(SearchService, ServiceAction)
    /// Deploys what waits in these services.
    case deploy([UUID])
    case appearance(String)
    case workspace(UUID)
    case installation(UUID)
    case review, add, arrange, everything, newEnvironment, sync, newWorkspace, addServer, shortcuts, deleted, connect, signOut, again
}

/// A service somewhere in the installation.
struct SearchService: Equatable, Sendable {
    let project: UUID
    let service: UUID
    /// Nothing for the environment the project opens on.
    var environment: UUID?
}

/// What Search knows when it makes its lines.
struct SearchWorld {
    struct Doing: Equatable {
        let action: ServiceAction
        let label: String
    }

    let installation: Installation
    var admin = false
    /// In the workspace in view.
    var role: String?
    /// The person signs in with a second step.
    var twoStep = false
    var projects: [ProjectSummary] = []
    var servers: [(id: UUID, name: String)] = []
    /// One of the servers builds for the others.
    var buildServer = false
    /// An extension adds some for the open project.
    var addsBuildServers = false
    var workspaces: [Session.Workspace] = []
    var workspace: UUID?
    /// The other installations this device knows.
    var installations: [(id: UUID, name: String)] = []
    /// The panes of Settings this person may open.
    var panes: [SettingsPane] = []
    var appearance = "automatic"
    var visits: [SearchVisit] = []
    /// A window has keys and a menu bar.
    var mac = false

    /// Where the window is; its environment is named only when it is not the one the project opens on.
    var at = Place()
    /// The open project, as its map has it.
    var environments: [ProjEnvironment] = []
    var services: [CanvasService] = []
    /// What can be done now to a service; nothing while its project was not read.
    var doings: (SearchService) -> [Doing]? = { _ in nil }

    /// The map is in view, with its cards to arrange.
    var map: Bool { at.distance == 1 && at.projectPlace == .services && at.page == nil }
}
