import SwiftUI

/// The dashboard's Projects page in the main window: the notices for the installation's
/// administrator, then the workspace's projects as cards, favourites first, in as many columns as
/// the window holds.
struct MacProjectsView: View {
    let installation: Installation
    let projects: [ProjectSummary]?
    let all: [ProjectSummary]?
    let failure: String?
    let loads: Int
    let open: (ProjectSummary) -> Void
    let openWindow: (ProjectSummary) -> Void
    let newProject: () -> Void
    let openStep: (HomeWelcomeStep) -> Void
    let toggleStar: (ProjectSummary) -> Void
    let retry: () -> Void
    let openNode: (UUID) -> Void
    @Environment(AppModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(Session.self) private var session
    @State private var query = ""

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, 32)
                .padding(.bottom, 32)
                .frame(maxWidth: 1320)
                .frame(maxWidth: .infinity)
        }
        .background(Theme.bg)
        .searchable(text: $query, placement: .toolbar, prompt: "Filter projects")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                HomeStatusButton(installation: installation, projects: all,
                                 openProject: { project, service in
                                     model.destination = Destination(installationID: installation.id, projectID: project.id, serviceID: service)
                                 },
                                 openNode: openNode)
                    .fixedSize()
            }
            ToolbarItem(placement: .primaryAction) {
                Button("New Project", systemImage: "plus", action: newProject)
                    .help("New Project (⇧⌘N)")
                    .accessibilityIdentifier("new-project")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        HomeNotices(refresh: loads, openSettings: { router.openSettings($0) }, openStep: openStep)
            .padding(.top, 20)
        if let projects {
            header(count: projects.count, failing: projects.filter { $0.failing > 0 }.count)
            if projects.isEmpty {
                let elsewhere = !(all ?? []).isEmpty
                ScreenMessage(title: elsewhere ? "\(session.workspace?.name ?? "This workspace") has no projects yet" : "Put your first app online",
                              detail: elsewhere ? "Start one here, or move a project in from its settings." : "A project holds an app and everything it needs.",
                              action: ("New Project", newProject))
                    .padding(.top, 80)
            } else {
                let shown = filtered(projects)
                let starred = shown.filter { $0.favorite == true }
                let others = shown.filter { $0.favorite != true }
                if shown.isEmpty {
                    ScreenMessage(title: "No match", detail: "No project is named like “\(query)”.")
                        .padding(.top, 80)
                } else if starred.isEmpty || others.isEmpty {
                    grid(shown)
                } else {
                    group("Favorites", starred)
                    group("Projects", others).padding(.top, 28)
                }
            }
        } else if let failure {
            header(count: nil, failing: 0)
            ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", retry))
                .padding(.top, 80)
        } else {
            header(count: nil, failing: 0)
            columns { ForEach(0..<6, id: \.self) { _ in ProjectCardSkeleton() } }
        }
    }

    private func header(count: Int?, failing: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Projects")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(Theme.fg)
            if let count {
                Text("\(count)")
                    .font(.title.weight(.medium))
                    .foregroundStyle(Theme.fgSubtle)
            }
            Spacer()
            if failing > 0 {
                HStack(spacing: 6) {
                    Circle().fill(Theme.danger).frame(width: 7, height: 7)
                    Text("\(failing) failing")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.fgMuted)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    private func group(_ title: String, _ projects: [ProjectSummary]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.fgMuted)
                .padding(.horizontal, 4)
            grid(projects)
        }
    }

    private func grid(_ projects: [ProjectSummary]) -> some View {
        columns {
            ForEach(projects) { project in
                MacProjectCardButton(project: project, installation: installation,
                                     open: { open(project) }, openWindow: { openWindow(project) },
                                     toggleStar: { toggleStar(project) })
            }
        }
    }

    private func columns<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 20, alignment: .top)], spacing: 20, content: content)
    }

    private func filtered(_ projects: [ProjectSummary]) -> [ProjectSummary] {
        let sorted = projects.sorted { $0.lastActivity > $1.lastActivity }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.name.localizedCaseInsensitiveContains(q) || ($0.description ?? "").localizedCaseInsensitiveContains(q) }
    }
}

/// A project card that lifts under the pointer, opens on a click (⌘-click in its own window) and
/// has the sidebar's menu on a right click.
struct MacProjectCardButton: View {
    let project: ProjectSummary
    let installation: Installation
    let open: () -> Void
    let openWindow: () -> Void
    let toggleStar: () -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            if NSEvent.modifierFlags.contains(.command) { openWindow() } else { open() }
        } label: {
            ProjectCard(project: project, installation: installation, onStar: toggleStar)
                .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.borderStrong, lineWidth: hovering ? 1 : 0))
                .shadow(color: .black.opacity(hovering ? 0.10 : 0), radius: 14, y: 6)
                .offset(y: hovering ? -2 : 0)
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.18), value: hovering)
        .contextMenu {
            Button("Open", action: open)
            Button("Open in New Window", action: openWindow)
            Divider()
            Button(project.favorite == true ? "Remove from Favorites" : "Add to Favorites", action: toggleStar)
            Button("Copy Link") {
                UIPasteboard.general.string = Destination(installationID: installation.id, projectID: project.id).url.absoluteString
            }
        }
    }
}
