import SwiftUI

/// One installation's projects, laid out as the dashboard's Projects page: cards in as many columns
/// as the window holds (one on an iPhone, more on an iPad or an unfolded iPhone Duo), starred first.
/// The bar has the workspace, the status of everything and a new project; the notices for the
/// installation's administrator come before the cards.
struct InstallationView: View {
    let installation: Installation
    @Environment(AppModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(Session.self) private var session
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Every project the person can see, in every workspace: the status and links cover them all.
    @State private var projects: [ProjectSummary]?
    /// Which workspace each project is in: the tab shows the current workspace's.
    @State private var workspaceOf: [UUID: UUID] = [:]
    @State private var failure: String?
    @State private var query = ""
    @State private var addingAnother = false
    @State private var confirmUnpair = false
    @State private var offered: PairingLink?
    @State private var path: [HomeRoute] = []
    /// The project open over the app.
    @State private var opened: ProjectSummary?
    /// The open project's terminal sessions: they end when it closes.
    @State private var terminals = TermSessions()
    @Namespace private var cards
    @State private var newProject: HomeNewRequest?
    @State private var welcome: HomeWelcomeStep?
    @State private var addingWorkspace = false
    @State private var toast: Toast?
    @State private var loads = 0
    /// What the bar and the inset above it cover at the top.
    @State private var barHeight: CGFloat = 0

    /// A place pushed on the Projects tab: a server from the status, or Settings.
    enum HomeRoute: Hashable {
        case node(UUID)
        case settings
    }

    /// The new-project sheet, opened on its first page or on one of its pages.
    struct HomeNewRequest: Identifiable {
        let id = UUID()
        var start: HomeNewRoute?
    }

    /// The current workspace's projects (ADR 0042).
    private var visible: [ProjectSummary]? {
        guard let projects, let current = session.workspace?.id else { return projects }
        return projects.filter { workspaceOf[$0.id].map { $0 == current } ?? true }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                content
                    .padding(.horizontal, sizeClass == .regular ? 32 : 16)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 1240)
                    .frame(maxWidth: .infinity)
            }
            .background(Theme.bg)
            // The bar's ground up to the screen's edge: a narrow inset above the bar (an iPhone Duo's)
            // must not show the cards scrolling under it. As tall as the bar and the inset together,
            // and shorter when the bar steps aside on a scroll.
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { barHeight = $0 }
            .overlay(alignment: .top) {
                Theme.bg
                    .frame(height: barHeight)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { switcher }
                ToolbarItem(placement: .topBarTrailing) { status }
                if #available(iOS 26.0, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New Project", systemImage: "plus") { newProject = HomeNewRequest() }
                        .accessibilityIdentifier("new-project")
                }
                ToolbarItem(placement: .topBarTrailing) { account }
            }
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .node(let id): NodeScreen(nodeID: id)
                case .settings: SettingsScreen()
                }
            }
            .refreshable { await load() }
            .onChange(of: model.destination, initial: true) { follow() }
            .onChange(of: projects) { follow() }
            .task {
                // Keep the glance current while it is on screen.
                while !Task.isCancelled {
                    await load()
                    try? await Task.sleep(for: .seconds(15))
                }
            }
        }
        .tint(Theme.fg)
        // A project covers the app, its own tabs in place of the app's: one tab bar on screen, never
        // one inside another, which an iPhone Duo's side rail would not draw.
        .fullScreenCover(item: $opened) { project in
            NavigationStack { ProjectScreen(installation: installation, project: project) }
                .environment(terminals)
                .navigationTransition(.zoom(sourceID: project.id, in: cards))
        }
        .onChange(of: opened?.id) { terminals.closeAll() }
        .sheet(isPresented: $addingAnother) {
            WelcomeView(onLink: { link in
                addingAnother = false
                offered = link
            }, onDemo: {
                addingAnother = false
                model.startDemo()
            })
        }
        .sheet(item: $offered) { link in
            ConnectSheet(link: link)
        }
        .sheet(item: $newProject) { request in
            HomeNewProjectSheet(installation: installation, workspaceID: session.workspace?.id, start: request.start) { created in
                newProject = nil
                Task { await open(created) }
            }
        }
        .sheet(item: $welcome) { step in
            HomeWelcomeSheet(step: step) { start in
                welcome = nil
                newProject = HomeNewRequest(start: start)
            }
        }
        .sheet(isPresented: $addingWorkspace) {
            HomeNewWorkspaceSheet { _, name in toast = Toast(text: "\(name) created") }
        }
        .toast($toast)
        .confirmationDialog(installation.isDemo ? "Leave the demo?" : "Unpair from \(installation.title)?",
                            isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button(installation.isDemo ? "Leave Demo" : "Unpair", role: .destructive) {
                Task { await model.unpair(installation) }
            }
        } message: {
            Text(installation.isDemo ? "Connect your own installation with the code its dashboard shows."
                                     : "Connect again with a new code from the dashboard.")
        }
    }

    @ViewBuilder
    private var content: some View {
        HomeNotices(refresh: loads, openSettings: { router.openSettings($0) }, openStep: { welcome = $0 })
            .padding(.top, 8)
        if let projects = visible {
            header(count: projects.count, failing: projects.filter { $0.failing > 0 }.count)
            if projects.isEmpty {
                // A new workspace of someone with projects elsewhere is not their first app.
                let elsewhere = !(self.projects ?? []).isEmpty
                ScreenMessage(title: elsewhere ? "\(session.workspace?.name ?? "This workspace") has no projects yet" : "Put your first app online",
                              detail: elsewhere ? "Start one here, or move a project in from its settings." : "A project holds an app and everything it needs.",
                              action: ("New Project", { newProject = HomeNewRequest() }))
                    .padding(.top, 60)
            } else {
                let shown = filtered(projects)
                let starred = shown.filter { $0.favorite == true }
                let others = shown.filter { $0.favorite != true }
                if shown.isEmpty {
                    ScreenMessage(title: "No match", detail: "No project is named like “\(query)”.")
                        .padding(.top, 60)
                } else if starred.isEmpty || others.isEmpty {
                    grid(shown)
                } else {
                    group("Favorites", starred)
                    group("Projects", others).padding(.top, 28)
                }
            }
        } else if let failure {
            header(count: nil, failing: 0)
            ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", { Task { await load() } }))
                .padding(.top, 80)
        } else {
            header(count: nil, failing: 0)
            columns {
                ForEach(0..<3, id: \.self) { _ in ProjectCardSkeleton() }
            }
        }
    }

    private func header(count: Int?, failing: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Projects")
                    .font(.ui.largeTitle.weight(.bold))
                    .foregroundStyle(Theme.fg)
                if let count {
                    Text("\(count)")
                        .font(.ui.title.weight(.medium))
                        .foregroundStyle(Theme.fgSubtle)
                }
                Spacer()
                if failing > 0 {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.danger).frame(width: 7, height: 7)
                        Text("\(failing) failing")
                    }
                    .font(.ui.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fgMuted)
                }
            }
            if let count, count > 4 { search }
        }
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgSubtle)
            TextField("Filter projects", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(Theme.fg)
            if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Theme.fgSubtle)
            }
        }
        .font(.ui.body)
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
        .frame(maxWidth: sizeClass == .regular ? 320 : .infinity, alignment: .leading)
    }

    private func group(_ title: String, _ projects: [ProjectSummary]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.ui.subheadline.weight(.semibold))
                .foregroundStyle(Theme.fgMuted)
                .padding(.horizontal, 4)
            grid(projects)
        }
    }

    private func grid(_ projects: [ProjectSummary]) -> some View {
        columns {
            ForEach(projects) { project in
                Button { opened = project } label: {
                    ProjectCard(project: project, installation: installation) { toggleStar(project) }
                }
                .buttonStyle(PressableStyle())
                .matchedTransitionSource(id: project.id, in: cards)
            }
        }
    }

    private func columns<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 20, alignment: .top)],
                  spacing: sizeClass == .regular ? 20 : 14, content: content)
    }

    /// The workspace, as the dashboard's bar shows it, with the installation it is on: the mark and
    /// its name, a menu to switch workspace or installation, join a workspace, or connect one more.
    private var switcher: some View {
        HomeWorkspaceMenu(installation: installation, counts: counts,
                          onConnectAnother: { addingAnother = true },
                          onNewWorkspace: { addingWorkspace = true },
                          onWorkspaceSettings: { router.openSettings(session.isWorkspaceAdmin ? .workspace : .members) },
                          onToast: { toast = $0 })
    }

    /// How many projects each workspace has, once the projects are known.
    private var counts: [UUID: Int]? {
        guard projects != nil else { return nil }
        return workspaceOf.values.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    /// One status for everything, as the dashboard's bar: failing projects and offline servers.
    private var status: some View {
        HomeStatusButton(installation: installation, projects: projects,
                         openProject: { project, service in
                             model.destination = Destination(installationID: installation.id, projectID: project.id, serviceID: service)
                         },
                         openNode: { path = [.node($0)] })
    }

    /// The person, as a round initial: who is signed in here, and unpairing.
    private var account: some View {
        Menu {
            Section("\(installation.userName) · \(installation.userEmail)") {
                Button(installation.isDemo ? "Leave Demo" : "Unpair", systemImage: "rectangle.portrait.and.arrow.right",
                       role: .destructive) { confirmUnpair = true }
            }
            Section {
                Link(destination: AppLinks.support) { Label("Help & Support", systemImage: "questionmark.circle") }
                Link(destination: AppLinks.privacy) { Label("Privacy Policy", systemImage: "hand.raised") }
            }
        } label: {
            Text(String(installation.userName.prefix(1)).uppercased())
                .font(.ui.footnote.weight(.semibold))
                .foregroundStyle(Theme.accentFg)
                .frame(width: 30, height: 30)
                .background(Theme.accent, in: .circle)
        }
        .accessibilityLabel("Account")
    }

    private func filtered(_ projects: [ProjectSummary]) -> [ProjectSummary] {
        let sorted = projects.sorted { $0.lastActivity > $1.lastActivity }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return sorted }
        return sorted.filter { $0.name.localizedCaseInsensitiveContains(q) || ($0.description ?? "").localizedCaseInsensitiveContains(q) }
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

    /// A notification or link names a project here: open it, once the projects are known. The
    /// project takes the rest of the way.
    private func follow() {
        guard let destination = model.destination, destination.installationID == installation.id else { return }
        guard let id = destination.projectID else { model.destination = nil; path = []; opened = nil; return }
        guard let projects else { return }
        guard let project = projects.first(where: { $0.id == id }) else { model.destination = nil; return }
        if opened?.id == id { return }
        path = []
        opened = project
    }

    /// Opens what was just made: the project, on the service picked, once the list has it.
    private func open(_ created: HomeCreated) async {
        await load()
        if let note = created.note { toast = Toast(text: note, failed: created.failed) }
        model.destination = Destination(installationID: installation.id, projectID: created.projectID,
                                        environmentID: created.environmentID, serviceID: created.serviceID)
    }

    private func load() async {
        do {
            let loaded: [HomeProjectRow] = try await installation.client().get("/projects")
            workspaceOf = Dictionary(loaded.compactMap { row in row.workspaceId.map { (row.summary.id, $0) } }, uniquingKeysWith: { a, _ in a })
            projects = loaded.map(\.summary)
            failure = nil
            loads += 1
        } catch let error as APIError where error.signedOut {
            // Unpaired from the dashboard: this installation is gone from the app too.
            model.forget(installation.id)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if projects == nil { failure = error.localizedDescription }
        }
    }
}
