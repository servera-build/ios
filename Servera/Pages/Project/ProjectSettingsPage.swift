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
            .modifier(LeadsToGroup())
    }
}

/// A pane as a page of its own: a phone's.
struct ProjectPanePage: View {
    let project: ProjectModel
    let pane: ProjectPane
    var body: some View {
        Group { if project.gone { GoneProject() } else { Page { ProjectPaneContent(project: project, pane: pane) } } }
            .modifier(LeadsToGroup())
            // Opened by a link, the project's page under it may not have been drawn.
            .task { if project.project == nil { await project.load() } }
    }
}

/// Brings a group into view that something led to. It stays there while those above it get their rows,
/// until somebody scrolls.
private struct LeadsToGroup: ViewModifier {
    @Environment(Route.self) private var route

    func body(content: Content) -> some View {
        let group = route.place.distance == 1 ? route.place.section.flatMap(ProjectGroup.init(address:)) : nil
        ScrollViewReader { page in
            content
                .onScrollPhaseChange { _, phase in if group != nil, phase == .tracking || phase == .interacting { route.settle { $0.section = nil } } }
                .task(id: group) {
                    guard let group else { return }
                    for _ in 0..<16 {
                        page.scrollTo(group, anchor: .top)
                        try? await Task.sleep(for: .milliseconds(200))
                        if Task.isCancelled { return }
                    }
                    route.settle { $0.section = nil }
                }
        }
    }
}

/// A group whose rows are not read yet, or cannot be: the rest of the page does without it.
struct GroupWaits: View {
    let title: String
    let failure: String?
    let retry: () async -> Void

    var body: some View {
        Pane(title) {
            if let failure {
                UnreadRow("\(title) cannot be read", failure, retry: retry)
            } else {
                Skeleton(width: 128, height: 12).padding(.horizontal, 20).frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
            }
        }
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
        case .general:
            ProjectGeneralPane(project: project) {
                EnvironmentsPane(project: project).id(ProjectGroup.environments)
                ProjectTokens(project: project).id(ProjectGroup.tokens)
                WebhooksPane(project: project).id(ProjectGroup.webhooks)
            }
        case .variables:
            if session.role(in: project) == "viewer" {
                EmptyState("Viewers cannot open this") {}
            } else {
                SharedVariablesPane(project: project)
            }
        }
    }
}
