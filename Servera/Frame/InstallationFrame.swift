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
    @State private var width: CGFloat = 0
    /// The room as the system last gave it, which is not always the room someone looks at (`resize`).
    @State private var given: CGFloat = 0
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    /// Keeps where the window is, for its next start.
    private let keep: (WindowPlace) -> Void
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    /// This window was opened for a question: the way back from it closes it, any other way goes on in it.
    private let asks: Bool
    #endif

    /// `kept`: where the window was when the app ended; it goes on there, or at `place` without it.
    init(_ installation: Installation, place: Place = Place(), kept: WindowPlace?, keep: @escaping (WindowPlace) -> Void) {
        self.installation = installation
        self.keep = keep
        let back = installation.comesBack ? WindowPlace.start(kept, on: installation.id) : nil
        #if os(macOS)
        asks = place.question != nil
        #endif
        _route = State(initialValue: Route(back ?? place, cameBack: back != nil))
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
        // Started without a network, or back after a while: the installation answers now, so it can say who this is.
        .task(id: live.connected) { if live.connected, session.isOld { await session.load() } }
        #if DEBUG
        .task { if route.place.question == nil { await DebugStart.follow(route, model) } }
        #endif
        // On a phone only while someone looks: a connection held open in the background is power
        // spent on nothing.
        .task(id: phase == .background) { if phase != .background { await live.run() } }
        .task(id: phase == .background) { if phase != .background { await model.run(live) } }
        .onChange(of: app.errand, initial: true) { follow() }
        .onChange(of: route.place) { keepPlace() }
        .onChange(of: phase) { if phase == .background { keepPlace() } }
        // A page that ends the app as it opens is not come back to again (WindowPlaces).
        .task { if (try? await Task.sleep(for: .seconds(3))) != nil { keepPlace() } }
        .onChange(of: route.place.project) { if route.place.project == nil { terminals.closeAll() } }
        // A passkey, a second step: the browser may have added or removed one meanwhile.
        .whenBack { await session.load() }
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
            .tint(Ink.fg.color())
    }

    private var dressed: some View {
        // The ground is always there: it is what the width is measured by.
        ZStack {
            Color.clear
            pages
        }
            .background { Rectangle().fill(.bg).ignoresSafeArea() }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { given = $0; resize() }
            .onChange(of: phase) { resize() }
            .modifier(FrameDialogs(wide: wide))
            .modifier(ToastLayer(corner: wide, page: true))
            #if os(macOS)
            .modifier(MacWindowParts())
            #endif
    }

    /// In the background the system lays the window out in other sizes to take its pictures: on an iPhone
    /// Duo for the screen that is off. The frame does not follow there. Going from a phone's pages to a wide
    /// window's takes the pages apart, and those of the stack are then read once more without what they
    /// share, which ends the app. It takes the size it is given when it comes back.
    private func resize() {
        guard phase != .background || width == 0, width != given else { return }
        width = given
    }

    @ViewBuilder
    private var pages: some View {
        #if os(macOS)
        WideFrame()
        #else
        if wide { WideFrame() } else if width > 0 { PhoneFrame() }
        #endif
    }

    private func keepPlace() {
        guard installation.comesBack else { return }
        let place = route.place
        #if os(macOS)
        // A window opened for a question is that question, for as long as it is asked.
        if asks, place.question != nil { return }
        #endif
        // Until its services are read it is not known what the thing open in it is.
        let template = place.project.flatMap { model.open($0).item(place.service) }?.service.template
        let engine = template.flatMap(DataDesk.engine(of:))
        keep(WindowPlace(installation: installation.id, place: place.kept(names: engine != nil && engine != "redis")))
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
        openWindow(id: "place", value: WindowPlace(installation: installation.id, place: Place(page: .question(question))))
        return true
        #else
        guard route.place.question == nil else { return false }
        return ApproveSheet.show(question, busy: wide && route.isBusy) { ApproveSheet(question: $0).environment(session).environment(model) }
        #endif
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
            #if os(macOS)
            .overlay { if route.showingAccount { MacAccountLayer() } }
            .animation(.surface, value: route.showingAccount)
            #endif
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
