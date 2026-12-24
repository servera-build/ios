import SwiftUI

/// A laptop's room: the bar over one page, and closer pages that grow out of the card they are of.
struct WideFrame: View {
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model
    #if os(macOS)
    @Environment(\.barWidth) private var barWidth
    @Environment(\.isTight) private var tight
    #endif

    var body: some View {
        let place = route.place
        ZStack {
            Approach(open: place.project, card: { "project:\($0)" }) {
                HomeStage()
            } near: { id in
                ProjectStage(project: model.open(id))
            }
            .disabled(place.page != nil)
            .accessibilityHidden(place.page != nil)
            if let page = place.page {
                FullPageStage(page: page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { Rectangle().fill(.bg).ignoresSafeArea() }
                    .transition(.opacity)
            }
        }
        .animation(.surface, value: place.page)
        .overlay(alignment: .top) { BarFade() }
        #if os(macOS)
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // The window measures an item when it comes: with other room, or more to say, other items.
        .toolbar { if place.question != nil { empty() } else if tight, model.needsUnanswered { bars(place) } else { bars(place) } }
        #else
        .safeAreaInset(edge: .top, spacing: 0) {
            BarLayout {
                if place.question == nil { BarPath(place: place) } else { Color.clear.frame(width: 0, height: 0) }
                BarPlaces(place: place)
                if place.question == nil { BarActions(place: place) } else { Color.clear.frame(width: 0, height: 0) }
            }
            // The bar has one height, so its words stop growing where they would leave it.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.horizontal, 12)
            .frame(height: Size.bar)
            .modifier(WindowControlsRoom())
        }
        #endif
    }

    #if os(macOS)
    @ToolbarContentBuilder
    private func bars(_ place: Place) -> some ToolbarContent {
        let step = BarRoom.steps.firstIndex(of: barWidth) ?? 0
        if step < 5 {
            if step == 0 { bar(place) } else if step == 1 { bar(place) } else if step == 2 { bar(place) } else if step == 3 { bar(place) } else { bar(place) }
        } else {
            if step == 5 { bar(place) } else if step == 6 { bar(place) } else if step == 7 { bar(place) } else if step == 8 { bar(place) } else { bar(place) }
        }
    }

    /// Over a question the bar is empty: the question itself has the way back. An item keeps the bar as high as it was.
    @ToolbarContentBuilder
    private func empty() -> some ToolbarContent {
        ToolbarItem(placement: .navigation) { Color.clear.frame(width: 1, height: Size.button).accessibilityHidden(true) }.sharedBackgroundVisibility(.hidden)
    }

    @ToolbarContentBuilder
    private func bar(_ place: Place) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) { BarPath(place: place).fixedSize().modifier(UnderSearch()) }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .principal) { BarPlaces(place: place).modifier(UnderSearch()) }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .primaryAction) { BarActions(place: place).fixedSize().modifier(UnderSearch()) }.sharedBackgroundVisibility(.hidden)
    }
    #endif
}

#if os(macOS)
/// A Mac's toolbar lies over everything in its window: with Search or Add open it is darkened as the page is.
private struct UnderSearch: ViewModifier {
    @Environment(Route.self) private var route
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let under = route.searching || route.adding != nil
        content
            .colorMultiply(under ? Color(white: scheme == .dark ? 0.45 : 0.64) : .white)
            .animation(.surface, value: under)
    }
}
#endif

#if os(iOS)
/// On an iPad whose window floats, the window's own buttons stand in the corner the path starts from.
private struct WindowControlsRoom: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) { content.containerCornerOffset(.leading, sizeToFit: true) } else { content }
    }
}
#endif

/// Everything there is: the projects, the servers, Settings.
struct HomeStage: View {
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        let place = route.place
        ZStack {
            ZStack {
                switch place.home {
                case .projects: ProjectsPage()
                // On a phone a server is a page above the list, which a swipe uncovers.
                case .servers: if wide, let server = place.server { ServerPage(server: server) } else { ServersPage() }
                case .settings: SettingsPage()
                }
            }
            .id(place.home)
            .transition(.opacity)
        }
        .animation(.surface, value: place.home)
        .takesFolders()
    }
}

/// A project: the map of its services, and the pages about all of them. A service or a volume comes
/// closer out of its card.
struct ProjectStage: View {
    let project: ProjectModel
    @Environment(Route.self) private var route
    @Environment(LiveChanges.self) private var live

    var body: some View {
        let place = route.seen(at: 1)
        Approach(open: route.place.project == project.id ? route.place.near : place.near, card: { $0.card }) {
            ProjectPlaces(project: project, place: place)
        } near: { near in
            NearStage(project: project, near: near)
        }
        .modifier(ProjectLoads(project: project, environment: place.environment))
        .takesFolders(project)
    }
}

/// Keeps a project current while its page shows, in the environment the window is in.
struct ProjectLoads: ViewModifier {
    let project: ProjectModel
    let environment: UUID?
    @Environment(LiveChanges.self) private var live
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: environment, initial: true) { project.wanted = environment }
            .task(id: phase == .background) { if phase != .background { await project.run(live) } }
    }
}

/// What a project's words lead to.
struct ProjectPlaces: View {
    let project: ProjectModel
    let place: Place

    var body: some View {
        ZStack {
            if project.gone {
                GoneProject()
            } else {
                ZStack {
                    switch place.projectPlace {
                    case .services: MapPage(project: project)
                    case .logs: ProjectLogsPage(project: project)
                    case .health: ProjectHealthPage(project: project)
                    case .settings: ProjectSettingsPage(project: project, pane: place.projectPane)
                    }
                }
                .id(place.projectPlace)
                .transition(.opacity)
            }
        }
        .animation(.surface, value: place.projectPlace)
    }
}

struct GoneProject: View {
    @Environment(Route.self) private var route

    var body: some View {
        EmptyState("This project is gone", text: "It was deleted, or it is not shared with you any more.") {
            Button("All Projects") { route.home() }.buttonStyle(.pill())
        }
        .frame(maxHeight: .infinity)
        .notHere { $0.leaveProject() }
    }
}

/// What is open closest: a service or a volume.
enum Near: Hashable {
    case service(UUID), volume(UUID)

    var card: AnyHashable {
        switch self {
        case .service(let id): "service:\(id)"
        case .volume(let id): "volume:\(id)"
        }
    }
}

extension Place {
    var near: Near? { service.map(Near.service) ?? volume.map(Near.volume) }
}

/// A service or a volume: the pages its words lead to.
struct NearStage: View {
    let project: ProjectModel
    let near: Near
    @Environment(Route.self) private var route

    var body: some View {
        let place = route.seen(at: 2)
        Group {
            switch near {
            case .service(let id):
                if let item = project.item(id) { ServiceStage(project: project, item: item, place: place) } else { missing("service") }
            case .volume(let id):
                if let item = project.item(volume: id) { VolumeStage(project: project, item: item, volume: id, place: place) } else { missing("volume") }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func missing(_ what: String) -> some View {
        if project.gone {
            GoneProject()
        } else if project.services == nil {
            if let failure = project.failure {
                PageError(failure) { await project.load() }.frame(maxHeight: .infinity)
            } else {
                Page { SkeletonRows(3) }
            }
        } else {
            EmptyState("This \(what) is not here", text: "It was deleted, or it runs in another environment.") {
                Button("Back to the Project") { route.farther() }.buttonStyle(.pill())
            }
            .notHere { $0.leaveService() }
        }
    }
}
