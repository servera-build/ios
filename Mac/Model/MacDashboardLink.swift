import Foundation

/// A dashboard address handed to the Mac app (pasted with File → Open Link…, dropped on a window,
/// or opened with the app): the place it names on an installation this Mac is paired with, as the
/// dashboard's router reads it (router.tsx).
///
/// - `/` and `/projects`: the projects
/// - `/projects/:id?env&service&tab&deployment&section`: a project, its service, tab, deployment
/// - `/projects/:id/settings?env&section`, `/projects/:id/logs?env`, `/projects/:id/observability?env`
/// - `/nodes`, `/nodes/:id`, `/agents`, `/settings#pane`
struct MacDashboardLink: Equatable {
    enum Place: Equatable {
        case projects
        case project(Destination, section: MacProjectSection, settings: ProjSettingsSection?)
        case servers
        case node(UUID)
        case agents
        case settings(SetPane?)
    }

    let installationID: UUID
    let place: Place
    /// A section of the service's Settings (`section` with a `service`).
    var serviceSection: String?
    /// The project Logs' search (`/projects/:id/logs?q=`).
    var logsQuery: String?

    /// The link's place, when it is a dashboard address of one of these installations.
    init?(_ url: URL, installations: [Installation]) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host()?.lowercased(),
              let installation = installations.first(where: { installation in
                  // This Mac's own has three: the API's, the one its dashboard opens at, and its public one.
                  [installation.server, installation.dashboardURL, installation.local?.publicURL].compactMap { $0 }.contains { address in
                      address.host()?.lowercased() == host
                          && (address.port ?? Self.defaultPort(address.scheme)) == (url.port ?? Self.defaultPort(scheme))
                  }
              })
        else { return nil }
        installationID = installation.id
        let parts = url.path().split(separator: "/").map(String.init)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        func id(_ name: String) -> UUID? { value(name).flatMap(UUID.init(uuidString:)) }

        switch parts.first {
        case nil:
            place = .projects
        case "projects":
            guard parts.count > 1, let project = UUID(uuidString: parts[1]) else { place = .projects; return }
            var destination = Destination(installationID: installation.id, projectID: project, environmentID: id("env"))
            var section = MacProjectSection.architecture
            var settings: ProjSettingsSection?
            switch parts.count > 2 ? parts[2] : nil {
            case "settings":
                section = .settings
                settings = value("section").flatMap(ProjSettingsSection.init(rawValue:))
            case "logs":
                section = .logs
                logsQuery = value("q")
            case "observability": section = .observability
            default:
                destination.serviceID = id("service")
                destination.tab = value("tab").flatMap { PanelTab(slug: $0) }
                destination.deploymentID = id("deployment")
                if destination.deploymentID != nil, destination.tab == nil { destination.tab = .deployments }
                if destination.serviceID != nil, let section = value("section") {
                    serviceSection = section
                    if destination.tab == nil { destination.tab = .settings }
                }
            }
            place = .project(destination, section: section, settings: settings)
        case "nodes":
            if parts.count > 1, let node = UUID(uuidString: parts[1]) { place = .node(node) } else { place = .servers }
        case "agents":
            place = .agents
        case "settings":
            place = .settings(url.fragment().flatMap(SetPane.init(rawValue:)))
        default:
            return nil
        }
    }

    private static func defaultPort(_ scheme: String?) -> Int { scheme?.lowercased() == "https" ? 443 : 80 }
}
