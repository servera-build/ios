import SwiftUI

/// What a project's screens share: where they are, and the environment in view.
struct ProjectContext {
    let installation: Installation
    let project: ProjectSummary
    let environmentID: UUID
    var client: APIClient { installation.client() }
    var environments: [EnvironmentSummary] { project.environments ?? [] }
    var environment: EnvironmentSummary? { environments.first { $0.id == environmentID } }
    var query: [String: String] { ["environment": environmentID.uuidString] }
}

/// A project, as the dashboard's project layout: its bar names it and its environment, and its
/// rail (Architecture, Observability, Logs, Settings) is the system's tab bar, as the dashboard
/// shows it on a phone.
struct ProjectScreen: View {
    let installation: Installation
    @State private var project: ProjectSummary
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss

    init(installation: Installation, project: ProjectSummary) {
        self.installation = installation
        _project = State(initialValue: project)
    }
    @State private var environmentID: UUID?
    @State private var section: Section = .architecture

    enum Section: Hashable { case architecture, observability, logs, settings }

    private var environments: [EnvironmentSummary] { project.environments ?? [] }
    private var environment: EnvironmentSummary? { environments.first { $0.id == environmentID } }

    var body: some View {
        TabView(selection: $section) {
            Tab("Architecture", systemImage: "square.3.layers.3d", value: Section.architecture) {
                ProjectView(installation: installation, project: project, environmentID: $environmentID)
            }
            Tab("Observability", systemImage: "chart.xyaxis.line", value: Section.observability) {
                if let context { ObservabilityScreen(context: context) }
            }
            Tab("Logs", systemImage: "text.alignleft", value: Section.logs) {
                if let context { ProjectLogsScreen(context: context) }
            }
            Tab("Settings", systemImage: "gearshape", value: Section.settings) {
                if let context { ProjectSettingsScreen(context: context) }
            }
        }
        .tabViewStyle(.tabBarOnly)
        .tint(Theme.fg)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Projects", systemImage: "chevron.left") { dismiss() }
                    .accessibilityIdentifier("project-back")
            }
            // Where the dashboard has it: at the start of the bar, after the way back.
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarLeading) { breadcrumb }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) { breadcrumb }
            }
            if let context {
                ToolbarItem(placement: .topBarTrailing) { ProjectActions(context: context) }
            }
        }
        .onChange(of: model.destination) { if model.destination?.projectID == project.id { section = .architecture } }
        .task(id: project.id) {
            // The name, logo and environments change from Settings and the dashboard: keep them current.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                await reloadProject()
            }
        }
        .task {
            if environmentID == nil {
                let wanted = model.destination?.projectID == project.id ? model.destination?.environmentID : nil
                environmentID = wanted ?? environments.first { $0.name == "production" }?.id ?? environments.first?.id
            }
        }
    }

    private var context: ProjectContext? {
        environmentID.map { ProjectContext(installation: installation, project: project, environmentID: $0) }
    }

    private func reloadProject() async {
        let list: [ProjectSummary]? = try? await installation.client().get("/projects")
        if let fresh = list?.first(where: { $0.id == project.id }) { project = fresh }
    }

    /// "logo name / environment", as the dashboard's bar names a project, the environment a menu with
    /// new environments and syncing. A narrow bar, which also holds the project's buttons, puts the
    /// environment under the name.
    @ViewBuilder
    private var breadcrumb: some View {
        if sizeClass == .compact {
            if let context {
                // The name and the environment in one button: they line up, and the whole is the menu.
                ProjEnvironmentMenu(context: context, environmentID: $environmentID, reload: { await reloadProject() },
                                    compact: true, title: project.name)
                    .frame(maxWidth: 170, alignment: .leading)
            } else {
                Text(project.name).font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg).lineLimit(1)
            }
        } else {
            HStack(spacing: 8) {
                ProjectLogo(address: project.logo, installation: installation, size: 22)
                Text(project.name)
                    .font(.ui.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                if let context {
                    Text("/").foregroundStyle(Theme.fgSubtle)
                    ProjEnvironmentMenu(context: context, environmentID: $environmentID, reload: { await reloadProject() })
                }
            }
            .lineLimit(1)
        }
    }
}
