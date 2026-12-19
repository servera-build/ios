import SwiftUI

/// Where the main window is: every project of the workspace, one project, the servers, the agents.
enum MacNav: Hashable {
    case projects
    case project(UUID)
    case servers
    case node(UUID)
    case agents
    case settings

    var tab: MacHomeTab? {
        switch self {
        case .projects: .projects
        case .servers, .node: .servers
        case .agents: .agents
        case .settings: .settings
        case .project: nil
        }
    }
}

/// One installation in the main window: a sidebar with the workspace, its projects and the
/// installation's places, and the chosen one beside it. A project fills the window with its
/// canvas, its service in the dashboard's floating panel.
struct MacMainView: View {
    let installation: Installation
    @Environment(AppModel.self) private var model
    @Environment(Session.self) private var session
    @Environment(\.openWindow) private var openWindow
    @Environment(LiveChanges.self) private var live
    @State private var selection: MacNav? = .projects
    @State private var projects: [ProjectSummary]?
    @State private var workspaceOf: [UUID: UUID] = [:]
    @State private var failure: String?
    @State private var loads = 0
    @State private var newProject: InstallationNewRequest?
    @State private var welcome: HomeWelcomeStep?
    @State private var addingWorkspace = false
    @State private var addingAnother = false
    @State private var confirmUnpair = false
    @State private var toast: Toast?
    @State private var columns: NavigationSplitViewVisibility = .all
    /// The global palette (⌘K outside a project).
    @State private var searching = false
    @State private var openingLink = false
    @State private var showingShortcuts = false
    @State private var links = MacLinks.shared
    /// The window this view is in: a link or a notification goes to the main window in front.
    @State private var window: NSWindow?

    private var inFront: Bool {
        guard let front = MacActive.shared.frontMain else { return true }
        return window.map { $0.windowNumber == front } ?? false
    }
    /// When each project was made, for the sort by date.
    @State private var createdAt: [UUID: Date] = [:]

    struct InstallationNewRequest: Identifiable {
        let id = UUID()
        var start: HomeNewRoute?
    }

    /// The current workspace's projects (ADR 0042).
    private var visible: [ProjectSummary]? {
        guard let projects, let current = session.workspace?.id else { return projects }
        return projects.filter { workspaceOf[$0.id].map { $0 == current } ?? true }
    }

    private var actions: MacShellActions {
        MacShellActions(search: { searching = true },
                        shortcuts: { showingShortcuts = true },
                        settings: { pane in
                            if let pane { MacSettingsState.shared.pane = .pane(pane) }
                            selection = .settings
                        },
                        newProject: { newProject = InstallationNewRequest() },
                        newWorkspace: { addingWorkspace = true },
                        connectAnother: { addingAnother = true },
                        signOut: { confirmUnpair = true },
                        openProject: { project, service in
                            model.open(Destination(installationID: installation.id, projectID: project, serviceID: service))
                        },
                        openNode: { selection = .node($0) },
                        home: { selection = .projects })
    }

    private var tab: Binding<MacHomeTab> {
        Binding(get: { selection?.tab ?? .projects }, set: { t in
            switch t {
            case .projects: selection = .projects
            case .servers: selection = .servers
            case .agents: selection = .agents
            case .settings: selection = .settings
            }
        })
    }

    /// The sidebar's narrowest still fits a project's name; its widest leaves the page its room.
    static let sidebarMin: CGFloat = 230
    static let sidebarMax: CGFloat = 376

    @State private var showingStatus = false
    /// The installation's release, for the administrator: a newer one puts a dot on Settings.
    @State private var version: HomeVersionInfo?

    @State private var projectBarHeld = true

    /// The project in view, shown without the sidebar: its rail is its menu (ProjectLayout.tsx).
    private var openProjectID: UUID? {
        if newProject == nil, case .project(let id) = selection { id } else { nil }
    }

    /// The Compose import, a page of the whole window (ComposeImportPage.tsx): no sidebar, its own bar.
    private var composing: InstallationNewRequest? {
        if let request = newProject, request.start == .compose { request } else { nil }
    }

    var body: some View {
        Group {
            if let request = composing {
                MacComposeImportScreen(installation: installation, workspaceID: session.workspace?.id,
                                       onCreated: { created in
                                           newProject = nil
                                           Task { await open(created) }
                                       },
                                       back: { newProject = InstallationNewRequest() })
                    .id(request.id)
            } else if let id = openProjectID {
                projectPage(id)
                    .environment(\.macProjectBarHeld, projectBarHeld)
            } else {
                split
            }
        }
        // The bar takes a moment to drop the split view's sidebar separator: the project's
        // leading items show once it has, so they never jump across from the sidebar's edge.
        .task(id: openProjectID != nil) {
            guard openProjectID != nil else { projectBarHeld = true; return }
            try? await Task.sleep(for: .milliseconds(250))
            projectBarHeld = false
        }
        .navigationTitle(title)
        .onChange(of: MacSettingsState.shared.openRequest) { selection = .settings }
        // Another place chosen while New Project is open leaves it.
        .onChange(of: selection) { newProject = nil }
        .task(id: session.isAdmin) {
            guard session.isAdmin else { version = nil; return }
            while !Task.isCancelled {
                version = try? await installation.client().get("/system/version")
                try? await Task.sleep(for: .seconds(600))
            }
        }
        .toast($toast)
        .macMenus(main: MacMainFocus(
            showProjects: { selection = .projects },
            showServers: session.isAdmin ? { selection = .servers } : nil,
            showAgents: { selection = .agents },
            newProject: { newProject = InstallationNewRequest() },
            refresh: { Task { await load() } },
            search: { searching = true },
            openLink: { openingLink = true },
            shortcuts: { showingShortcuts = true },
            showSettings: { selection = .settings },
            favorites: (visible ?? []).filter { $0.favorite == true }.sorted { $0.name < $1.name }.map { ($0.id, $0.name) },
            openProject: { selection = .project($0) }))
        .sheet(isPresented: $openingLink) { MacOpenLinkSheet() }
        .background(MacWindowReader { found in
            window = found
            found.limitSidebar(min: Self.sidebarMin, max: Self.sidebarMax)
            if found.isKeyWindow || MacActive.shared.frontMain == nil { MacActive.shared.frontMain = found.windowNumber }
        })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if let window, (note.object as? NSWindow) === window { MacActive.shared.frontMain = window.windowNumber }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window, (note.object as? NSWindow) === window, MacActive.shared.frontMain == window.windowNumber {
                MacActive.shared.frontMain = nil
            }
        }
        .sheet(isPresented: $showingShortcuts) { MacShortcutsView() }
        // A dashboard address dropped on the window opens its place.
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            return links.handle(url, model: model)
        }
        .onChange(of: links.dashboard, initial: true) { followDashboard() }
        .alert("Not opened", isPresented: Binding(present: $links.failure)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(links.failure ?? "")
        }
        .macPalette(isPresented: $searching) {
            MacGlobalPalette(installation: installation, projects: visible ?? [], isAdmin: session.isAdmin,
                             go: { selection = $0 },
                             newProject: { newProject = InstallationNewRequest(start: $0) },
                             openSettings: { selection = .settings })
        }
        .task {
            #if DEBUG
            if UserDefaults.standard.string(forKey: "macNewProject") == "compose" {
                newProject = InstallationNewRequest(start: .compose)
            } else if UserDefaults.standard.bool(forKey: "macNewProject") {
                newProject = InstallationNewRequest()
            }
            #endif
            while !Task.isCancelled {
                await load()
                await LiveChanges.wait(live, seconds: 15)
            }
        }
        .onChange(of: model.destination, initial: true) { follow() }
        .onChange(of: projects) {
            follow()
            #if DEBUG
            if loads == 1, let nav = MacDebug.nav {
                switch nav {
                case "servers": selection = .servers
                case "agents": selection = .agents
                case "projects": selection = .projects
                default:
                    let name = nav.replacingOccurrences(of: "project:", with: "")
                    if let p = projects?.first(where: { $0.name == name }) { selection = .project(p.id) }
                }
            }
            #endif
        }
        .onChange(of: session.workspaceID) {
            if case .project(let id) = selection, let current = session.workspace?.id, workspaceOf[id] != current {
                selection = .projects
            }
        }
        .sheet(item: $welcome) { step in
            HomeWelcomeSheet(step: step) { start in
                welcome = nil
                newProject = InstallationNewRequest(start: start)
            }
            .frame(minWidth: 560, minHeight: 560)
        }
        .sheet(isPresented: $addingWorkspace) {
            HomeNewWorkspaceSheet { _, name in toast = Toast(text: "\(name) created") }
                .frame(minWidth: 480, minHeight: 360)
        }
        .sheet(isPresented: $addingAnother) {
            WelcomeView(onLink: { link in
                addingAnother = false
                MacLinks.shared.offered = link
            }, onDemo: {
                addingAnother = false
                model.startDemo()
            })
            .frame(width: 620, height: 700)
            .overlay(alignment: .topTrailing) {
                Button("Cancel") { addingAnother = false }
                    .keyboardShortcut(.cancelAction)
                    .padding(16)
            }
        }
        .confirmationDialog(installation.isDemo ? "Leave the demo?" : "Sign out of \(installation.title)?",
                            isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button(installation.isDemo ? "Leave Demo" : "Sign Out", role: .destructive) {
                Task { await model.unpair(installation) }
            }
        } message: {
            Text(installation.isDemo ? "Connect your own installation to see its projects."
                                     : "This Mac's token stops working at once. Sign in again to connect it.")
        }
    }

    private var title: String {
        switch selection {
        case .project(let id): projects?.first { $0.id == id }?.name ?? "Project"
        case .servers, .node: "Servers"
        case .agents: "Agents"
        case .settings: "Settings"
        default: "Projects"
        }
    }

    /// The toolbar of the home places: Search with ⌘K, the installation's status, New Project. Plain
    /// items in the dashboard's look, without the system's glass behind each.
    @ToolbarContentBuilder
    private var homeToolbar: some ToolbarContent {
        if selection?.tab != nil || selection == nil {
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 8) {
                    MacSearchButton(action: { searching = true })
                    MacHealthButton(installation: installation, projects: visible, openProject: actions.openProject, openNode: actions.openNode)
                    if (selection == .projects || selection == nil), newProject == nil {
                        DSButton("New Project", variant: .primary, size: .sm, icon: .plus) { newProject = InstallationNewRequest() }
                            .help("New Project (⇧⌘N)")
                    }
                }
                .fixedSize()
                .padding(.trailing, 6)
                // A group of its own, so each button keeps its own name rather than the item's.
                .accessibilityElement(children: .contain)
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }

    @ViewBuilder
    private func projectPage(_ id: UUID) -> some View {
        if let project = projects?.first(where: { $0.id == id }) {
            MacProjectDetail(installation: installation, project: project, projects: visible ?? [], actions: actions,
                             openProject: { selection = .project($0) })
                .id(project.id)
        } else {
            ScreenMessage(title: "Not found", detail: "This project is gone, or in another workspace.")
                .toolbar {
                    ToolbarItem(placement: .navigation) { MacProjectHomeButton(action: { selection = .projects }) }
                        .sharedBackgroundVisibility(.hidden)
                }
                .macToolbarGround()
        }
    }

    private var split: some View {
        NavigationSplitView(columnVisibility: $columns) {
            MacSidebar(installation: installation, projects: visible, counts: counts, selection: $selection,
                       updateAvailable: version?.updateAvailable == true, actions: actions, toggleStar: toggleStar)
                .navigationSplitViewColumnWidth(min: Self.sidebarMin, ideal: 248, max: Self.sidebarMax)
                // The system's toggle stretches into a tall capsule in this bar: the sidebar's own
                // button instead, beside the window's buttons. The bar keeps it there while the
                // sidebar is hidden.
                .toolbar(removing: .sidebarToggle)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { MacSidebarToggle(columns: $columns) }
                        .sharedBackgroundVisibility(.hidden)
                }
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar { homeToolbar }
                .macToolbarGround()
        }
    }

    private var counts: [UUID: Int]? {
        guard projects != nil else { return nil }
        return workspaceOf.values.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    @ViewBuilder
    private var detail: some View {
        if let request = newProject {
            // New Project is a page of the window (NewProjectPage.tsx): its palette over the mark.
            MacNewProjectPage(installation: installation, workspaceID: session.workspace?.id, start: request.start,
                              onCreated: { created in
                                  newProject = nil
                                  Task { await open(created) }
                              },
                              onCancel: { newProject = nil },
                              onCompose: { newProject = InstallationNewRequest(start: .compose) })
                .id(request.id)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        DSButton("Cancel", variant: .ghost, size: .sm) { newProject = nil }.keyboardShortcut(.cancelAction)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
        } else {
            places
        }
    }

    @ViewBuilder
    private var places: some View {
        switch selection {
        case .settings:
            MacSettingsPage()
        case .project(let id):
            if let project = projects?.first(where: { $0.id == id }) {
                MacProjectDetail(installation: installation, project: project, projects: visible ?? [], actions: actions,
                                 openProject: { selection = .project($0) })
                    .id(project.id)
            } else {
                ScreenMessage(title: "Not found", detail: "This project is gone, or in another workspace.")
            }
        case .servers:
            NavigationStack { ServersScreen() }
        case .node(let id):
            NavigationStack { NodeScreen(nodeID: id) }
        case .agents:
            NavigationStack { AgentsScreen() }
        case .projects, .none:
            MacProjectsPage(installation: installation, projects: visible, createdAt: createdAt, failure: failure,
                            elsewhere: !(projects ?? []).isEmpty,
                            open: { selection = .project($0.id) },
                            openService: { p, s in actions.openProject(p.id, s) },
                            openWindow: { openWindow(id: "project", value: MacProjectRef(installationID: installation.id, projectID: $0.id)) },
                            newProject: { newProject = InstallationNewRequest() },
                            toggleStar: toggleStar,
                            retry: { Task { await load() } },
                            notices: AnyView(HomeNotices(refresh: loads, openSettings: { actions.settings($0) }, openStep: { welcome = $0 })))
        }
    }

    private func load() async {
        do {
            let loaded: [HomeProjectRow] = try await installation.client().get("/projects")
            workspaceOf = Dictionary(loaded.compactMap { row in row.workspaceId.map { (row.summary.id, $0) } }, uniquingKeysWith: { a, _ in a })
            projects = loaded.map(\.summary)
            createdAt = Dictionary(loaded.compactMap { row in row.createdAt.map { (row.summary.id, $0) } }, uniquingKeysWith: { a, _ in a })
            failure = nil
            loads += 1
        } catch let error as APIError where error.signedOut {
            model.forget(installation.id)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if projects == nil { failure = error.localizedDescription }
        }
    }

    private func toggleStar(_ project: ProjectSummary) {
        guard let index = projects?.firstIndex(where: { $0.id == project.id }) else { return }
        let on = !(project.favorite ?? false)
        withAnimation(.snappy) { projects?[index].favorite = on }
        Task {
            do {
                let path = "/projects/\(project.id.uuidString)/favorite"
                if on { try await installation.client().put(path) } else { try await installation.client().delete(path) }
            } catch {
                if let index = projects?.firstIndex(where: { $0.id == project.id }) {
                    withAnimation(.snappy) { projects?[index].favorite = !on }
                }
            }
        }
    }

    /// A notification, a link or the palette names a project here: show it. The project takes the
    /// rest of the way (its environment, service, tab).
    private func follow() {
        guard let destination = model.destination, destination.installationID == installation.id, inFront else { return }
        guard let id = destination.projectID else { model.destination = nil; selection = .projects; return }
        guard let projects else { return }
        guard projects.contains(where: { $0.id == id }) else { model.destination = nil; return }
        if let workspace = workspaceOf[id], workspace != session.workspace?.id { session.workspaceID = workspace }
        selection = .project(id)
    }

    /// A dashboard address for this installation: its place.
    private func followDashboard() {
        guard let link = links.dashboard, link.installationID == installation.id, inFront else { return }
        links.dashboard = nil
        switch link.place {
        case .projects: selection = .projects
        case .servers: selection = .servers
        case .node(let id): selection = .node(id)
        case .agents: selection = .agents
        case .settings(let pane):
            if let pane { MacSettingsState.shared.pane = .pane(pane) }
            selection = .settings
        case .project(let destination, let section, let settings):
            if let project = destination.projectID, section != .architecture || settings != nil {
                links.section = (project, section, settings, link.logsQuery)
            }
            if let service = destination.serviceID, let asked = link.serviceSection {
                links.serviceSection = (service, asked)
            }
            model.open(destination)
        }
    }

    private func open(_ created: HomeCreated) async {
        await load()
        if let note = created.note { toast = Toast(text: note, failed: created.failed) }
        model.destination = Destination(installationID: installation.id, projectID: created.projectID,
                                        environmentID: created.environmentID, serviceID: created.serviceID)
    }
}

extension NSWindow {
    /// Holds the window's sidebar between these widths. SwiftUI hands the column's range to the
    /// split view it makes, but a drag still went past it: the sidebar's pane gets the two widths
    /// as constraints of its own, once.
    func limitSidebar(min: CGFloat, max: CGFloat) {
        func split(in view: NSView) -> NSSplitView? {
            if let s = view as? NSSplitView, s.isVertical, s.arrangedSubviews.count >= 2 { return s }
            return view.subviews.lazy.compactMap(split).first
        }
        guard let content = contentView, let splitView = split(in: content),
              let sidebar = splitView.arrangedSubviews.first else { return }
        let id = "servera.sidebar.width"
        guard !sidebar.constraints.contains(where: { $0.identifier == id }) else { return }
        let low = sidebar.widthAnchor.constraint(greaterThanOrEqualToConstant: min)
        let high = sidebar.widthAnchor.constraint(lessThanOrEqualToConstant: max)
        for c in [low, high] {
            c.identifier = id
            // Below required, so hiding the sidebar can still take it to nothing.
            c.priority = .init(999)
            c.isActive = true
        }
    }
}
