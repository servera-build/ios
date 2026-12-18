import SwiftUI

/// Where the main window is: every project of the workspace, one project, the servers, the agents.
enum MacNav: Hashable {
    case projects
    case project(UUID)
    case servers
    case node(UUID)
    case agents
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

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            MacSidebar(installation: installation, projects: visible, all: projects, workspaceOf: workspaceOf,
                       selection: $selection,
                       onNewProject: { newProject = InstallationNewRequest() },
                       onNewWorkspace: { addingWorkspace = true },
                       onConnectAnother: { addingAnother = true },
                       onUnpair: { confirmUnpair = true },
                       onShortcuts: { showingShortcuts = true },
                       onToast: { toast = $0 },
                       toggleStar: toggleStar)
                .navigationSplitViewColumnWidth(min: 220, ideal: 256, max: 340)
        } detail: {
            detail
        }
        .navigationTitle(title)
        .toast($toast)
        .macMenus(main: MacMainFocus(
            showProjects: { selection = .projects },
            showServers: session.isAdmin ? { selection = .servers } : nil,
            showAgents: { selection = .agents },
            newProject: { newProject = InstallationNewRequest() },
            refresh: { Task { await load() } },
            search: { searching = true },
            openLink: { openingLink = true },
            shortcuts: { showingShortcuts = true }))
        .sheet(isPresented: $openingLink) { MacOpenLinkSheet() }
        .background(MacWindowReader { found in
            window = found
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
        .sheet(isPresented: $searching) {
            MacGlobalPalette(installation: installation, projects: visible ?? [], isAdmin: session.isAdmin,
                             go: { selection = $0 },
                             newProject: { newProject = InstallationNewRequest(start: $0) },
                             openSettings: { openWindow.settings() })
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
        .sheet(item: $newProject) { request in
            HomeNewProjectSheet(installation: installation, workspaceID: session.workspace?.id, start: request.start) { created in
                newProject = nil
                Task { await open(created) }
            }
            .frame(minWidth: 640, idealWidth: 720, minHeight: 640, idealHeight: 760)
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
        default: session.workspace?.name ?? installation.title
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .project(let id):
            if let project = projects?.first(where: { $0.id == id }) {
                MacProjectDetail(installation: installation, project: project)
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
            MacProjectsView(installation: installation, projects: visible, all: projects, createdAt: createdAt, failure: failure, loads: loads,
                            open: { selection = .project($0.id) },
                            openWindow: { openWindow(id: "project", value: MacProjectRef(installationID: installation.id, projectID: $0.id)) },
                            newProject: { newProject = InstallationNewRequest() },
                            openStep: { welcome = $0 },
                            toggleStar: toggleStar,
                            retry: { Task { await load() } },
                            openNode: { _ in selection = .servers },
                            search: { searching = true })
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
            MacSettingsState.shared.pane = pane.map(MacSettingsItem.pane)
            openWindow.settings()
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

/// The sidebar: the workspace on top, every project of it (favourites first), the installation's
/// places, and who is signed in at the foot.
struct MacSidebar: View {
    let installation: Installation
    let projects: [ProjectSummary]?
    let all: [ProjectSummary]?
    let workspaceOf: [UUID: UUID]
    @Binding var selection: MacNav?
    let onNewProject: () -> Void
    let onNewWorkspace: () -> Void
    let onConnectAnother: () -> Void
    let onUnpair: () -> Void
    let onShortcuts: () -> Void
    let onToast: (Toast) -> Void
    let toggleStar: (ProjectSummary) -> Void
    @Environment(AppModel.self) private var model
    @Environment(Session.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.openWindow) private var openWindow

    private var sorted: [ProjectSummary] { (projects ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }

    var body: some View {
        List {
            Section {
                navRow(.projects, "Projects", "square.grid.2x2", badge: projects?.count)
                if session.isAdmin { navRow(.servers, "Servers", "server.rack", alsoFor: { if case .node = $0 { true } else { false } }) }
                navRow(.agents, "Agents", "sparkles")
            }
            let favorites = sorted.filter { $0.favorite == true }
            if !favorites.isEmpty {
                Section("Favorites") {
                    ForEach(favorites) { row($0) }
                }
            }
            Section {
                ForEach(sorted.filter { $0.favorite != true }) { row($0) }
            } header: {
                HStack {
                    Text("Projects")
                    Spacer()
                    Button("New Project", systemImage: "plus", action: onNewProject)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Theme.fgMuted)
                        .help("New Project (⇧⌘N)")
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            HomeWorkspaceMenu(installation: installation, counts: counts,
                              onConnectAnother: onConnectAnother,
                              onNewWorkspace: onNewWorkspace,
                              onWorkspaceSettings: { router.openSettings(session.isWorkspaceAdmin ? .workspace : .members) },
                              onToast: onToast)
                .menuStyle(.button)
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { account }
    }

    private var counts: [UUID: Int]? {
        guard all != nil else { return nil }
        return workspaceOf.values.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    /// A place in the sidebar, highlighted as the dashboard's side list highlights it.
    private func navRow(_ nav: MacNav, _ title: String, _ icon: String, badge: Int? = nil,
                        alsoFor: (MacNav) -> Bool = { _ in false }) -> some View {
        MacSidebarRow(selected: selection == nav || selection.map(alsoFor) == true, action: { selection = nav }) {
            Image(systemName: icon).foregroundStyle(Theme.fgMuted).frame(width: 20)
            Text(title).foregroundStyle(Theme.fg)
            Spacer(minLength: 4)
            if let badge { Text("\(badge)").font(.caption).monospacedDigit().foregroundStyle(Theme.fgSubtle) }
        }
    }

    private func row(_ project: ProjectSummary) -> some View {
        MacSidebarRow(selected: selection == .project(project.id), action: { selection = .project(project.id) }) {
            ProjectLogo(address: project.logo, installation: installation, size: 20)
            Text(project.name).foregroundStyle(Theme.fg).lineLimit(1)
            Spacer(minLength: 4)
            if project.failing > 0 {
                Circle().fill(Theme.danger).frame(width: 7, height: 7)
                    .help("\(project.failing) failing")
            } else if project.deploying > 0 {
                ProgressView().controlSize(.mini)
                    .help("Deploying")
            }
        }
        .contextMenu {
            Button("Open in New Window") {
                openWindow(id: "project", value: MacProjectRef(installationID: installation.id, projectID: project.id))
            }
            Button(project.favorite == true ? "Remove from Favorites" : "Add to Favorites") { toggleStar(project) }
            Divider()
            Button("Copy Link") {
                UIPasteboard.general.string = Destination(installationID: installation.id, projectID: project.id).url.absoluteString
            }
        }
    }

    private var account: some View {
        Menu {
            Section("\(installation.userName) · \(installation.userEmail)") {
                if model.installations.count > 1 {
                    ForEach(model.installations) { other in
                        Button {
                            model.select(other.id)
                        } label: {
                            if other.id == installation.id { Label(other.title, systemImage: "checkmark") } else { Text(other.title) }
                        }
                    }
                    Divider()
                }
                Button("Connect Another Installation…", systemImage: "plus", action: onConnectAnother)
            }
            Section {
                Picker(selection: Binding(get: { MacAppearance.current }, set: { MacAppearance.current = $0 })) {
                    ForEach(MacAppearance.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Appearance", systemImage: "circle.lefthalf.filled")
                }
                .pickerStyle(.menu)
                Button("Keyboard Shortcuts", systemImage: "keyboard", action: onShortcuts)
                Button("Settings…", systemImage: "gearshape") { openWindow.settings() }
            }
            Section {
                Button(installation.isDemo ? "Leave Demo" : "Sign Out…", systemImage: "rectangle.portrait.and.arrow.right",
                       role: .destructive, action: onUnpair)
            }
        } label: {
            HStack(spacing: 10) {
                Text(String(installation.userName.prefix(1)).uppercased())
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accentFg)
                    .frame(width: 26, height: 26)
                    .background(Theme.accent, in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(installation.userName).font(.callout.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                    Text(installation.title).font(.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
            }
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityLabel("Account")
        .accessibilityIdentifier("account-menu")
    }
}

/// A sidebar row: the dashboard's quiet highlight for the place in view, a lighter one under the
/// pointer, rather than the system's accent.
struct MacSidebarRow<Content: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { content }
                .font(.body)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(selected ? Theme.surface3 : hovering ? Theme.surface2 : .clear, in: .rect(cornerRadius: 7))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .listRowInsets(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
