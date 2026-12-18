import SwiftUI

/// The dashboard's Projects page in the main window (ProjectsPage.tsx): the notices for the
/// installation's administrator, then the workspace's projects, favourites first, as cards in as
/// many columns as the window holds or as a list; sorted by activity, name or date; only the failing
/// ones on a click of "N failing".
struct MacProjectsView: View {
    let installation: Installation
    let projects: [ProjectSummary]?
    let all: [ProjectSummary]?
    let createdAt: [UUID: Date]
    let failure: String?
    let loads: Int
    let open: (ProjectSummary) -> Void
    let openWindow: (ProjectSummary) -> Void
    let newProject: () -> Void
    let openStep: (HomeWelcomeStep) -> Void
    let toggleStar: (ProjectSummary) -> Void
    let retry: () -> Void
    let openNode: (UUID) -> Void
    let search: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(Session.self) private var session
    @State private var query = ""
    @FocusState private var filterFocused: Bool
    @State private var failingOnly = false
    @AppStorage("projects.sort") private var sort: Sort = .activity
    @AppStorage("projects.view") private var layout: Layout = .grid

    enum Sort: String, CaseIterable, Identifiable {
        case activity, name, created
        var id: String { rawValue }
        var title: String {
            switch self {
            case .activity: "Recent Activity"
            case .name: "Name"
            case .created: "Date Created"
            }
        }
    }

    enum Layout: String { case grid, list }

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
        .searchFocused($filterFocused)
        // "/" focuses the filter, as on the dashboard; Esc in it clears and leaves it (the field's own).
        .macKey(44, modifiers: []) { filterFocused = true }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Project", systemImage: "plus", action: newProject)
                    .help("New Project (⇧⌘N)")
                    .accessibilityIdentifier("new-project")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Search", systemImage: "command", action: search)
                    .help("Go to a project or service (⌘K)")
            }
        }
        .onChange(of: projects?.contains { $0.failing > 0 }) { if projects?.contains(where: { $0.failing > 0 }) != true { failingOnly = false } }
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
                    ScreenMessage(title: "No match", detail: failingOnly && query.isEmpty ? "No project is failing." : "No project is named like “\(query)”.")
                        .padding(.top, 80)
                } else if starred.isEmpty || others.isEmpty {
                    place(shown)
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
        // One row when the window is wide enough; the controls under the title when it is not.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                titleBlock(count: count)
                Spacer()
                headerControls(failing: failing)
            }
            VStack(alignment: .leading, spacing: 12) {
                titleBlock(count: count)
                HStack(spacing: 10) {
                    headerControls(failing: failing)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    private func titleBlock(count: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Projects")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(Theme.fg)
            if let count {
                Text("\(count)")
                    .font(.title.weight(.medium))
                    .foregroundStyle(Theme.fgSubtle)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    @ViewBuilder
    private func headerControls(failing: Int) -> some View {
            // Everything's state, as the dashboard's bar shows it: failing projects and offline servers.
            HomeStatusButton(installation: installation, projects: all,
                             openProject: { project, service in
                                 model.destination = Destination(installationID: installation.id, projectID: project.id, serviceID: service)
                             },
                             openNode: openNode)
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Theme.surface2, in: .capsule)
                .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
                .help("Projects failing and servers offline")
            if failing > 0 {
                Button { withAnimation(.snappy) { failingOnly.toggle() } } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.danger).frame(width: 7, height: 7)
                        Text("\(failing) failing")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(failingOnly ? Theme.fg : Theme.fgMuted)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(failingOnly ? Theme.surface3 : .clear, in: .capsule)
                    .overlay(Capsule().strokeBorder(failingOnly ? Theme.borderStrong : .clear, lineWidth: 1))
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help(failingOnly ? "Show every project" : "Show only the failing projects")
                .accessibilityAddTraits(failingOnly ? .isSelected : [])
            }
            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(Sort.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(sort.title, systemImage: "arrow.up.arrow.down")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fgMuted)
            }
            .menuStyle(.button).toggleStyle(.automatic)
            .buttonStyle(.plain)
            .fixedSize()
            .help("Sort projects")
            Picker("View", selection: $layout) {
                Image(systemName: "square.grid.2x2").help("Grid").tag(Layout.grid)
                Image(systemName: "list.bullet").help("List").tag(Layout.list)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
    }

    private func group(_ title: String, _ projects: [ProjectSummary]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.fgMuted)
                .padding(.horizontal, 4)
            place(projects)
        }
    }

    @ViewBuilder
    private func place(_ projects: [ProjectSummary]) -> some View {
        if layout == .list {
            MacProjectList(projects: projects, installation: installation, open: open, openWindow: openWindow, toggleStar: toggleStar)
        } else {
            columns {
                ForEach(projects) { project in
                    MacProjectCardButton(project: project, installation: installation,
                                         open: { open(project) }, openWindow: { openWindow(project) },
                                         toggleStar: { toggleStar(project) })
                }
            }
        }
    }

    private func columns<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 20, alignment: .top)], spacing: 20, content: content)
    }

    private func filtered(_ projects: [ProjectSummary]) -> [ProjectSummary] {
        var list = projects
        if failingOnly { list = list.filter { $0.failing > 0 } }
        switch sort {
        case .activity: list.sort { $0.lastActivity > $1.lastActivity }
        case .name: list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .created: list.sort { (createdAt[$0.id] ?? .distantPast) > (createdAt[$1.id] ?? .distantPast) }
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return list }
        // The service names inside each project match too, as on the dashboard.
        return list.filter { p in
            p.name.localizedCaseInsensitiveContains(q) || (p.description ?? "").localizedCaseInsensitiveContains(q)
                || (p.preview ?? []).contains { $0.name.localizedCaseInsensitiveContains(q) }
        }
    }
}

/// The projects as a list (the dashboard's list view): one grouped container, a row per project
/// with its services, state and last activity.
struct MacProjectList: View {
    let projects: [ProjectSummary]
    let installation: Installation
    let open: (ProjectSummary) -> Void
    let openWindow: (ProjectSummary) -> Void
    let toggleStar: (ProjectSummary) -> Void
    /// A narrow window: the services' count goes, so the names keep their room.
    @State private var compact = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Project").frame(maxWidth: .infinity, alignment: .leading)
                if !compact { Text("Services").frame(width: 90, alignment: .leading) }
                Text("Status").frame(width: compact ? 110 : 150, alignment: .leading)
                Text("Activity").frame(width: compact ? 80 : 110, alignment: .trailing)
                Color.clear.frame(width: 22)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.fgSubtle)
            .padding(.horizontal, 16)
            .frame(height: 34)
            ForEach(projects) { project in
                Rectangle().fill(Theme.border).frame(height: 1)
                MacProjectRow(project: project, installation: installation, compact: compact,
                              open: { open(project) }, openWindow: { openWindow(project) }, toggleStar: { toggleStar(project) })
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 680 } action: { compact = $0 }
        .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
    }
}

private struct MacProjectRow: View {
    let project: ProjectSummary
    let installation: Installation
    var compact = false
    let open: () -> Void
    let openWindow: () -> Void
    let toggleStar: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                ProjectLogo(address: project.logo, installation: installation, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(project.name).font(.body.weight(.semibold)).foregroundStyle(Theme.fg).lineLimit(1)
                    if let description = project.description, !description.isEmpty {
                        Text(description).font(.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !compact {
                Text(project.services == 1 ? "1 service" : "\(project.services) services")
                    .frame(width: 90, alignment: .leading)
                    .foregroundStyle(Theme.fgMuted)
            }
            HStack(spacing: 6) {
                Circle().fill(tone).frame(width: 7, height: 7)
                Text(status).foregroundStyle(project.failing > 0 ? Theme.danger : Theme.fgMuted)
            }
            .frame(width: compact ? 110 : 150, alignment: .leading)
            Text(relativeTime(project.lastActivity))
                .foregroundStyle(Theme.fgSubtle)
                .lineLimit(1)
                .frame(width: compact ? 80 : 110, alignment: .trailing)
            Button(action: toggleStar) {
                Image(systemName: project.favorite == true ? "star.fill" : "star")
                    .foregroundStyle(project.favorite == true ? Theme.fg : Theme.fgSubtle)
            }
            .buttonStyle(.plain)
            .frame(width: 22)
            .help(project.favorite == true ? "Remove from Favorites" : "Add to Favorites")
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(hovering ? Theme.surface3.opacity(0.6) : .clear)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) { openWindow() } else { open() }
        }
        .contextMenu {
            Button("Open", action: open)
            Button("Open in New Window", action: openWindow)
            Divider()
            Button(project.favorite == true ? "Remove from Favorites" : "Add to Favorites", action: toggleStar)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var tone: Color {
        if project.failing > 0 { return Theme.danger }
        if project.deploying > 0 { return Theme.warning }
        return project.running > 0 ? Theme.success : Theme.fgSubtle
    }

    private var status: String {
        if project.failing > 0 { return "\(project.failing) failing" }
        if project.deploying > 0 { return "Deploying" }
        if project.services == 0 { return "No services" }
        return "\(project.running)/\(project.services) online"
    }
}

/// A project card that lifts under the pointer, opens on a click (⌘-click in its own window), opens
/// a service from its tile, and has the sidebar's menu on a right click.
struct MacProjectCardButton: View {
    let project: ProjectSummary
    let installation: Installation
    let open: () -> Void
    let openWindow: () -> Void
    let toggleStar: () -> Void
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        ProjectCard(project: project, installation: installation, onStar: toggleStar,
                    openService: { id in
                        model.open(Destination(installationID: installation.id, projectID: project.id, serviceID: id))
                    })
            .overlay(RoundedRectangle(cornerRadius: Theme.panel).strokeBorder(Theme.borderStrong, lineWidth: hovering ? 1 : 0))
            .shadow(color: .black.opacity(hovering ? 0.10 : 0), radius: 14, y: 6)
            .offset(y: hovering ? -2 : 0)
            .onHover { hovering = $0 }
            .animation(.snappy(duration: 0.18), value: hovering)
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.command) { openWindow() } else { open() }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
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
