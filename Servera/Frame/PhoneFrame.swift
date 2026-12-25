import SwiftUI

#if os(iOS)
/// A phone: the same three distances as pages of one stack, the bar above them and the places in a
/// pill under the thumb. Both stay where they are while the pages come and go.
struct PhoneFrame: View {
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model
    @Namespace private var cards

    /// Where the bars stand: a page over all of this is a sheet, behind which they stay as they are.
    private var place: Place {
        var place = route.place
        place.page = nil
        return place
    }

    var body: some View {
        NavigationStack(path: steps) {
            HomeStage()
                .modifier(PhonePage())
                .navigationDestination(for: Step.self) { step in
                    StepPage(step: step, cards: cards).modifier(PhonePage())
                }
        }
        .environment(\.zoomCards, cards)
        .overlay(alignment: .top) { BarFade(over: Size.bar) }
        .overlay(alignment: .top) {
            HStack(spacing: 4) {
                BarPath(place: place).frame(maxWidth: .infinity, alignment: .leading)
                BarActions(place: place)
            }
            // The bar has one height, so its words stop growing where they would push each other out;
            // the pill's do not grow, as a tab bar's: held down, a word shows large.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: Size.bar)
        }
        .overlay(alignment: .bottom) {
            // The pill of places floats over the page and stays behind the keyboard.
            BarPlaces(place: place, floats: true)
                .dynamicTypeSize(...DynamicTypeSize.large)
                .glass()
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
                .animation(.panel, value: place.distance)
        }
        .ignoresSafeArea(.keyboard)
        .sheet(item: page) { FullPageStage(page: $0) }
    }

    /// The pages of the stack, from the place; a swipe back or the system's own way back takes the
    /// place with it.
    private var steps: Binding<[Step]> {
        Binding(get: { Step.steps(to: route.place) }, set: { left in
            let now = Step.steps(to: route.place)
            guard left.count < now.count else { return }
            var place = route.place
            for step in now.dropFirst(left.count).reversed() { step.leave(&place) }
            route.go(to: place)
        })
    }

    private var page: Binding<FullPage?> {
        Binding(get: { route.place.page }, set: { if $0 == nil { route.go { $0.page = nil } } })
    }
}

extension FullPage: Identifiable {
    /// One question after another is one sheet.
    var id: AnyHashable { if case .question = self { "question" } else { self } }
}

/// One page of the stack above the first. What it shows is in the route: going from one service to
/// the next changes the page in place.
enum Step: Hashable {
    case server, pane, parentPane, project, projectPane, near, open, deployment, terminal
    /// An extension's first page, and each one opened from there.
    case extensionHome, extensionPage(Int)

    static func steps(to place: Place) -> [Step] {
        var steps: [Step] = []
        if place.project != nil {
            steps.append(.project)
            if place.projectPlace == .settings, place.projectPane != nil { steps.append(.projectPane) }
            if place.near != nil {
                steps.append(.near)
                if place.servicePlace == .data, place.open != nil { steps.append(.open) }
                if place.deployment != nil { steps.append(.deployment) }
                if place.terminal { steps.append(.terminal) }
            }
        } else if place.home == .servers, place.server != nil {
            steps.append(.server)
        } else if place.home == .settings, let pane = place.pane {
            if pane.parent != nil { steps.append(.parentPane) }
            steps.append(.pane)
            if pane == .extensions, place.extensionID != nil {
                steps.append(.extensionHome)
                steps += (place.extensionPages ?? []).indices.map(Step.extensionPage)
            }
        }
        return steps
    }

    func leave(_ place: inout Place) {
        switch self {
        case .server:
            place.server = nil
            place.section = nil
        case .pane: place.pane = place.pane?.parent
        case .parentPane: place.pane = nil
        case .extensionHome, .extensionPage: place.closeExtension()
        case .project: place.leaveProject()
        case .projectPane:
            place.projectPane = nil
            place.section = nil
        case .near: place.leaveService()
        case .open: place.open = nil
        case .deployment: place.deployment = nil
        case .terminal: place.terminal = false
        }
    }
}

private struct StepPage: View {
    let step: Step
    let cards: Namespace.ID
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model
    @State private var held: Place?

    var body: some View {
        // A page on its way out keeps what it showed.
        let place = step.isHere(route.place) ? route.place : held ?? route.place
        content(place)
            .onAppear { held = route.place }
            .onChange(of: route.place) { if step.isHere(route.place) { held = route.place } }
    }

    @ViewBuilder
    private func content(_ place: Place) -> some View {
        switch step {
        case .server: if let server = place.server { ServerPage(server: server) }
        case .pane: if let pane = place.pane { SettingsPanePage(pane: pane) }
        case .parentPane: if let pane = place.pane?.parent { SettingsPanePage(pane: pane) }
        case .extensionHome: if let id = place.extensionID { ExtensionPage(id: id, page: Place.firstPage) }
        case .extensionPage(let at):
            if let id = place.extensionID, let pages = place.extensionPages, pages.indices.contains(at) { ExtensionPage(id: id, page: pages[at]).id(pages[at]) }
        case .project:
            if let id = place.project {
                let project = model.open(id)
                ProjectPlaces(project: project, place: place)
                    .modifier(ProjectLoads(project: project, environment: place.environment))
                    .id(id)
                    .navigationTransition(.zoom(sourceID: "project:\(id)", in: cards))
            }
        case .projectPane:
            if let id = place.project, let pane = place.projectPane { ProjectPanePage(project: model.open(id), pane: pane).modifier(loads(id, place)) }
        case .near:
            if let id = place.project, let near = place.near {
                NearStage(project: model.open(id), near: near)
                    .modifier(loads(id, place))
                    .id(near)
                    .navigationTransition(.zoom(sourceID: near.card, in: cards))
            }
        case .open:
            inside(place) { ServiceStage(project: $0, item: $1, place: place, pushed: true) }
        case .deployment:
            inside(place) { project, item in
                if let deployment = place.deployment { DeploymentPage(project: project, item: item, deployment: deployment) }
            }
        case .terminal:
            inside(place) { TerminalPage(project: $0, item: $1) }
        }
    }

    /// The page in front keeps its project current: the ones under it are not running, and were never
    /// built when an address or a notification leads straight here.
    private func loads(_ id: UUID, _ place: Place) -> ProjectLoads { ProjectLoads(project: model.open(id), environment: place.environment) }

    /// A page inside a service, once the service is known.
    @ViewBuilder
    private func inside(_ place: Place, @ViewBuilder _ page: (ProjectModel, CanvasService) -> some View) -> some View {
        if let id = place.project {
            let project = model.open(id)
            Group {
                if let item = project.item(place.service) {
                    page(project, item)
                } else if let near = place.near {
                    // Why it is not here, or its shape until it is.
                    NearStage(project: project, near: near)
                }
            }
            .modifier(loads(id, place))
        }
    }
}

private extension Step {
    func isHere(_ place: Place) -> Bool { Step.steps(to: place).contains(self) }
}

/// A page of the stack: clear of the bar and the pill, without the system's bar, and with the swipe
/// back that hiding it would take away.
private struct PhonePage: ViewModifier {
    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.top, Size.bar)
            .safeAreaPadding(.bottom, 60)
            .toolbar(.hidden, for: .navigationBar)
            .background { Rectangle().fill(.bg).ignoresSafeArea() }
            .background(SwipeBack())
    }
}

/// Keeps the swipe from the left edge while the system's bar is hidden.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Finder { Finder() }
    func updateUIViewController(_ finder: Finder, context: Context) {}

    final class Finder: UIViewController, UIGestureRecognizerDelegate {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            enable()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            enable()
        }

        private func enable() {
            guard let stack = navigationController else { return }
            stack.interactivePopGestureRecognizer?.delegate = self
            stack.interactivePopGestureRecognizer?.isEnabled = true
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
    }
}
#endif
