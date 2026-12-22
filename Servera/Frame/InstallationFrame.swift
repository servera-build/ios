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
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    /// This window was opened for a question: the way back from it closes it, any other way goes on in it.
    private let asks: Bool
    #endif

    init(_ installation: Installation, place: Place = Place()) {
        self.installation = installation
        #if os(macOS)
        asks = place.question != nil
        #endif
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
        shared
        .task { model.signedOut = { app.forget(installation.id) } }
        .task { await session.load() }
        // Started without a network: the installation answers now, so it can say who this is.
        .task(id: live.connected) { if live.connected, session.user == nil { await session.load() } }
        #if DEBUG
        .task { if route.place.question == nil { await DebugStart.follow(route, model) } }
        #endif
        // On a phone only while someone looks: a connection held open in the background is power
        // spent on nothing.
        .task(id: phase == .background) { if phase != .background { await live.run() } }
        .task(id: phase == .background) { if phase != .background { await model.run(live) } }
        .onChange(of: app.errand, initial: true) { follow() }
        .onChange(of: router.asked) { ask() }
        .onChange(of: route.place.project) { if route.place.project == nil { terminals.closeAll() } }
        #if os(macOS)
        .onChange(of: live.revision) { LiveNotifier.shared.poke() }
        .onChange(of: route.place.question == nil) { if asks, route.place == Place() { dismiss() } }
        #endif
    }

    /// The pages, with everything they share.
    private var shared: some View {
        dressed
            .environment(\.isWide, wide)
            .environment(\.isTight, wide && width > 0 && width < Size.roomy)
            #if os(macOS)
            .environment(\.barWidth, BarRoom.step(width))
            #else
            .environment(\.isBrief, width > 0 && width < 1280)
            #endif
            .environment(\.foot, wide ? 0 : 52)
            .environment(\.isAway, model.away)
            .environment(route)
            .environment(session)
            .environment(model)
            .environment(live)
            .environment(marks)
            .environment(terminals)
            .environment(toasts)
            .environment(router)
            .tint(Ink.fg.color())
    }

    private var dressed: some View {
        // The ground is always there: it is what the width is measured by.
        ZStack {
            Color.clear
            pages
        }
            .background { Rectangle().fill(.bg).ignoresSafeArea() }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .modifier(FrameDialogs(wide: wide))
            .modifier(ToastLayer(corner: wide, page: true))
            #if os(macOS)
            .modifier(MacWindowParts())
            #endif
    }

    @ViewBuilder
    private var pages: some View {
        #if os(macOS)
        WideFrame()
        #else
        if wide { WideFrame() } else if width > 0 { PhoneFrame() }
        #endif
    }

    /// A notification or a link names a place: the window goes there.
    private func follow() {
        guard let errand = app.errand, errand.installation == installation.id else { return }
        #if os(macOS)
        guard MacWindows.shared.leads(route) else { return }
        #endif
        app.errand = nil
        if let question = errand.place.question, askAlone(question) { return }
        route.follow(errand.place)
        if errand.showsState { route.showingState = true }
    }

    /// A question does not wait for a dialog to be closed, nor closes it: with something in hand it opens
    /// over that, on a Mac in a window of its own.
    private func askAlone(_ question: UUID) -> Bool {
        #if os(macOS)
        guard route.isBusy || MacWindows.shared.hasSheet(route) else { return false }
        openWindow(id: "place", value: MacPlace(installation: installation.id, place: Place(page: .question(question))))
        return true
        #else
        guard route.place.question == nil else { return false }
        return ApproveSheet.show(question, busy: wide && route.isBusy) { ApproveSheet(question: $0).environment(session).environment(model) }
        #endif
    }

    private func ask() {
        guard let pane = router.asked else { return }
        router.asked = nil
        route.open(settings: SettingsPane(address: pane.rawValue))
    }
}

/// What opens over any page: Search and Add.
private struct FrameDialogs: ViewModifier {
    let wide: Bool
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var route = route
        content
            .modifier(SearchHost(wide: wide))
            .modifier(FrameQuestions())
            .modifier(FolderHost())
            .overlay { if wide, route.showingState { StateLayer() } }
            .animation(.surface, value: route.showingState)
            .sheet(isPresented: Binding(get: { !wide && route.showingState }, set: { route.showingState = $0 })) { StateSheet() }
            .dialog(item: $route.asking, size: .small) { ServiceQuestionDialog(question: $0) }
            .overlay {
                if wide, let request = route.adding, let project = route.place.project {
                    AddLayer(project: model.open(project), start: request.start) { route.adding = nil }.id(request.id)
                }
            }
            .animation(.panel, value: route.adding)
            #if os(iOS)
            .sheet(item: Binding(get: { wide ? nil : route.adding }, set: { if !wide { route.adding = $0 } })) { request in
                if let project = route.place.project { AddSheet(project: model.open(project), start: request.start) }
            }
            #endif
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
