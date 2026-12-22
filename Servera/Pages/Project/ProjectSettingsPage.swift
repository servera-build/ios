import SwiftUI

/// A project's settings: the words of its panes, and the one in view. On a phone the words are a
/// page, and each pane opens from it.
struct ProjectSettingsPage: View {
    let project: ProjectModel
    let pane: ProjectPane?
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        SettingsFrame(ProjectPane.allCases.map { ($0, $0.label) }, selection: Binding(
            get: { wide ? pane : nil },
            set: { pane in route.go { $0.projectPane = pane } })) { ProjectPaneContent(project: project, pane: $0) }
    }
}

/// A pane as a page of its own: a phone's.
struct ProjectPanePage: View {
    let project: ProjectModel
    let pane: ProjectPane
    var body: some View { Page { ProjectPaneContent(project: project, pane: pane) } }
}

private struct ProjectPaneContent: View {
    let project: ProjectModel
    let pane: ProjectPane

    var body: some View {
        switch pane {
        case .general: ProjectGeneralPane(project: project)
        case .variables: SharedVariablesPane(project: project)
        case .environments: EnvironmentsPane(project: project)
        case .access: AccessPane(project: project)
        case .webhooks: WebhooksPane(project: project)
        }
    }
}

/// Sections from before the new design, until they are rebuilt.
struct OldProjectPane: View {
    let project: ProjectModel
    let sections: [ProjSettingsSection]
    @Environment(InstallationModel.self) private var model

    var body: some View {
        if let context = project.context(model.project(project.id)) {
            ForEach(sections) { ProjSettingsSectionView(context: context, section: $0).frame(minHeight: 720) }
        }
    }
}
