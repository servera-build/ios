import SwiftUI

/// A project in a Mac window, as the dashboard's project layout: the toolbar names it and its
/// environment, the sections (Architecture, Observability, Logs, Settings) are a segmented control
/// in its middle, and the project's buttons sit at its end. The canvas fills the window, the
/// service open in the dashboard's floating panel on its right.
struct MacProjectDetail: View {
    let installation: Installation
    @State private var project: ProjectSummary
    @Environment(AppModel.self) private var model
    @Environment(TermSessions.self) private var terminals
    @Environment(LiveChanges.self) private var live
    @State private var environmentID: UUID?
    @State private var commands = MacProjectCommands()
    /// A narrow window: the sections show as icons, so the toolbar keeps them.
    @State private var narrow = false
    /// The settings section a dashboard address asked for.
    @State private var settingsStart: ProjSettingsSection?
    /// The search the project's Logs opens with (a service's "Open in the project's Logs").
    @State private var logsQuery: String?
    @State private var composeNote: Toast?
    @State private var links = MacLinks.shared

    init(installation: Installation, project: ProjectSummary) {
        self.installation = installation
        _project = State(initialValue: project)
    }

    private var environments: [EnvironmentSummary] { project.environments ?? [] }

    private var context: ProjectContext? {
        environmentID.map { ProjectContext(installation: installation, project: project, environmentID: $0) }
    }

    var body: some View {
        sectionContent
        .frame(minWidth: 640, minHeight: 480)
        .background(Theme.bg)
        .onGeometryChange(for: Bool.self) { $0.size.width < 1000 } action: { narrow = $0 }
        // The breadcrumb names the project: the window keeps its title for the Window menu only.
        .navigationTitle(project.name)
        .toolbar(removing: .title)
        .macMenus(project: commands)
        .toolbar {
            ToolbarItem(placement: .navigation) { breadcrumb }
            ToolbarItem(placement: .principal) {
                Picker("Section", selection: $commands.section) {
                    ForEach(MacProjectSection.allCases) { section in
                        Label(section.rawValue, systemImage: section.icon).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .modifier(MacSectionLabels(iconOnly: narrow))
                .fixedSize()
                .help("⌘1 to ⌘4")
            }
            if let context {
                ToolbarItem(placement: .primaryAction) {
                    ProjectActions(context: context, presents: false)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Command Palette", systemImage: "command") { commands.showPalette(addOnly: false) }
                        .help("Add an app, database or bucket, or go to a service (⌘K)")
                }
            }
        }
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
        // Its own presenter: the palette's sheet may still be closing when it asks for this one.
        .background {
            Color.clear.sheet(isPresented: Binding(get: { commands.composeContent != nil }, set: { if !$0 { commands.composeContent = nil } })) {
                if let context {
                    MacComposeSheet(context: context, content: commands.composeContent ?? "") { created in
                        commands.composeContent = nil
                        if let note = created.note { composeNote = Toast(text: note, failed: created.failed) }
                    }
                }
            }
        }
        .toast($composeNote)
        .sheet(isPresented: $commands.palette) {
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

    @ViewBuilder
    private var sectionContent: some View {
        switch commands.section {
        case .architecture:
            ProjectView(installation: installation, project: project, environmentID: $environmentID)
                // A Compose file dropped on the canvas imports its services here (ProjectCanvas.tsx).
                .dropDestination(for: URL.self) { urls, _ in
                    guard let url = urls.first else { return false }
                    guard ["yml", "yaml"].contains(url.pathExtension.lowercased()) else {
                        composeNote = Toast(text: "Drop a Compose file (.yml or .yaml) to import its services", failed: true)
                        return false
                    }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url), data.count <= 256 * 1024, let text = String(data: data, encoding: .utf8) else {
                        composeNote = Toast(text: "The file could not be read, or is larger than 256 KiB", failed: true)
                        return false
                    }
                    commands.composeContent = text
                    return true
                }
        case .observability:
            if let context { NavigationStack { ObservabilityScreen(context: context) } }
        case .logs:
            if let context { NavigationStack { ProjLogsView(context: context, initialQuery: logsQuery ?? "").id(logsQuery) } }
        case .settings:
            if let context { NavigationStack { ProjectSettingsScreen(context: context, start: settingsStart).id(settingsStart) } }
        }
    }

    private func reloadProject() async {
        let list: [ProjectSummary]? = try? await installation.client().get("/projects")
        if let fresh = list?.first(where: { $0.id == project.id }) { project = fresh }
    }

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            ProjectLogo(address: project.logo, installation: installation, size: 22)
            Text(project.name)
                .font(.headline)
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            if let context {
                Text("/").foregroundStyle(Theme.fgSubtle)
                ProjEnvironmentMenu(context: context, environmentID: $environmentID, reload: { await reloadProject() }, presents: false)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 6)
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
    @State private var failure: String?

    var body: some View {
        Group {
            if let project {
                MacProjectDetail(installation: installation, project: project)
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
            if let found = list.first(where: { $0.id == projectID }) { project = found } else { failure = "The project is gone." }
        } catch {
            failure = error.localizedDescription
        }
    }
}

private struct MacSectionLabels: ViewModifier {
    let iconOnly: Bool

    func body(content: Content) -> some View {
        if iconOnly { content.labelStyle(.iconOnly) } else { content.labelStyle(.titleOnly) }
    }
}
