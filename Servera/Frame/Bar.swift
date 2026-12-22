import SwiftUI

// The bar (docs/design.md, "The bar"): on the left where you are, a path whose names lead back or
// change over; in the middle the places of what is open, as words; on the right the same few things
// at every distance. It has no ground: the page fades out under it.

/// The path: the mark leads to every project, then a name for each step closer. The last name is a
/// menu of its neighbours; the ones before it lead back.
struct BarPath: View {
    let place: Place
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model
    @Environment(\.isWide) private var wide
    @Environment(\.isTight) private var tight

    var body: some View {
        HStack(spacing: 2) {
            // In a small window the arrow stands for the names that have no room, as on a phone.
            if tight, place.page == nil, place.distance == 2 { backButton } else if wide { markButton } else if place.fartherOnPhone != nil { backButton } else { mark }
            if place.page != nil {
                if place.page == .newProject { WorkspaceMenu() }
            } else if !wide, let title {
                PathLabel(title)
            } else if let id = place.project {
                let project = model.open(id)
                if place.distance == 2 {
                    if wide, !tight {
                        Button { route.farther() } label: { PathLabel(name(of: project), leads: true) }.buttonStyle(QuietRound())
                        if project.environments.count > 1 { PathStep(); EnvironmentMenu(project: project) }
                        PathStep()
                    }
                    ServiceMenu(project: project, place: place)
                } else {
                    ProjectMenu(project: project, name: name(of: project))
                    if project.environments.count > 1 { PathStep(); EnvironmentMenu(project: project) }
                }
            } else {
                WorkspaceMenu()
            }
        }
        .lineLimit(1)
        .environment(\.pathRoom, room)
    }

    /// How wide a name may be, beside the places and what is always at hand.
    private var room: CGFloat {
        if !tight { return 220 }
        // A function has a place more than anything else.
        if place.distance == 2 { return isFunction ? 88 : 104 }
        guard let project = place.project else { return 200 }
        return model.open(project).environments.count > 1 ? 116 : 180
    }

    private var isFunction: Bool {
        guard let project = place.project, let item = model.open(project).item(place.service) else { return false }
        return ServicePlace.of(item).contains(.code)
    }

    /// A phone's page of its own inside a place says what it is; the arrow before it leads back.
    private var title: String? {
        if place.terminal { return "Terminal" }
        if place.deployment != nil { return "Deployment" }
        if place.distance == 2 {
            if place.servicePlace == .data { return place.open.map { DataPlace.title($0, in: place.section, of: place.project.flatMap { model.open($0).services }?.first { $0.id == place.service }?.service.template) } }
            return place.servicePlace == .settings ? place.section.map(SettingPane.title) : nil
        }
        if place.distance == 1 { return place.projectPlace == .settings ? place.projectPane?.label : nil }
        if let server = place.server { return route.names[server] ?? "Server" }
        return place.home == .settings ? place.pane?.label : nil
    }

    private func name(of project: ProjectModel) -> String { project.project?.name ?? model.project(project.id)?.name ?? "" }

    private var markButton: some View {
        Button { route.home() } label: { mark }
        .buttonStyle(QuietRound())
        .accessibilityLabel("All projects")
        .help("All Projects")
    }

    private var mark: some View {
        Mark().frame(width: 20, height: 20).foregroundStyle(.fg).frame(width: 36, height: 36).accessibilityHidden(true)
    }

    private var backButton: some View {
        Button { if tight { route.farther() } else if let place = place.fartherOnPhone { route.go(to: place) } } label: {
            Icon(.chevronLeft, size: 22).foregroundStyle(.fg).frame(width: 36, height: Size.target)
        }
        .buttonStyle(QuietRound())
        .padding(.leading, wide ? 0 : -8)
        .accessibilityLabel("Back")
        .accessibilityIdentifier("back")
    }
}

/// A name in the path. One that `leads` back is quiet; one with a menu says so.
struct PathLabel: View {
    let text: String
    var leads = false
    var menu = false
    /// Something new waits in its menu.
    var news = false
    var image: AnyView?
    @Environment(\.pathRoom) private var room

    init(_ text: String, leads: Bool = false, menu: Bool = false, news: Bool = false, image: AnyView? = nil) {
        self.text = text
        self.leads = leads
        self.menu = menu
        self.news = news
        self.image = image
    }

    var body: some View {
        #if os(macOS)
        // The window's bar takes an item as wide as it is and drops what does not fit.
        label.frame(maxWidth: room, alignment: .leading).fixedSize(horizontal: true, vertical: false).contentShape(.capsule)
        #else
        // A long name gives way to what stands beside it.
        ViewThatFits(in: .horizontal) {
            label.fixedSize(horizontal: true, vertical: false)
            label
        }
        .contentShape(.capsule)
        #endif
    }

    private var label: some View {
        HStack(spacing: 6) {
            image
            Text(text).type(.lead, leads ? .regular : .semibold).lineLimit(1).truncationMode(.middle)
            if news { Circle().fill(.fg).frame(width: 6, height: 6).accessibilityLabel("Invitation") }
            if menu { Icon(.chevronDown, size: 14).foregroundStyle(.fgSubtle) }
        }
        .foregroundStyle(leads ? .fgMuted : .fg)
        .padding(.horizontal, 10)
        .frame(height: 36)
    }
}

extension EnvironmentValues {
    /// A laptop's page in a small window: the bar says less, so that all of it stays there.
    @Entry var isTight = false
    /// The most a name of the path may take.
    @Entry var pathRoom: CGFloat = 220
}

/// Between two names of the path.
struct PathStep: View {
    var body: some View {
        Text(verbatim: "/").type(.lead).foregroundStyle(.fgSubtle).opacity(0.6).accessibilityHidden(true)
    }
}

/// Words that lead to the places of what is open, with a marker that travels to the one in view: in
/// the middle of the bar, or on a phone floating at the foot.
struct PlaceWords: View {
    struct Word: Identifiable, Equatable {
        let id: String
        let label: String
    }

    let words: [Word]
    let current: String
    /// What the words belong to: another one brings its own in.
    let level: AnyHashable
    var floats = false
    let choose: (String) -> Void
    @Namespace private var space
    @Environment(\.isTight) private var tight

    var body: some View {
        HStack(spacing: 0) {
            ForEach(words) { word in
                let on = word.id == current
                Button { choose(word.id) } label: {
                    Text(word.label)
                        .type(floats ? .caption : .body, .medium)
                        .foregroundStyle(on ? .fg : .fgMuted)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, floats ? (words.count > 5 ? 5 : words.count > 4 ? 8 : 10) : !tight ? 12 : words.count > 5 ? 5 : 8)
                        .frame(height: floats ? 40 : 36)
                        .background {
                            if on {
                                Capsule().fill(floats ? .accentSoft : .surface2)
                                    .padding(.vertical, floats ? 0 : 2)
                                    .matchedGeometryEffect(id: "here", in: space)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("place-\(word.id)")
                #if os(iOS)
                .accessibilityShowsLargeContentViewer { Text(word.label) }
                #endif
            }
        }
        .padding(floats ? 4 : 0)
        .animation(.panel, value: current)
        .id(level)
        .transition(.opacity.animation(.surface))
        .sensoryFeedback(.selection, trigger: current)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Places")
    }
}

/// The places of what is open: the words of the bar, and ⌘1 to ⌘9 on a Mac.
@MainActor
struct Places {
    let words: [PlaceWords.Word]
    let current: String
    /// What they belong to: another one brings its own in.
    let level: AnyHashable
    let choose: (String) -> Void

    init?(_ place: Place, route: Route, session: Session, model: InstallationModel) {
        // A new project is begun at home, wherever one was.
        let place = place.page == .newProject ? Place() : place
        guard place.page == nil else { return nil }
        if place.distance == 2, let id = place.project {
            let project = model.open(id)
            let reads = session.reads(project), places: [ServicePlace]
            if let item = project.item(place.service) {
                places = ServicePlace.of(item, reads: reads)
            } else if let item = project.item(volume: place.volume) {
                places = ServicePlace.ofVolume(database: item.service.kind == "database")
            } else if let preview = model.preview(place.service, in: id) {
                places = ServicePlace.of(preview, reads: reads)
            } else {
                return nil
            }
            words = places.map { .init(id: $0.rawValue, label: place.volume != nil && $0 == .overview ? "Usage" : $0.label) }
            current = (places.contains(place.servicePlace) ? place.servicePlace : .overview).rawValue
            level = place.near
            choose = { id in
                guard let to = ServicePlace(rawValue: id) else { return }
                route.go { $0.servicePlace = to; $0.section = nil; $0.open = nil; $0.deployment = nil }
            }
        } else if let id = place.project {
            words = ProjectPlace.allCases.map { .init(id: $0.rawValue, label: $0.label) }
            current = place.projectPlace.rawValue
            level = id
            choose = { id in
                guard let to = ProjectPlace(rawValue: id) else { return }
                route.go { $0.projectPlace = to; $0.projectPane = nil }
            }
        } else {
            // Servers are the installation's: its administrator's place (ADR 0042).
            words = HomePlace.allCases.filter { $0 != .servers || session.isAdmin }.map { .init(id: $0.rawValue, label: $0.label) }
            current = place.home.rawValue
            level = "home"
            choose = { id in
                if let to = HomePlace(rawValue: id) { route.home(to) }
            }
        }
    }
}

/// The places of what is open, wherever they stand.
struct BarPlaces: View {
    let place: Place
    var floats = false
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model

    var body: some View {
        // Floating, they would lie on the last lines of a terminal and on its keys.
        if !(floats && place.terminal), let places = Places(place, route: route, session: session, model: model) {
            PlaceWords(words: places.words, current: places.current, level: places.level, floats: floats, choose: places.choose)
        } else if !floats {
            // The middle of a Mac's toolbar keeps its ends apart.
            Color.clear.frame(width: 1, height: 36).accessibilityHidden(true)
        }
    }
}

/// What the bar offers at every distance: Search, Add, how everything is, and the person.
struct BarActions: View {
    let place: Place
    @Environment(Route.self) private var route

    var body: some View {
        HStack(spacing: Size.target > 40 ? 0 : 2) {
            BarButton(.search, "Search", keys: "⌘K") { route.searching = true }
            BarButton(.plus, place.project == nil ? "New Project" : "Add", keys: place.project == nil ? "⇧⌘N" : "⌘N") { route.add() }
            StateControl()
            AccountMenu()
        }
        #if os(macOS)
        // As far from the window's end as from its top.
        .padding(.trailing, 6)
        #endif
    }
}

struct BarButton: View {
    let icon: Icons
    let label: String
    var keys: String?
    let action: () -> Void

    init(_ icon: Icons, _ label: String, keys: String? = nil, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.keys = keys
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Icon(icon, size: Size.target > 40 ? 20 : 18).foregroundStyle(.fg).frame(width: 36, height: 36)
                .padding(.vertical, (Size.target - 36) / 2)
        }
        .buttonStyle(QuietRound())
        .accessibilityLabel(label)
        .accessibilityIdentifier("bar-\(label.lowercased().replacing(" ", with: "-"))")
        #if os(macOS)
        .help(keys.map { "\(label) (\($0))" } ?? label)
        #endif
    }
}

/// The page fades out under the bar, whatever the system has above it.
struct BarFade: View {
    /// The bar lies over the page here, below what the system keeps clear.
    var over: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let bar = geo.safeAreaInsets.top + over, height = bar + (over > 0 ? 16 : 28)
            LinearGradient(stops: [.init(color: Ink.bg.color(), location: max(0, bar - 4) / height), .init(color: Ink.bg.color().opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: height)
                .ignoresSafeArea()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
