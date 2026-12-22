import SwiftUI

/// One installation in a window: what all its pages share, and the frame its width asks for.
struct InstallationFrame: View {
    let installation: Installation
    @State private var route: Route
    @State private var session: Session
    @State private var model: InstallationModel
    @State private var live: LiveChanges
    @State private var marks: RemoteMarks
    @State private var terminals = TermSessions()
    @State private var toasts = Toasts()
    /// Where the pages that are not on the new frame yet ask to go.
    @State private var router = AppRouter()
    @State private var width: CGFloat = 0
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase

    init(_ installation: Installation, place: Place = Place()) {
        self.installation = installation
        _route = State(initialValue: Route(place))
        _session = State(initialValue: Session(installation: installation))
        _model = State(initialValue: InstallationModel(installation))
        _live = State(initialValue: LiveChanges(installation: installation))
        _marks = State(initialValue: RemoteMarks(installation: installation))
    }

    #if os(macOS)
    private let wide = true
    #else
    private var wide: Bool { width >= Size.wide }
    #endif

    var body: some View {
        Group {
            if wide { WideFrame() } else if width > 0 { PhoneFrame() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Rectangle().fill(.bg).ignoresSafeArea() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .modifier(ToastLayer())
        .environment(\.isWide, wide)
        .environment(route)
        .environment(session)
        .environment(model)
        .environment(live)
        .environment(marks)
        .environment(terminals)
        .environment(toasts)
        .environment(router)
        .tint(Ink.fg.color())
        .task { model.signedOut = { app.forget(installation.id) } }
        .task { await session.load() }
        // On a phone only while someone looks: a connection held open in the background is power
        // spent on nothing.
        .task(id: phase == .background) { if phase != .background { await live.run() } }
        .task(id: phase == .background) { if phase != .background { await model.run(live) } }
        .onChange(of: app.destination, initial: true) { follow() }
        .onChange(of: router.tab) { ask() }
        .onChange(of: route.place.project) { if route.place.project == nil { terminals.closeAll() } }
        #if os(macOS)
        .onChange(of: live.revision) { LiveNotifier.shared.poke() }
        #endif
    }

    /// A notification or a link names a place: the window goes there.
    private func follow() {
        guard let destination = app.destination, destination.installationID == installation.id else { return }
        app.destination = nil
        route.go(to: Place(destination))
    }

    private func ask() {
        guard router.tab == .settings else { return }
        let pane = router.settingsPane.flatMap { SettingsPane(address: $0.rawValue) }
        router.tab = .projects
        route.open(settings: pane)
    }
}

extension ProjectModel {
    /// What the pages from before the new frame work on.
    func context(_ summary: ProjectSummary?) -> ProjectContext? {
        guard let summary, let environmentID else { return nil }
        return ProjectContext(installation: installation, project: summary, environmentID: environmentID)
    }

    func context(for item: CanvasService, route: Route) -> ServiceContext? {
        guard let environmentID else { return nil }
        return ServiceContext(installation: installation, projectID: id, environmentID: environmentID, item: item,
                              reload: { await self.loadServices() }, select: { id in Task { await self.loadServices(); route.open(service: id) } })
    }
}
