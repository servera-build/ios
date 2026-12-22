import SwiftUI

/// A project's settings: the words of its panes, and the one in view. On a phone the words are a
/// page, and each pane opens from it.
struct ProjectSettingsPage: View {
    let project: ProjectModel
    let pane: ProjectPane?
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(\.isWide) private var wide

    var body: some View {
        // Variables hold secrets: whoever only looks does not see them, and has no pane for them.
        let looks = session.role(in: project) == "viewer"
        SettingsFrame(ProjectPane.allCases.filter { $0 != .variables || !looks }.map { ($0, $0.label) }, selection: Binding(
            get: { wide ? pane : nil },
            set: { pane in route.go { $0.projectPane = pane } })) { ProjectPaneContent(project: project, pane: $0) }
    }
}

/// A pane as a page of its own: a phone's.
struct ProjectPanePage: View {
    let project: ProjectModel
    let pane: ProjectPane
    var body: some View {
        Page { ProjectPaneContent(project: project, pane: pane) }
            // Opened by a link, the project's page under it may not have been drawn.
            .task { if project.project == nil { await project.load() } }
    }
}

private struct ProjectPaneContent: View {
    let project: ProjectModel
    let pane: ProjectPane
    @Environment(Session.self) private var session

    var body: some View {
        Group {
            if project.project == nil, let failure = project.failure {
                PageError(failure) { await project.load() }
            } else if project.project == nil || session.user == nil {
                SkeletonRows(3)
            } else {
                content
            }
        }
        .task {
            // What may be changed here depends on who is signed in: that is asked until it is known.
            while session.user == nil, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if session.user == nil { await session.load() }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch pane {
        case .general: ProjectGeneralPane(project: project)
        case .variables:
            if session.role(in: project) == "viewer" {
                EmptyState("Variables are for people who deploy", text: "Ask an admin of this workspace to let you.") {}
            } else {
                SharedVariablesPane(project: project)
            }
        case .environments: EnvironmentsPane(project: project)
        case .access: AccessPane(project: project)
        case .webhooks: WebhooksPane(project: project)
        }
    }
}

/// The Variables section from before the new design, until it is rebuilt.
struct OldProjectPane: View {
    enum Section { case variables }
    let project: ProjectModel
    let sections: [Section]
    @Environment(InstallationModel.self) private var model

    var body: some View {
        if let context = project.context(model.project(project.id)) {
            ProjSharedVariablesSection(context: context, environments: project.environments)
        }
    }
}

/// An old section's title.
struct ProjSectionHeader: View {
    let title: String
    var info: String?
    var body: some View { Text(title).type(.heading, .semibold).foregroundStyle(.fg) }
}
