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
    let project: ProjectSummary
    @Environment(AppModel.self) private var model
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
        .tint(Theme.fg)
        // The project has its own bar: the app's tabs step aside while it is open.
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) { breadcrumb }
            if let context {
                ToolbarItem(placement: .topBarTrailing) { ProjectActions(context: context) }
            }
        }
        .onChange(of: model.destination) { if model.destination?.projectID == project.id { section = .architecture } }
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

    /// "logo name / environment", as the dashboard's bar names a project; the environment is a menu.
    private var breadcrumb: some View {
        HStack(spacing: 8) {
            ProjectLogo(address: project.logo, installation: installation, size: 22)
            Text(project.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            if let environment {
                Text("/").foregroundStyle(Theme.fgSubtle)
                if environments.count > 1 {
                    Menu {
                        Picker("Environment", selection: $environmentID) {
                            ForEach(environments) { env in
                                Text(env.name).tag(Optional(env.id))
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(environment.name)
                            Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                    }
                } else {
                    Text(environment.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                }
            }
        }
        .lineLimit(1)
    }
}
