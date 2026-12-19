import SwiftUI

/// A project in a Mac window, as the dashboard's project layout (ProjectLayout.tsx): a bar names
/// the project and its environment, a rail leads to its places (Architecture, Observability, Logs,
/// Settings), and the place sits in a framed panel.
struct MacProjectDetail: View {
    let installation: Installation
    /// The workspace's projects, for the bar's picker.
    var projects: [ProjectSummary] = []
    var actions = MacShellActions()
    @Environment(\.macProjectBarHeld) private var barHeld
    var openProject: (UUID) -> Void = { _ in }
    @State private var project: ProjectSummary
    @State private var environmentList: [ProjEnvironment] = []
    @Environment(AppModel.self) private var model
    @Environment(TermSessions.self) private var terminals
    @Environment(LiveChanges.self) private var live
    @State private var environmentID: UUID?
    @State private var commands = MacProjectCommands()
    /// The settings section a dashboard address asked for.
    @State private var settingsStart: ProjSettingsSection?
    /// The search the project's Logs opens with (a service's "Open in the project's Logs").
    @State private var logsQuery: String?
    @State private var composeNote: Toast?
    /// The canvas's height, the most the move's panel over it may take.
    @State private var canvasHeight: CGFloat = 0
    @State private var links = MacLinks.shared

    init(installation: Installation, project: ProjectSummary, projects: [ProjectSummary] = [],
         actions: MacShellActions = MacShellActions(), openProject: @escaping (UUID) -> Void = { _ in }) {
        self.installation = installation
        self.projects = projects
        self.actions = actions
        self.openProject = openProject
        _project = State(initialValue: project)
    }

    private var environments: [EnvironmentSummary] { project.environments ?? [] }

    private var context: ProjectContext? {
        environmentID.map { ProjectContext(installation: installation, project: project, environmentID: $0) }
    }

    var body: some View {
        // ProjectLayout.tsx: the bar and the rail on the window's chrome (bg-subtle), the place in a
        // panel with rounded corners, a border and 8 points of chrome to its right and below.
        HStack(spacing: 0) {
            MacProjectRail(selection: $commands.section) {
                MacAccountRow(installation: installation, actions: actions, compact: true)
            }
            sectionContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DS.bg)
                .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
                .shadow(color: .black.opacity(0.02), radius: 0, y: 1)
                .padding(.trailing, 8).padding(.bottom, 8)
        }
            .frame(minWidth: 640, minHeight: 480)
            .navigationTitle(project.name)
            .toolbar(removing: .title)
            .toolbar { projectToolbar }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .background(DS.bgSubtle.ignoresSafeArea())
        .macMenus(project: commands)
        // Names ⌘1–⌘4 in the View menu after the project's sections.
        .focusedSceneValue(\.macInProject, true)
        // The add menu's forms (repository, image, function, cron, database, template), shown from
        // the content: a sheet on a toolbar item does not show on the Mac.
        .background {
            if let context {
                ZStack {
                    ProjAddMenu(context: context, canvas: nil, reload: {}, presents: true)
                    // The bar's panels (activity, attention, notifications, webhooks, the move).
                    ProjectActions(context: context, presents: true)
                    ProjEnvironmentMenu(context: context, environmentID: $environmentID, reload: { await reloadProject() }, presents: true)
                }
                    .hidden()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        // The Compose import is a page of its own (ComposeImportPage.tsx), over the project.
        .overlay {
            if commands.composeContent != nil, let context {
                MacComposeSheet(context: context, content: commands.composeContent ?? "",
                                close: { commands.composeContent = nil }) { created in
                    commands.composeContent = nil
                    if let note = created.note { composeNote = Toast(text: note, failed: created.failed) }
                }
                .transition(.opacity)
            }
        }
        .toast($composeNote)
        .macPalette(isPresented: $commands.palette) {
            if let context {
                MacCommandPalette(context: context, commands: commands, addOnly: commands.paletteAddOnly,
                                  switchEnvironment: { environmentID = $0 })
            }
        }
        .onChange(of: model.destination) {
            if model.destination?.projectID == project.id, links.section?.project != project.id { commands.section = .architecture }
        }
        .onChange(of: links.section?.project, initial: true) {
            guard let asked = links.section, asked.project == project.id else { return }
            links.section = nil
            settingsStart = asked.settings
            logsQuery = asked.query
            commands.section = asked.section
        }
        .onDisappear { terminals.closeAll() }
        .task(id: project.id) {
            while !Task.isCancelled {
                if let detail = try? await installation.client().projDetail(project.id) { environmentList = detail.environments }
                await LiveChanges.wait(live, seconds: 15, project: project.id)
                await reloadProject()
            }
        }
        // Outermost, so the toolbar's add menu reads it too.
        .environment(commands)
        .task {
            #if DEBUG
            if let s = MacDebug.section, let section = MacProjectSection.allCases.first(where: { $0.rawValue.lowercased() == s }) {
                commands.section = section
            }
            if let sheet = UserDefaults.standard.string(forKey: "macEnvSheet") {
                try? await Task.sleep(for: .seconds(1.5))
                commands.environmentSheet = sheet
            }
            if let compose = UserDefaults.standard.string(forKey: "macCompose") {
                try? await Task.sleep(for: .seconds(1.5))
                commands.composeContent = compose.replacingOccurrences(of: "\\n", with: "\n")
            }
            if let p = MacDebug.palette {
                try? await Task.sleep(for: .seconds(1.5))
                commands.showPalette(addOnly: p == "add")
            }
            #endif
            if environmentID == nil {
                let wanted = model.destination?.projectID == project.id ? model.destination?.environmentID : nil
                environmentID = wanted ?? environments.first { $0.name == "production" }?.id ?? environments.first?.id
            }
        }
    }

    /// Where a folder dropped on the canvas goes: the environment in view.
    private var dropPlace: MacDropPlace {
        let env = environments.first { $0.id == environmentID }
        return .project(id: project.id, name: project.name, environmentID: environmentID ?? UUID(), environmentName: env?.name ?? "this environment")
    }

    /// A Compose file dropped on the canvas: its services, imported here.
    private func composeDropped(_ url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= 256 * 1024, let text = String(data: data, encoding: .utf8) else {
            composeNote = Toast(text: "The file could not be read, or is larger than 256 KiB", failed: true)
            return false
        }
        commands.composeContent = text
        return true
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch commands.section {
        case .architecture:
            ProjectView(installation: installation, project: project, environmentID: $environmentID)
                // A move from Railway under way: its steps over the canvas's top left (MigrationPanel.tsx).
                .overlay(alignment: .topLeading) {
                    if let context {
                        MacMigrationPanel(context: context, maxHeight: canvasHeight - 24)
                            .id(context.environmentID)
                            .padding(12)
                            // Only the open panel takes room; folded into its pill, the canvas is whole.
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                                commands.canvasLeadingInset = width > 200 ? width : 0
                            }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { canvasHeight = $0 }
                // A folder or a zip dropped on the canvas adds to this project (ADR 0083); a Compose
                // file imports its services here (ProjectCanvas.tsx).
                .macFolderDrop(installation: installation, place: dropPlace, otherFile: composeDropped, opened: { _ in })
        case .observability:
            if let context { NavigationStack { ObservabilityScreen(context: context) } }
        case .logs:
            if let context { NavigationStack { ProjLogsView(context: context, initialQuery: logsQuery ?? "").id(logsQuery) } }
        case .settings:
            if let context { NavigationStack { ProjectSettingsScreen(context: context, start: settingsStart).id(settingsStart) } }
        }
    }

    /// The project's toolbar, a Mac toolbar in the dashboard's look: the project and environment
    /// pickers on the leading side, and the project's buttons, Find (⌘K) and Add on the trailing
    /// side. No glass behind the items. The sections are the rail beside the page.
    @ToolbarContentBuilder
    private var projectToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            // The mark leads home, a line, then the project and its environment (ProjectLayout.tsx).
            HStack(spacing: 0) {
                MacProjectHomeButton(action: actions.home)
                DS.borderStrong.frame(width: 1, height: 20).padding(.horizontal, 8)
            MacProjectPickers(installation: installation, project: project, projects: projects.isEmpty ? [project] : projects,
                              environmentID: $environmentID, environments: environmentList,
                              newProject: actions.newProject, openProject: openProject)
            }
            .opacity(barHeld ? 0 : 1)
        }
        .sharedBackgroundVisibility(.hidden)
        // The project's buttons at the trailing edge, as the sections in the middle used to keep them.
        ToolbarSpacer(.flexible)
        if let context {
            ToolbarItem(placement: .primaryAction) {
                MacProjectBarButtons(context: context)
                    .accessibilityElement(children: .contain)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 6) {
                    Button { commands.showPalette(addOnly: false) } label: {
                        HStack(spacing: 4) {
                            Text("Find")
                            DSKbd("⌘K").padding(.leading, 4)
                        }
                    }
                    .buttonStyle(.ds(.ghost, size: .sm, icon: .search))
                    .help("Go to a service, or add one (⌘K)")
                    Button("Add") { commands.showPalette(addOnly: true) }
                        .buttonStyle(.ds(.primary, size: .sm, icon: .plus))
                        .help("Add an app, database or bucket (⌘N)")
                }
                .padding(.trailing, 6)
                .accessibilityElement(children: .contain)
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }

    private func reloadProject() async {
        let list: [ProjectSummary]? = try? await installation.client().get("/projects")
        if let fresh = list?.first(where: { $0.id == project.id }) { project = fresh }
    }
}

/// A project in a window of its own: the project's installation, its scope, and its detail.
struct MacProjectWindow: View {
    let ref: MacProjectRef
    @Environment(AppModel.self) private var model

    var body: some View {
        if let installation = model.installations.first(where: { $0.id == ref.installationID }) {
            MacInstallationScope(installation: installation) {
                MacProjectLoader(installation: installation, projectID: ref.projectID)
            }
            .macWindowRoot()
        } else {
            ScreenMessage(title: "Not connected", detail: "This Mac is no longer paired with the project's installation.")
                .frame(minWidth: 480, minHeight: 320)
        }
    }
}

private struct MacProjectLoader: View {
    let installation: Installation
    let projectID: UUID
    @State private var project: ProjectSummary?
    @State private var all: [ProjectSummary] = []
    @State private var failure: String?
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let project {
                MacProjectDetail(installation: installation, project: project,
                                 projects: all.filter { $0.workspaceId == project.workspaceId },
                                 actions: MacShellActions(settings: { pane in MacSettingsState.shared.open(pane.map(MacSettingsItem.pane)) },
                                                          home: { MacActive.shared.ensureMain(); NSApp.activate() }),
                                 openProject: { id in if let p = all.first(where: { $0.id == id }) { self.project = p } })
                    .id(project.id)
                    .navigationTitle(project.name)
            } else if let failure {
                ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", { Task { await load() } }))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 720, minHeight: 520)
        .background(Theme.bg)
        .task { await load() }
    }

    private func load() async {
        do {
            let list: [ProjectSummary] = try await installation.client().get("/projects")
            all = list
            if let found = list.first(where: { $0.id == projectID }) { project = found } else { failure = "The project is gone." }
        } catch {
            failure = error.localizedDescription
        }
    }
}
