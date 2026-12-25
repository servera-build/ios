import Foundation

/// What Search finds, the same as on the dashboard (web/src/features/search/find.ts). Nothing here
/// draws or reads, so all of it can be tried by itself.
@MainActor
struct SearchIndex {
    private let w: SearchWorld
    private let lines: [SearchLine]
    private let services: [Host]

    /// How near a line is when two fit what is typed just as well: what is open, what is around it, then
    /// the whole installation.
    private static let here = 70.0, around = 55.0, everywhere = 10.0
    /// And between lines that are just as near: a thing before a place in it, a place before a setting.
    private static let thing = 25.0, place = 10.0

    /// Something that has parts of its own.
    private struct Host {
        let id: UUID
        let name: String
        var words = ""
        let near: Double
        var at = SearchService(project: UUID(), service: UUID())
        var kind = SearchSettings.Kind(kind: "")
        /// The name of the project it is in.
        var project = ""
        /// It is in the open project, whose name need not be said.
        var here = false
        /// A viewer of its project may only look.
        var look = false
        var place: String { here ? name : "\(name) · \(project)" }
        var of: [String] { project.isEmpty ? [name] : [name, project] }
    }

    init(_ world: SearchWorld) {
        w = world
        (lines, services) = Self.things(world)
    }

    // MARK: Things: what people gave a name

    /// What was opened last comes first; 0 for what never was.
    private static func seen(_ w: SearchWorld, _ kind: SearchVisit.Kind, _ id: String) -> Double {
        w.visits.firstIndex { $0.kind == kind && $0.id == id }.map { 60 - Double($0) * 2 } ?? 0
    }

    /// Favorites first, then what was worked on last.
    private static func byUse(_ projects: [ProjectSummary]) -> [ProjectSummary] {
        projects.map { ($0, $0.lastActivity) }.sorted { ($0.0.favorite == true ? 1 : 0, $0.1) > ($1.0.favorite == true ? 1 : 0, $1.1) }.map(\.0)
    }

    /// The environment a project of the list opens on.
    static func opening(_ project: ProjectSummary) -> EnvironmentSummary? {
        project.environments?.first { SearchRank.fold($0.name) == "production" } ?? project.environments?.first
    }

    private static func role(in project: ProjectSummary, _ w: SearchWorld) -> String? { w.workspaces.first { $0.id == project.workspaceId }?.role }

    private static let templateWords = [
        "postgres": "postgresql pg psql sql", "mysql": "sql", "mariadb": "mysql sql", "redis": "valkey cache queue", "valkey": "redis cache queue",
        "mongo": "mongodb documents", "bucket": "s3 object storage files",
    ]

    private static func words(_ s: ServicePreview) -> String {
        // https://github.com/acme/api.git is acme/api.
        let repo = s.repo?.replacing(/^https?:\/\/[^\/]+\//, with: "").replacing(/\.git$/, with: "")
        return [s.template, templateWords[s.template] ?? "", s.kind == "database" ? "db" : "", repo ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func called(_ kind: SearchSettings.Kind) -> String? {
        ["database", "bucket"].contains(kind.kind) ? kind.kind : kind.source == "code" ? "function" : nil
    }

    /// Of a service in another project it is not known whether its function keeps running: most do not.
    private static func kind(of s: ServicePreview, _ live: CanvasService?, buildServer: Bool) -> SearchSettings.Kind {
        let deploy = live?.config?.deploy, code = s.sourceType == "code"
        let cron = live == nil ? s.state?.is == "scheduled" : deploy?.cronSchedule?.isEmpty == false
        let worker = code && live?.config?.source?.mode == "worker"
        return .init(kind: s.kind, template: s.template, source: s.sourceType, standby: live?.service.standbyOf != nil, cron: cron, worker: worker,
                     serverless: code && !cron && !worker && (live == nil || deploy?.scale != nil),
                     volume: live?.volumes.map { !$0.isEmpty } ?? (s.volume == true || s.volumes?.isEmpty == false),
                     buildServer: buildServer || live?.config?.build?.buildServer == true)
    }

    private static func to(_ project: UUID, _ environment: UUID? = nil, _ change: (inout Place) -> Void = { _ in }) -> SearchLine.Lead {
        var place = Place(project: project, environment: environment)
        change(&place)
        return .to(place)
    }

    private static func things(_ w: SearchWorld) -> ([SearchLine], [Host]) {
        var lines: [SearchLine] = [], hosts: [Host] = []
        // Of several with one name, the one in the project that was worked on last comes first.
        for p in byUse(w.projects) {
            let open = p.id == w.at.project, first = opening(p)?.id, environment = open ? w.at.environment : nil
            // Grey says where something is, when that is not here.
            let place = open ? nil : p.name, within = open ? p.name : ""
            let workspace = w.workspaces.first { $0.id == p.workspaceId }?.name, elsewhere = p.workspaceId != w.workspace
            lines.append(SearchLine(id: "project:\(p.id.uuidString)", name: p.name, words: "project", place: elsewhere ? workspace : nil, within: elsewhere ? "" : workspace ?? "",
                                    near: thing + (open ? 0 : seen(w, .project, p.id.uuidString)),
                                    icon: p.logo.flatMap { $0.isEmpty ? nil : .logo($0) } ?? .icon(.folderKanban), leads: to(p.id)))
            let environments = p.environments ?? []
            // The only one, or the one in view, is no line.
            for e in environments where environments.count > 1 && !(open && e.id == (w.at.environment ?? first)) {
                let known = open ? w.environments.first { $0.id == e.id } : nil, preview = known?.preview != nil || e.preview == true
                var lead = Place(project: p.id)
                // In the open project the place stays, as in its own menu of environments.
                if open { lead = w.at; lead.page = nil }
                lead.environment = e.id == first ? nil : e.id
                lines.append(SearchLine(id: "environment:\(e.id.uuidString)", name: known?.label ?? e.name,
                                        words: preview ? "switch environment pull request pr preview" : "switch environment",
                                        place: open ? "Environments" : p.name, within: within, of: [p.name], kind: "environment", near: open ? here : 0, icon: .icon(preview ? .gitPullRequest : .layers), leads: .to(lead)))
            }
            for s in p.preview ?? [] {
                let live = open ? w.services.first { $0.id == s.id } : nil
                let kind = kind(of: s, live, buildServer: w.buildServer || open && w.addsBuildServers)
                let name = live?.service.name ?? s.name, words = words(s), last = seen(w, .service, s.id.uuidString), itself = s.id == w.at.service
                let called = called(kind)
                hosts.append(Host(id: s.id, name: name, words: words, near: itself ? here : open ? around - 5 + last / 12 : last / 4,
                                  at: SearchService(project: p.id, service: s.id, environment: environment), kind: kind, project: p.name, here: open,
                                  look: role(in: p, w) == "viewer"))
                lines.append(SearchLine(id: "service:\(s.id.uuidString)", name: name, words: "\(words) \(called ?? "")", place: place, within: within, of: [p.name], kind: called,
                                        near: thing + (itself ? 0 : open ? 62 + last / 12 : last), icon: .service(s), leads: to(p.id, environment) { $0.service = s.id }))
                let volumes: [(id: UUID, name: String, environment: UUID?)] = live.map { ($0.volumes ?? []).compactMap { v in v.id.map { ($0, v.name ?? "volume", w.at.environment) } } }
                    ?? (s.volumes ?? []).map { ($0.id, $0.name, $0.environmentId == first ? nil : $0.environmentId) }
                for v in volumes where !open || v.environment == w.at.environment {
                    lines.append(SearchLine(id: "volume:\(v.id.uuidString)", name: v.name, words: "volume disk storage", place: open ? name : "\(name) · \(p.name)",
                                            within: p.name, of: [name, p.name], kind: "volume", near: Self.place + (v.id == w.at.volume ? 0 : open ? 62 : seen(w, .volume, v.id.uuidString)),
                                            icon: .icon(.hardDrive), leads: to(p.id, v.environment) { $0.volume = v.id }))
                }
            }
        }
        for n in w.servers {
            lines.append(SearchLine(id: "server:\(n.id.uuidString)", name: n.name, words: "server node machine host", place: "Servers", kind: "server",
                                    near: place + seen(w, .server, n.id.uuidString), icon: .icon(.server), leads: .to(Place(home: .servers, server: n.id))))
        }
        return (lines, hosts)
    }

    // MARK: Parts: the places and settings of a thing

    private static func icon(_ place: ServicePlace) -> SearchIcon {
        switch place {
        case .overview: .icon(.gauge)
        case .code: .icon(.code)
        case .data: .icon(.table2)
        case .deployments: .icon(.history)
        case .backups: .icon(.databaseBackup)
        case .logs: .icon(.scrollText)
        case .variables: .icon(.braces)
        case .settings: .icon(.settings)
        }
    }

    private static func label(_ place: ServicePlace, volume: Bool) -> String { volume && place == .overview ? "Usage" : place.label }

    /// The places of a thing, the first of which shows other things in a database, a bucket or a volume.
    private static func places(_ kind: String, _ places: [ServicePlace], _ line: (ServicePlace, String) -> SearchLine, near: Double) -> [SearchLine] {
        places.enumerated().map { i, p in
            var line = line(p, i == 0 ? SearchSettings.first[kind] ?? SearchSettings.places[p] ?? "" : SearchSettings.places[p] ?? "")
            (line.kind, line.part, line.near, line.icon) = (SearchSettings.called[p], true, near + place - Double(i) / 10, icon(p))
            return line
        }
    }

    private func parts(_ s: Host, guess: Bool) -> [SearchLine] {
        let far = guess && !s.here, within = "\(s.project) \(s.words)", id = "service:\(s.id.uuidString)"
        func to(_ place: ServicePlace, _ section: String? = nil, row: String? = nil) -> SearchLine.Lead {
            Self.to(s.at.project, s.at.environment) { $0.service = s.id; $0.servicePlace = place; $0.section = section; if let row { $0.asked.requests = row } }
        }
        let places = ServicePlace.of(kind: s.kind.kind, code: s.kind.source == "code", standby: s.kind.standby).filter { !s.look || !$0.holdsSecrets }
        return Self.places(s.kind.kind, places, { p, words in
            SearchLine(id: "\(id):\(p.rawValue)", name: p.label, words: words, place: s.place, within: within, of: s.of, far: far, icon: .icon(.settings), leads: to(p))
        }, near: s.near) + SearchSettings.service.filter { $0.fits(s.kind) }.map { e in
            SearchLine(id: "\(id):\(e.section):\(e.entry.name)", name: e.entry.name, words: e.entry.words, place: s.place, within: within, of: s.of, part: true, far: far, near: s.near,
                       icon: .icon(.settings), leads: e.section == "backups" ? to(.backups) : to(.settings, e.section, row: e.row))
        }
    }

    /// What none of these has, in the nearest service that has it: "dockerfile" where nothing is built.
    private func otherParts(_ these: [Host]) -> [SearchLine] {
        // The Overview of a bucket is another one than that of an app: its words tell them apart.
        func what(_ line: SearchLine) -> String { "\(line.id.split(separator: ":").dropFirst(2).joined(separator: ":")) \(line.words)" }
        struct Sort: Hashable { let kind: SearchSettings.Kind; let look: Bool }
        let has = Set(these.flatMap { parts($0, guess: true).map(what) })
        var known = Set<Sort>()
        return services.enumerated().sorted { ($0.element.near, -$0.offset) > ($1.element.near, -$1.offset) }.map(\.element)
            .filter { known.insert(Sort(kind: $0.kind, look: $0.look)).inserted }
            .flatMap { parts($0, guess: true).filter { !has.contains(what($0)) } }
    }

    private func volumeParts() -> [SearchLine] {
        guard let project = w.at.project, let volume = w.at.volume,
              let node = w.services.first(where: { ($0.volumes ?? []).contains { $0.id == volume } }) else { return [] }
        let name = node.volumes?.first { $0.id == volume }?.name ?? "volume", id = "volume:\(volume.uuidString)", ofDatabase = node.service.kind == "database"
        func line(_ part: String, _ entry: SearchSettings.Entry, _ place: ServicePlace) -> SearchLine {
            SearchLine(id: "\(id):\(part)", name: entry.name, words: entry.words, place: name, of: [name], part: true, near: Self.here, icon: .icon(.settings),
                       leads: Self.to(project, w.at.environment) { $0.volume = volume; $0.servicePlace = place })
        }
        return Self.places("volume", ServicePlace.ofVolume(database: ofDatabase), { line($0.rawValue, .init(Self.label($0, volume: true), $1), $0) }, near: Self.here)
            // That of a database is moved and backed up as the database.
            + (ofDatabase ? [] : SearchSettings.volume.map { line($0.name, $0, .settings) } + SearchSettings.volumeBackups.map { line($0.name, $0, .backups) })
    }

    private func parts(_ project: Host, far: Bool) -> [SearchLine] {
        let environment = project.id == w.at.project ? w.at.environment : nil
        func line(_ entry: SearchSettings.Entry, _ icon: Icons, _ place: ProjectPlace, _ pane: ProjectPane? = nil, _ group: ProjectGroup? = nil, _ near: Double) -> SearchLine {
            SearchLine(id: "project:\(project.id.uuidString):\(place.rawValue):\(pane?.rawValue ?? ""):\(entry.name)", name: entry.name, words: entry.words, place: project.name,
                       of: [project.name], kind: entry.kind, part: true, far: far, near: near, icon: .icon(icon),
                       leads: Self.to(project.id, environment) { $0.projectPlace = place; $0.projectPane = pane; $0.section = group?.rawValue })
        }
        let role = w.projects.first { $0.id == project.id }.flatMap { Self.role(in: $0, w) }
        let icons: [ProjectPlace: Icons] = [.services: .network, .logs: .scrollText, .health: .chartNoAxesColumn, .settings: .settings]
        return ProjectPlace.allCases.compactMap { place in
            SearchSettings.projectPlaces[place].map { line($0, icons[place] ?? .settings, place, nil, nil, project.near + Self.place - (place == .settings ? 1 : 0)) }
        // Its own name comes before that of a service nobody named.
        } + SearchSettings.project.filter { $0.pane != .variables || role != "viewer" }.flatMap { at in
            at.entries.filter { $0.fits(role: role) }.map { line($0, .settings, .settings, at.pane, at.group, project.near + (at.pane == .general && at.group == nil ? Self.place - 1 : 0)) }
        }
    }

    /// The things whose parts are worth looking through: the open one, and those that a second word
    /// names ("postgres password"). When there is neither, the three that are nearest, as a guess.
    private func meant(_ typed: [String], _ all: [Host], open: UUID?) -> (of: [Host], guess: Bool) {
        func inFull(_ name: String) -> Int { !name.isEmpty && SearchRank.typed(name).allSatisfy(typed.contains) ? 1 : 0 }
        func named(_ h: Host) -> Int {
            let name = SearchRank.fold(h.name), words = SearchRank.fold(h.words), own = name.split(separator: " ")
            return inFull(h.name) + inFull(h.project) + typed.reduce(0) { n, t in
                n + (t.count < 2 ? 0 : own.contains { $0 == t } ? 3 : SearchRank.hasWord(name, t) ? 2 : SearchRank.hasWord(words, t) ? 1 : 0)
            }
        }
        let best = (typed.count < 2 ? [] : all).map { (h: $0, n: named($0)) }.filter { $0.n > 0 && $0.h.id != open }
            .sorted { ($0.n, $0.h.near) > ($1.n, $1.h.near) }.prefix(8).map(\.h)
        let of = all.filter { $0.id == open } + best
        return of.isEmpty ? (Array(all.sorted { $0.near > $1.near }.prefix(3)), true) : (of, false)
    }

    // MARK: What is always there

    private static func does(_ id: String, _ name: String, _ words: String, _ icon: Icons, _ deed: SearchDeed, place: String? = nil, near: Double = 2) -> SearchLine {
        SearchLine(id: id, name: name, words: words, place: place, near: near, icon: .icon(icon), leads: .does(deed))
    }

    private static func page(_ id: String, _ name: String, _ words: String, _ icon: Icons, _ place: Place) -> SearchLine {
        SearchLine(id: id, name: name, words: words, near: everywhere + Self.place, icon: .icon(icon), leads: .to(place))
    }

    /// A page that takes the window for a while leaves the place under it as it was.
    private func full(_ page: FullPage) -> Place {
        var place = w.at
        place.page = page
        return place
    }

    private var pages: [SearchLine] {
        [Self.page("page:projects", "Projects", "home dashboard all", .folderKanban, Place())]
            + (w.admin ? [Self.page("page:servers", "Servers", "nodes machines cluster capacity", .server, Place(home: .servers))] : [])
            + [Self.page("page:settings", "Settings", "preferences options configuration", .settings, Place(home: .settings))]
    }

    private static let kinds = "service create database bucket function template postgres redis mysql mongodb"
    private var newProject: SearchLine { Self.page("page:new", "New Project", "\(Self.kinds) add deploy start", .plus, full(.newProject)) }

    /// The ways to begin that have a page of their own.
    private var beginnings: [SearchLine] {
        var project = newProject
        // Without a project to add it to, a new service begins one.
        if w.at.project == nil { project.kind = "new service" }
        var compose = Self.page("page:compose", "Compose File", "docker import yaml yml stack", .plus, full(.importCompose(project: w.at.project)))
        compose.place = w.projects.first { $0.id == w.at.project }?.name ?? project.name
        var railway = Self.page("page:railway", "Move from Railway", "import migrate migration", .plus, full(.importRailway))
        railway.place = project.name
        return [project, compose, railway]
    }

    private var always: [SearchLine] {
        func look(_ id: String, _ name: String, _ icon: Icons) -> SearchLine {
            var line = Self.does("look:\(id)", name, "theme appearance mode color look", icon, .appearance(id), place: "Appearance")
            line.on = w.appearance == id
            return line
        }
        func link(_ id: String, _ name: String, _ words: String, _ icon: Icons, _ url: URL) -> SearchLine {
            SearchLine(id: id, name: name, words: words, near: 2, icon: .icon(icon), leads: .out(url))
        }
        var lines = pages + w.panes.flatMap { paneLines($0) }
        if w.role != "viewer" { lines += beginnings }
        if w.admin { lines.append(Self.does("add-server", "Add Server…", "new server join node machine", .plus, .addServer, near: Self.everywhere + Self.place)) }
        lines += [look("light", "Light", .sun), look("dark", "Dark", .moon), look("automatic", "Automatic", .monitor)]
        lines += w.workspaces.filter { $0.id != w.workspace }.map { ws in
            var line = Self.does("workspace:\(ws.id.uuidString)", ws.name, "workspace switch team", .building2, .workspace(ws.id), place: "Workspaces")
            if let logo = ws.logo, !logo.isEmpty { line.icon = .logo(logo) }
            return line
        }
        if w.admin { lines.append(Self.does("new-workspace", "New Workspace…", "create team", .plus, .newWorkspace)) }
        lines += w.installations.map { Self.does("installation:\($0.id.uuidString)", $0.name, "installation switch server", .laptop, .installation($0.id), place: "Installations") }
        lines.append(Self.does("connect", "Connect Another…", "servera installation add pair link", .plus, .connect))
        if w.mac { lines.append(Self.does("shortcuts", "Keyboard Shortcuts", "keys hotkeys help", .keyboard, .shortcuts)) }
        lines += [
            link("guides", "Guides", "documentation docs help manual", .bookOpen, AppLinks.guides),
            link("support", "Help and Support", "contact feedback problem", .lifeBuoy, AppLinks.support),
            Self.does("deleted", "Recently Deleted", "trash bin put back restore undelete", .trash2, .deleted),
            Self.does("sign-out", w.installation.isDemo ? "Leave Demo…" : "Sign Out…", "log out logout", .logOut, .signOut),
        ]
        return lines
    }

    private func paneLines(_ pane: SettingsPane) -> [SearchLine] {
        guard let itself = SearchSettings.installation[pane]?.first else { return [] }
        let place = Place(home: .settings, pane: pane)
        let near = Self.everywhere + (w.at == place ? 0 : Self.seen(w, .pane, pane.rawValue) / 10)
        // What an administrator sets in a pane that everyone has is not there for the rest.
        let inside = pane == .notifications && !w.admin ? [] : (SearchSettings.installation[pane] ?? []).dropFirst().filter { $0.fits(role: w.role, twoStep: w.twoStep) }
        return [SearchLine(id: "pane:\(pane.rawValue)", name: itself.name, words: itself.words, place: "Settings", near: near + Self.place - 1, icon: .icon(.settings), leads: .to(place))]
            + inside.map {
                SearchLine(id: "pane:\(pane.rawValue):\($0.name)", name: $0.name, words: $0.words, place: itself.name, within: "Settings", part: true, near: near,
                           icon: .icon(.settings), leads: .to(place))
            }
    }

    // MARK: What can be done

    private static func words(_ action: ServiceAction) -> String {
        switch action {
        case .cancel: "stop abort build"
        case .deploy: "release ship build"
        case .redeploy: "deploy restart again rebuild"
        case .run: "cron job trigger execute"
        case .stopRun: "cron job abort end"
        case .wake: "start sleeping"
        case .start: "deploy resume turn on again"
        case .terminal: "shell ssh console bash exec command line"
        case .stop: "pause shut down turn off"
        case .delete: "remove destroy"
        }
    }

    /// What people mean by it, when its name says it in another way or in more words.
    private static func kind(_ action: ServiceAction) -> String? {
        switch action {
        case .redeploy: "restart"
        case .run: "run"
        case .stopRun: "stop"
        case .wake: "start"
        case .delete: "delete"
        default: nil
        }
    }

    private static func icon(_ action: ServiceAction) -> Icons {
        switch action {
        case .cancel: .x
        case .wake, .run, .start: .play
        case .deploy: .upload
        case .redeploy: .rotateCw
        case .terminal: .terminal
        case .stop, .stopRun: .square
        case .delete: .trash2
        }
    }

    /// One of these typed asks what can be done to the services it could mean.
    private static let asks = (["deploy redeploy start run now wake up terminal stop cancel delete"]
        + [ServiceAction.cancel, .deploy, .redeploy, .run, .stopRun, .wake, .start, .terminal, .stop, .delete].map { words($0) }).joined(separator: " ")

    private func doings(of s: Host, guess: Bool) -> [SearchLine] {
        (w.doings(s.at) ?? []).map { doing in
            let leads: SearchLine.Lead = doing.action == .terminal
                ? Self.to(s.at.project, s.at.environment) { $0.service = s.id; $0.terminal = true } : .does(.service(s.at, doing.action))
            return SearchLine(id: "doing:\(s.id.uuidString):\(doing.action)", name: doing.label, words: Self.words(doing.action), place: s.place, within: "\(s.project) \(s.words)", of: s.of,
                              kind: Self.kind(doing.action), part: true, far: guess && !s.here, near: s.near + Self.place + 5, icon: .icon(Self.icon(doing.action)),
                              leads: leads, danger: doing.action.danger)
        }
    }

    /// The addresses of the open project's services: they open the app itself.
    private var websites: [SearchLine] {
        w.services.flatMap { item in
            let domains = item.domains ?? [], first = domains.primary?.hostname
            return domains.filter(\.openable).compactMap { d -> SearchLine? in
                guard let url = d.url(w.installation) else { return nil }
                return SearchLine(id: "web:\(item.id.uuidString):\(d.hostname)", name: "Open \(d.shown)", words: "visit website url address link \(d.shown) \(d.hostname)",
                                  place: item.service.name, of: [item.service.name], part: true, near: (item.id == w.at.service ? Self.here + Self.place : Self.around) + (d.hostname == first ? 5 : 0),
                                  icon: .icon(.arrowUpRight), leads: .out(url))
            }
        }
    }

    /// "Deploy 3 Changes", when so many wait in these services.
    private func deployChanges(_ services: [CanvasService], in place: String) -> [SearchLine] {
        let waiting = services.filter { $0.pending > 0 && !$0.condition.word.busy }, n = waiting.reduce(0) { $0 + $1.pending }
        guard n > 0 else { return [] }
        var line = Self.does("deploy:\(place)", "Deploy \(n) \(n == 1 ? "Change" : "Changes")", "release ship apply pending waiting", .upload, .deploy(waiting.map(\.id)), place: place, near: 90)
        line.part = true
        return [line]
    }

    /// What can be done in the open project, whatever is open in it.
    private var projectDoings: [SearchLine] {
        guard let project = w.projects.first(where: { $0.id == w.at.project }) else { return [] }
        let role = Self.role(in: project, w), cards = w.map && w.services.count > 1
        func line(_ id: String, _ name: String, _ words: String, _ icon: Icons, _ deed: SearchDeed) -> SearchLine {
            var line = Self.does(id, name, words, icon, deed, place: project.name, near: Self.around)
            line.part = true
            return line
        }
        let fit = cards ? [line("fit", "Show Everything", "zoom fit center map", .maximize, .everything)] : []
        if role == "viewer" { return fit }
        var lines = deployChanges(w.services, in: project.name)
        if !lines.isEmpty { lines.append(line("review", "Review Changes…", "diff pending compare discard", .fileDiff, .review)) }
        var add = line("add", "Add…", "new \(Self.kinds) image repository volume cron", .plus, .add)
        add.kind = "new service"
        lines.append(add)
        if cards { lines.append(line("arrange", "Arrange", "tidy layout order cards map", .layoutDashboard, .arrange)) }
        lines += fit
        if role != "member" { lines.append(line("new-environment", "New Environment…", "create add staging branch copy", .plus, .newEnvironment)) }
        if w.environments.count > 1, let name = environment?.preview != nil ? "This Environment" : environment?.name {
            lines.append(line("sync", "Sync \(name) From…", "copy settings variables environment", .arrowDownToLine, .sync))
        }
        return lines
    }

    /// The environment in view.
    private var environment: ProjEnvironment? {
        w.environments.first { $0.id == w.at.environment } ?? w.environments.first { $0.slug == "production" } ?? w.environments.first
    }

    // MARK: The list

    struct Found {
        var lines: [SearchLine] = []
        /// The first of what can be done here, after what was opened last.
        var doings: String?
        /// Enter may take the first one.
        var ready = true
        /// The services whose doings it asks about.
        var ask: [SearchService] = []
    }

    /// Said to Search as one would say it to somebody: "logs of the api", "change password".
    private static let aside = Set("open go to show see view find get me the my a an in of for on at from with change edit set configure manage how do i where is".split(separator: " ").map(String.init))

    /// Nothing typed: what was opened last, then what can be done where one is. As many lines as the
    /// list shows.
    func beginning(rows: Int) -> Found {
        let service = services.first { $0.id == w.at.service }
        let doings = Array(here(service).prefix(rows - 3))
        let panes = w.panes.compactMap { paneLines($0).first }
        let by = Dictionary((lines + panes).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var recent: [SearchLine] = []
        func add(_ line: SearchLine?, _ visit: SearchVisit? = nil) {
            guard var line, recent.count < rows - doings.count else { return }
            // The same thing in another environment is another line, which says where it is.
            if let visit, let other = environment(of: visit), var place = line.target {
                place.environment = other.opens ? nil : other.id
                line = SearchLine(id: "\(line.id)@\(other.id.uuidString)", name: line.name, place: [line.place, other.name].compactMap { $0 }.joined(separator: " · "),
                                  icon: line.icon, leads: .to(place))
            } else if isOpen(line) { return }
            if !recent.contains(where: { $0.id == line.id }) { recent.append(line) }
        }
        for visit in w.visits { add(by["\(visit.kind.rawValue):\(visit.id)"], visit) }
        // Little was opened yet: then what is here, and the projects that were worked on last.
        if w.at.volume == nil { for s in w.projects.first(where: { $0.id == w.at.project })?.preview ?? [] { add(by["service:\(s.id.uuidString)"]) } }
        for p in Self.byUse(w.projects) { add(by["project:\(p.id.uuidString)"]) }
        // What can be done here is done to what is open; only another environment is not that. The one just
        // left is there already, as what was opened last.
        let led = recent.compactMap(\.target)
        let here = doings.filter { $0.target.map { !led.contains($0) } ?? true }.map { line in
            var line = line
            if line.kind != "environment" { line.place = nil }
            return line
        }
        // Nothing was typed and nothing opened before: then nothing is done either.
        let ready = !recent.isEmpty || here.first?.target != nil
        return Found(lines: recent + here, doings: recent.isEmpty ? nil : here.first?.id, ready: ready, ask: service.map { $0.look ? [] : [$0.at] } ?? [])
    }

    private func here(_ service: Host?) -> [SearchLine] {
        if let service {
            let node = w.services.first { $0.id == service.id }, web = node?.domains?.primary?.hostname
            return (node.map { service.look ? [] : deployChanges([$0], in: service.name) } ?? [])
                + websites.filter { $0.id == "web:\(service.id.uuidString):\(web ?? "")" }
                + doings(of: service, guess: false).filter { !$0.danger }
        }
        if w.at.volume != nil { return [] }
        guard w.at.project != nil else {
            // An installation that has nothing yet begins with what there is to begin with.
            guard w.at == Place(), w.role != "viewer" else { return [] }
            return w.projects.isEmpty ? [newProject] + pages.dropFirst() : [newProject]
        }
        let others = lines.filter { line in w.environments.contains { line.id == "environment:\($0.id.uuidString)" } }
        return projectDoings.filter { $0.id != "new-environment" && $0.id != "sync" } + others.prefix(3)
    }

    /// The environment something was opened in, when that is not the one it would open in now.
    private func environment(of visit: SearchVisit) -> (id: UUID, name: String, opens: Bool)? {
        guard let p = w.projects.first(where: { $0.id == visit.project ?? UUID(uuidString: visit.id) }) else { return nil }
        let first = Self.opening(p), now = (p.id == w.at.project ? w.at.environment : nil) ?? first?.id
        guard let was = p.environments?.first(where: { $0.id == visit.environment ?? first?.id }), was.id != now else { return nil }
        return (was.id, was.name, was.id == first?.id)
    }

    /// It is what is open, or the project that is in: a step back leads there anyway.
    private func isOpen(_ line: SearchLine) -> Bool {
        let open = [w.at.project.map { "project:\($0.uuidString)" }, w.at.service.map { "service:\($0.uuidString)" }, w.at.volume.map { "volume:\($0.uuidString)" }]
        return open.contains(line.id) || line.target == w.at
    }

    /// What fits what is typed, best first.
    func find(_ query: String) -> Found {
        let typed = SearchRank.typed(query)
        guard !typed.isEmpty else { return Found(ready: false) }
        let found = look(query, typed), said = typed.filter { !Self.aside.contains($0) }
        if let first = found.lines.first, SearchRank.fit(query, first, near: false) >= SearchRank.called { return found }
        if said.isEmpty || said.count == typed.count { return found }
        let short = look(said.joined(separator: " "), said)
        return short.lines.isEmpty ? found : short
    }

    private func look(_ query: String, _ typed: [String]) -> Found {
        let inServices = meant(typed, services, open: w.at.service)
        let inProjects = meant(typed, w.projects.map { Host(id: $0.id, name: $0.name, near: $0.id == w.at.project ? Self.around : Self.seen(w, .project, $0.id.uuidString) / 4) }, open: w.at.project)
        let asks = typed.contains { $0.count > 1 && SearchRank.hasWord(Self.asks, $0) }
        let asked = (asks ? Array(inServices.of.prefix(3)) : inServices.of.filter { $0.id == w.at.service }).filter { !$0.look }
        var all = lines
        for s in inServices.of { all += parts(s, guess: inServices.guess) }
        all += otherParts(inServices.of)
        all += volumeParts()
        for p in inProjects.of { all += parts(p, far: inProjects.guess) }
        for s in asked { all += doings(of: s, guess: inServices.guess) }
        all += websites + projectDoings + always
        let found = SearchRank.rank(query, all)
        return Found(lines: found, ready: clear(query, found.first, among: inServices.guess ? services : inServices.of), ask: asked.map(\.at))
    }

    /// "restart", and nothing says which: what is done at once is only ready when no other service fits as well.
    private func clear(_ query: String, _ first: SearchLine?, among hosts: [Host]) -> Bool {
        guard let first, case .does(.service(let at, let action)) = first.leads, !first.name.hasSuffix("…"), at.service != w.at.service,
              let of = hosts.first(where: { $0.id == at.service }) else { return true }
        func fits(_ s: Host) -> Double {
            var line = first
            (line.place, line.within, line.of) = (s.place, "\(s.project) \(s.words)", s.of)
            return SearchRank.fit(query, line, near: false)
        }
        let best = fits(of)
        // One that was not asked or has not answered yet may have it too.
        return !hosts.contains { s in
            s.id != of.id && (s.here || !of.here) && !s.look && (w.doings(s.at)?.contains { $0.action == action } ?? true) && fits(s) == best
        }
    }
}
