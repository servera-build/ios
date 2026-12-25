import Foundation

// The places of Servera, the same in the dashboard and both apps (docs/design.md, "Three distances"):
// every project, one project, one service. A value names one of them, so a window, a phone, a link and
// a notification all say where they are the same way.

/// The words in the bar while no project is open.
enum HomePlace: String, CaseIterable, Codable, Sendable, Identifiable {
    case projects, servers, settings
    var id: Self { self }
    var label: String { rawValue.capitalized }
}

/// The words in the bar inside a project.
enum ProjectPlace: String, CaseIterable, Codable, Sendable, Identifiable {
    case services, logs, health, settings
    var id: Self { self }
    var label: String { rawValue.capitalized }
}

/// The words in the bar inside a service or a volume, by what it is.
enum ServicePlace: String, CaseIterable, Codable, Sendable, Identifiable {
    case overview, code, data, deployments, backups, logs, variables, settings
    var id: Self { self }
    var label: String { rawValue.capitalized }

    /// Whoever may only look has none of these (ADR 0042).
    var holdsSecrets: Bool { self == .data || self == .variables }

    /// The first one always answers "is it all right?".
    static func of(_ item: CanvasService) -> [ServicePlace] {
        of(kind: item.service.kind, code: item.config?.source?.type == "code", standby: item.service.standbyOf != nil)
    }

    /// The same, from the little the list of projects says, while the project itself is on its way.
    static func of(_ preview: ServicePreview) -> [ServicePlace] {
        of(kind: preview.kind, code: preview.sourceType == "code", standby: false)
    }

    static func of(kind: String, code: Bool, standby: Bool) -> [ServicePlace] {
        switch kind {
        case "bucket": [.overview, .settings]
        // A standby's backups are its database's (ADR 0032).
        case "database": [.overview, .data] + (standby ? [] : [.backups]) + [.logs, .settings]
        default: [.overview] + (code ? [.code] : []) + [.deployments, .logs, .variables, .settings]
        }
    }

    /// Whoever only looks has none where there is nothing but secrets, or the rows of a database.
    static func of(_ item: CanvasService, reads: Bool) -> [ServicePlace] { of(item).filter { reads || !$0.holdsSecrets } }
    static func of(_ preview: ServicePreview, reads: Bool) -> [ServicePlace] { of(preview).filter { reads || !$0.holdsSecrets } }

    /// A volume's. A database's is backed up, moved and deleted as the database, in its own places.
    static func ofVolume(database: Bool) -> [ServicePlace] { database ? [.overview] : [.overview, .backups, .settings] }

    /// By the name an address has for it, today's or an earlier version's.
    init?(address name: String) {
        let old: [String: ServicePlace] = ["bucket": .overview, "files": .overview, "database": .data, "metrics": .overview, "terminal": .overview]
        guard let place = ServicePlace(rawValue: name) ?? old[name] else { return nil }
        self = place
    }
}

/// The panes of Settings. Agents and Tokens belong to You; Administrators, Sign-In and the Activity Log to People:
/// they open from there, one step further in.
enum SettingsPane: String, CaseIterable, Codable, Sendable, Identifiable {
    case you, notifications, backups, domains, sources, extensions, people, updates, agents, administrators
    case signIn = "sign-in"
    case activity
    /// The server this Mac is (ADR 0099).
    case thisMac = "this-mac"
    var id: Self { self }

    var label: String {
        switch self {
        case .signIn: "Sign-In"
        case .activity: "Activity Log"
        case .agents: "Agents and Tokens"
        case .thisMac: "This Mac"
        default: rawValue.capitalized
        }
    }

    /// The pane it opens from, when it has no word of its own in the list.
    var parent: SettingsPane? {
        switch self {
        case .agents: .you
        case .administrators, .signIn, .activity: .people
        default: nil
        }
    }

    init?(address name: String) {
        let old: [String: SettingsPane] = ["account": .you, "audit": .activity, "cloudflare": .domains, "github": .sources, "members": .people,
                                           "registries": .sources, "signin": .signIn, "workspace": .people, "phone": .notifications, "cli": .agents, "tokens": .agents]
        guard let pane = SettingsPane(rawValue: name) ?? old[name] else { return nil }
        self = pane
    }
}

/// The panes of a project's Settings.
enum ProjectPane: String, CaseIterable, Codable, Sendable, Identifiable {
    case general, variables
    var id: Self { self }
    var label: String { rawValue.capitalized }

    init?(address name: String) {
        guard let pane = ProjectPane(rawValue: name) ?? (name == "danger" || ProjectGroup(address: name) != nil ? .general : nil) else { return nil }
        self = pane
    }
}

/// The groups of General that something leads to; each was a pane of its own once.
enum ProjectGroup: String, Sendable {
    case environments, tokens, webhooks

    init?(address name: String) {
        guard let group = ProjectGroup(rawValue: name) ?? ["previews": .environments, "access": .tokens][name] else { return nil }
        self = group
    }
}

/// A page that takes the whole window for a while: making a project, bringing one in, or what an agent asks.
enum FullPage: Hashable, Codable, Sendable {
    case newProject
    case importCompose(project: UUID?)
    case importRailway
    case question(UUID)
}

/// Where a window is.
struct Place: Hashable, Codable, Sendable {
    var home: HomePlace = .projects
    /// A server's page, inside Servers.
    var server: UUID?
    /// The pane of Settings: without one, its first, or on a phone the list of them.
    var pane: SettingsPane?
    /// The extension that is open in its pane, and the pages of it on the way from its first one: the last is
    /// in view, none is the first.
    var extensionID: UUID?
    var extensionPages: [String]?
    /// The first of them was opened by its address: the page it lies under goes before it once it says which.
    var extensionByAddress: Bool?
    /// The pages gone back from since then: two that lie under each other would lead back for ever.
    var extensionLeft: [String]?
    var page: FullPage?

    var project: UUID?
    /// The environment in view; without one, the one a project opens with.
    var environment: UUID?
    var projectPlace: ProjectPlace = .services
    var projectPane: ProjectPane?

    var service: UUID?
    /// A volume's page, instead of a service's.
    var volume: UUID?
    var servicePlace: ServicePlace = .overview
    /// A pane of the service's Settings, or a group on another of its pages or of the project's
    /// Settings, that was asked for; on a server's page the question whether Servera moves there (`moveHome`).
    var section: String?
    /// What is open in a database's Data: a table, a key, a collection, a list of its Health.
    var open: String?
    var deployment: UUID?
    /// A shell in the service, over its page.
    var terminal = false
    /// What a page of lines or charts was asked to show; it is that page's alone.
    var look: Look?

    struct Look: Hashable, Codable, Sendable {
        fileprivate var page: String?
        /// A search, the span it covers, and the line that is open.
        var q = ""
        var from: String?
        var until: String?
        var line: Int?
        /// A service's requests instead of its output: all of them ("http") or some ("5xx").
        var requests: String?
        /// The request that is open, by its key.
        var request: String?
    }

    /// The question of an agent that lies over it.
    var question: UUID? { if case .question(let id) = page { id } else { nil } }

    /// How close it is: 0 everything, 1 a project, 2 one of its services or volumes.
    var distance: Int { project == nil ? 0 : service == nil && volume == nil ? 1 : 2 }
}

extension Place {
    /// One step back: from a page inside a service to the service, from there to its project, from
    /// there to every project. Nil when there is nowhere further back.
    var farther: Place? {
        var place = self
        if page != nil { place.page = nil; return place }
        if distance == 2 {
            if terminal { place.terminal = false } else if deployment != nil { place.deployment = nil } else { place.leaveService() }
            return place
        }
        if project != nil { place.leaveProject(); return place }
        if server != nil { place.server = nil; place.section = nil; return place }
        if extensionID != nil { place.closeExtension(); return place }
        if let pane, let parent = pane.parent { place.pane = parent; return place }
        return nil
    }

    /// The same on a phone, where a pane of any Settings is a page of its own.
    var fartherOnPhone: Place? {
        #if os(iOS)
        guard page == nil, let last = Step.steps(to: self).last else { return farther }
        var place = self
        last.leave(&place)
        return place
        #else
        farther
        #endif
    }

    /// The service's place stays as it was, so that a page on its way out does not change under the eye.
    mutating func leaveService() {
        service = nil
        volume = nil
        deployment = nil
        section = nil
        open = nil
        terminal = false
    }

    mutating func leaveProject() {
        leaveService()
        project = nil
        environment = nil
        projectPane = nil
    }

    mutating func leaveExtension() { (extensionID, extensionPages, extensionByAddress, extensionLeft) = (nil, nil, nil, nil) }

    /// One page of an extension less, or without another one the extension.
    mutating func closeExtension() {
        if let left = extensionPages?.popLast() {
            if extensionByAddress == true { extensionLeft = (extensionLeft ?? []) + [left] }
        } else { extensionID = nil }
        if extensionPages?.isEmpty ?? true { (extensionPages, extensionByAddress, extensionLeft) = (nil, nil, nil) }
    }

    /// The page in view says which one it lies under. Opened by its address it has nothing before it yet, so the
    /// way back would miss that one.
    mutating func lies(_ page: String, under: String?) {
        guard extensionByAddress == true, extensionPages == [page] else { return }
        if let under, under != Self.firstPage, under != page, extensionLeft?.contains(under) != true { extensionPages = [under, page] } else { (extensionByAddress, extensionLeft) = (nil, nil) }
    }

    /// Another page of the extension. One that is already on the way is gone back to.
    mutating func turn(to page: String) {
        var pages = extensionPages ?? []
        if page == Self.firstPage { pages = [] } else if let at = pages.firstIndex(of: page) { pages.removeSubrange((at + 1)...) } else { pages.append(page) }
        extensionPages = pages.isEmpty ? nil : pages
        if pages.isEmpty { (extensionByAddress, extensionLeft) = (nil, nil) }
    }

    static let firstPage = "home"

    /// An extension's page, by its address.
    init(extensionID: UUID, page: String?) {
        self.init()
        (home, pane, self.extensionID) = (.settings, .extensions, extensionID)
        if let page { turn(to: page) }
        if extensionPages != nil { extensionByAddress = true }
    }

    private var here: String { "\((service ?? project)?.uuidString ?? "")/\(service == nil ? projectPlace.rawValue : servicePlace.rawValue)" }

    /// What the page in view was asked to show.
    var asked: Look {
        get {
            guard var look, look.page == here else { return Look() }
            look.page = nil
            return look
        }
        set {
            var next = newValue
            next.page = here
            look = newValue == Look() ? nil : next
        }
    }
}

// MARK: - Addresses

extension Place {
    /// The part of a server's address that asks whether Servera moves there.
    static let moveHome = "move-servera"

    /// The place an address of the dashboard names (web/src/app/router.tsx), today's or an earlier
    /// version's: from a pasted link, a row of what needs someone, a message.
    init?(address url: URL) {
        let parts = url.path().split(separator: "/").map(String.init)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        func id(_ name: String) -> UUID? { value(name).flatMap(UUID.init(uuidString:)) }
        self.init()

        switch parts.first {
        case nil: break
        case "projects":
            guard parts.count > 1 else { break }
            guard let project = UUID(uuidString: parts[1]) else { return nil }
            self.project = project
            environment = id("env")
            switch parts.count > 2 ? parts[2] : nil {
            case "logs":
                projectPlace = .logs
            case "health", "observability": projectPlace = .health
            case "settings":
                projectPlace = .settings
                let asked = parts.count > 3 ? parts[3] : value("section")
                projectPane = asked.flatMap(ProjectPane.init(address:))
                section = (url.fragment() ?? asked).flatMap(ProjectGroup.init(address:))?.rawValue
            default:
                service = id("service")
                volume = id("volume")
                deployment = id("deployment")
                section = value("section")
                open = value("open")
                terminal = service != nil && (value("terminal") == "true" || value("tab") == "terminal")
                let asked = value("tab").flatMap(ServicePlace.init(address:))
                servicePlace = asked ?? (deployment != nil ? .deployments : section != nil ? .settings : .overview)
            }
            self.asked = Look(q: value("q") ?? "", from: value("from"), until: value("until"), line: value("log").flatMap(Int.init), requests: value("target"), request: value("request"))
        case "servers", "nodes":
            home = .servers
            server = parts.count > 1 ? UUID(uuidString: parts[1]) : nil
            if server != nil, url.fragment() == Self.moveHome { section = Self.moveHome }
        case "agents":
            home = .settings
            pane = .agents
        case "settings":
            home = .settings
            pane = (parts.count > 1 ? parts[1] : url.fragment()).flatMap(SettingsPane.init(address:))
            if pane == .extensions, parts.count > 2, let id = UUID(uuidString: parts[2]) { self = Place(extensionID: id, page: parts.count > 3 ? parts[3] : nil) }
        case "new", "welcome": page = .newProject
        case "import":
            page = parts.count > 1 && parts[1] == "railway" ? .importRailway : .importCompose(project: id("project"))
        case "approve":
            guard parts.count > 1, let question = UUID(uuidString: parts[1]) else { return nil }
            page = .question(question)
        default: return nil
        }
    }

    init(_ destination: Destination) {
        if let address = destination.address.flatMap(URL.init(string:)), let place = Place(address: address) {
            self = place
            return
        }
        self.init()
        project = destination.projectID
        environment = destination.environmentID
        service = destination.serviceID
        deployment = destination.deploymentID
        servicePlace = destination.tab ?? (deployment != nil ? .deployments : .overview)
    }
}

extension Installation {
    /// Whether an address is one of its dashboard's. This Mac's own installation has three: the API's,
    /// the one its dashboard opens at, and its public one.
    func has(_ url: URL) -> Bool {
        func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "http" ? 80 : 443) }
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host()?.lowercased() else { return false }
        return [server, dashboardURL, ownDashboardURL, local?.publicURL].compactMap { $0 }.contains { $0.host()?.lowercased() == host && port($0) == port(url) }
    }
}
