import Foundation

/// A place in the app, from the installation down to a deployment of a service:
/// `servera://open?installation=…&project=…&environment=…&service=…&tab=deployments&deployment=…`.
/// A notification carries one in its `link`, and the app opens what it names; a link from anywhere
/// else works the same way, so every place the dashboard has can be reached directly: one without a
/// name here by its address there (`at=/settings/backups`).
struct Destination: Equatable, Sendable {
    var installationID: UUID
    var projectID: UUID?
    var environmentID: UUID?
    var serviceID: UUID?
    var tab: PanelTab?
    var deploymentID: UUID?
    /// Any other place, by its address in the dashboard ("/settings/backups").
    var address: String?
    /// With the list of what needs someone open over it.
    var showsState = false

    init(installationID: UUID, projectID: UUID? = nil, environmentID: UUID? = nil, serviceID: UUID? = nil,
         tab: PanelTab? = nil, deploymentID: UUID? = nil) {
        self.installationID = installationID
        self.projectID = projectID
        self.environmentID = environmentID
        self.serviceID = serviceID
        self.tab = tab
        self.deploymentID = deploymentID
    }

    init?(_ url: URL) {
        guard url.scheme == "servera", url.host() == "open",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func id(_ name: String) -> UUID? { items.first { $0.name == name }?.value.flatMap(UUID.init(uuidString:)) }
        guard let installation = id("installation") else { return nil }
        self.init(installationID: installation, projectID: id("project"), environmentID: id("environment"),
                  serviceID: id("service"),
                  tab: items.first { $0.name == "tab" }?.value.flatMap { PanelTab(slug: $0) },
                  deploymentID: id("deployment"))
        address = items.first { $0.name == "at" }?.value
        showsState = items.contains { $0.name == "show" && $0.value == "state" }
        // A deployment shows in its service's Deployments.
        if deploymentID != nil, tab == nil { tab = .deployments }
    }

    var url: URL {
        var components = URLComponents()
        components.scheme = "servera"
        components.host = "open"
        components.queryItems = [
            URLQueryItem(name: "installation", value: installationID.uuidString),
            projectID.map { URLQueryItem(name: "project", value: $0.uuidString) },
            environmentID.map { URLQueryItem(name: "environment", value: $0.uuidString) },
            serviceID.map { URLQueryItem(name: "service", value: $0.uuidString) },
            tab.map { URLQueryItem(name: "tab", value: $0.slug) },
            deploymentID.map { URLQueryItem(name: "deployment", value: $0.uuidString) },
            address.map { URLQueryItem(name: "at", value: $0) },
            showsState ? URLQueryItem(name: "show", value: "state") : nil,
        ].compactMap { $0 }
        return components.url!
    }
}

extension PanelTab {
    /// The tab's name in a link: the dashboard's `?tab=` names.
    var slug: String { rawValue.lowercased() }

    init?(slug: String) {
        guard let tab = PanelTab.allCases.first(where: { $0.slug == slug.lowercased() }) else { return nil }
        self = tab
    }
}
