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
    #if os(macOS)
    @Environment(Session.self) private var session
    @Environment(\.barWidth) private var barWidth
    #endif

    var body: some View {
        #if os(macOS)
        let room = BarRoom.path(in: barWidth, words: Places(place, route: route, session: session, model: model)?.words.map(\.label) ?? [], saysMore: model.needsUnanswered)
        // Three names in less than this would each be a few letters; then the environment stands under the last one, and
        // in still less an arrow stands for the project.
        let several = place.project.map { model.open($0).environments.count > 1 } == true
        let short = tight || room < 330 && place.distance == 2 && several
        AtMost(width: room) { names(short: short) }.environment(\.isTight, short).environment(\.isBrief, short || room < 480)
        #else
        names(short: tight)
        #endif
    }

    private func names(short tight: Bool) -> some View {
        PathRow {
            // In a small window the arrow stands for the names that have no room, as on a phone.
            if tight, place.page == nil, place.distance == 2 { backButton } else if wide { markButton } else if place.fartherOnPhone != nil { backButton } else { mark }
            if place.page != nil {
                if place.page == .newProject { WorkspaceMenu().givesWay(.last) }
            } else if !wide, let title {
                PathLabel(title).givesWay(.last)
                if let id = place.extensionID, place.extensionPages != nil, route.unreviewed.contains(id) { StandingMark(reviewed: false, size: 18, says: true).padding(.trailing, 8) }
            } else if let id = place.project {
                PathNames(project: model.open(id), name: name(of: model.open(id)), place: place)
            } else {
                WorkspaceMenu().givesWay(.last)
            }
        }
        .lineLimit(1)
    }

    /// A phone's page of its own inside a place says what it is; the arrow before it leads back.
    private var title: String? {
        if place.terminal { return "Terminal" }
        if place.deployment != nil { return "Deployment" }
        if place.distance == 2 {
            if place.servicePlace == .data { return place.open.map { DataPlace.title($0, in: place.section, of: place.project.flatMap { model.open($0).services }?.first { $0.id == place.service }?.service.template) } }
            return nil
        }
        if place.distance == 1 { return place.projectPlace == .settings ? place.projectPane?.label : nil }
        if let server = place.server { return route.names[server] ?? "Server" }
        guard place.home == .settings, let pane = place.pane else { return nil }
        return place.extensionID.map { route.names[$0] ?? "Extension" } ?? pane.label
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
        Button { if wide { route.farther() } else if let place = place.fartherOnPhone { route.go(to: place) } } label: {
            Icon(.chevronLeft, size: 22).foregroundStyle(.fg).frame(width: 36, height: Size.target)
        }
        .buttonStyle(QuietRound())
        .padding(.leading, wide ? 0 : -8)
        .accessibilityLabel("Back")
        .accessibilityIdentifier("back")
    }
}

/// The names inside a project, as the room there is lets them stand. Where they have too little, the title of a pull
/// request gives way first, then the project, then the environment, and what is open last.
private struct PathNames: View {
    let project: ProjectModel
    let name: String
    let place: Place
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide
    @Environment(\.isTight) private var tight
    @Environment(\.isBrief) private var brief

    var body: some View {
        let several = project.environments.count > 1, preview = project.environment?.preview != nil
        if place.distance == 2 {
            if wide, !tight {
                Button { route.farther() } label: { PathLabel(name, leads: true) }.buttonStyle(QuietRound())
                    .givesWay(preview ? .next : .first, keeps: PathRow.known(name, most: 80))
                if several, !brief {
                    PathStep()
                    EnvironmentMenu(project: project, leads: true).givesWay(preview ? .first : .next, keeps: preview ? PathRow.number : 80)
                }
                PathStep()
            }
            ServiceMenu(project: project, place: place).givesWay(.last)
        } else {
            ProjectMenu(project: project, name: name)
                .givesWay(!wide || !several ? .last : preview ? .next : .first, keeps: wide && several ? PathRow.known(name, most: 112) : 0)
            // On a phone it stands under the project's name, and in its menu.
            if several, wide {
                PathStep()
                // Only its number: that is whole.
                EnvironmentMenu(project: project).givesWay(preview ? .first : .last, keeps: !preview ? 0 : brief ? .infinity : PathRow.number)
            }
        }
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
    /// In small words under the name: the environment, where the path has no room for it.
    var under: String?
    /// The widest its words are, however much room there is.
    var most = CGFloat.infinity
    @Environment(\.isTight) private var tight
    @Environment(\.isWide) private var wide

    init(_ text: String, leads: Bool = false, menu: Bool = false, news: Bool = false, image: AnyView? = nil, under: String? = nil, most: CGFloat = .infinity) {
        self.under = under
        self.most = most
        self.text = text
        self.leads = leads
        self.menu = menu
        self.news = news
        self.image = image
    }

    var body: some View {
        Group {
            // With little room the arrow goes before the name does, and on a phone the picture after it.
            if menu, tight || !wide {
                ViewThatFits(in: .horizontal) {
                    label(arrow: true)
                    label(arrow: false)
                    if !wide, image != nil { label(arrow: false, pictured: false) }
                }
            } else { label(arrow: menu) }
        }
        .contentShape(.capsule)
    }

    private func label(arrow: Bool, pictured: Bool = true) -> some View {
        HStack(spacing: 6) {
            if pictured { image }
            VStack(alignment: .leading, spacing: 0) {
                AtMost(width: most) { Text(text).type(.lead, leads ? .regular : .semibold).truncationMode(.tail) }
                if let under { Text(under).type(.micro).foregroundStyle(.fgMuted) }
            }
            .lineLimit(1)
            if news { Circle().fill(.fg).frame(width: 6, height: 6).accessibilityLabel("Invitation") }
            if arrow { Icon(.chevronDown, size: 14).foregroundStyle(.fgSubtle) }
        }
        .foregroundStyle(leads ? .fgMuted : .fg)
        .padding(.horizontal, tight ? 6 : 10)
        .frame(height: 36)
    }
}

/// As wide as its words are, up to a width; with less room than that, they give way.
private struct AtMost: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(most(proposal)) ?? .zero
    }

    private func most(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: min(proposal.width ?? .infinity, width), height: proposal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // What it was measured with: a row that is offered just what it took shares it out otherwise and cuts a name.
        subviews.first?.place(at: bounds.origin, proposal: most(proposal))
    }
}

/// The names of the path beside each other. Where they have less room than they want, one after the other gives way,
/// each as far as it may; what is no name keeps its width.
struct PathRow: Layout {
    enum Turn: Int, Comparable {
        case first, next, last, never
        static func < (a: Turn, b: Turn) -> Bool { a.rawValue < b.rawValue }
    }

    struct Part: Equatable {
        var wants: CGFloat
        var turn = Turn.never
        var keeps: CGFloat = 0
    }

    struct Way: LayoutValueKey { static let defaultValue = (turn: Turn.never, keeps: CGFloat.zero) }

    private static let gap: CGFloat = 2
    /// The number of a pull request with its mark and its arrow, and the first of its title.
    static let number: CGFloat = 136

    /// What a name keeps to be known by: never more than it fills, which would leave a gap after a short one.
    static func known(_ name: String, most: CGFloat) -> CGFloat { min(most, CGFloat(name.count) * 0.4 * TypeStep.lead.points) }

    static func share(_ room: CGFloat, among parts: [Part]) -> [CGFloat] {
        var widths = parts.map(\.wants), over = widths.reduce(0, +) - room
        for turn in [Turn.first, .next, .last] {
            for i in parts.indices where parts[i].turn == turn && over > 0 {
                let given = min(over, max(0, widths[i] - parts[i].keeps))
                widths[i] -= given
                over -= given
            }
        }
        return widths
    }

    private func widths(_ proposal: ProposedViewSize, _ subviews: Subviews) -> [CGFloat] {
        let room = (proposal.width ?? .infinity) - Self.gap * CGFloat(max(0, subviews.count - 1))
        let parts = subviews.map { Part(wants: $0.sizeThatFits(.unspecified).width, turn: $0[Way.self].turn, keeps: $0[Way.self].keeps) }
        // A name is cut after a letter, not at a point: what it then leaves is no gap before the next one.
        return zip(Self.share(room, among: parts), zip(parts, subviews)).map { width, of in
            width < of.0.wants ? min(width, of.1.sizeThatFits(ProposedViewSize(width: width, height: nil)).width) : width
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = widths(proposal, subviews)
        let height = zip(subviews, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: proposal.height)).height }.max() ?? 0
        return CGSize(width: widths.reduce(0, +) + Self.gap * CGFloat(max(0, widths.count - 1)), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(proposal, subviews)) {
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + Self.gap
        }
    }
}

private extension View {
    func givesWay(_ turn: PathRow.Turn, keeps: CGFloat = 0) -> some View { layoutValue(key: PathRow.Way.self, value: (turn, keeps)) }
}

/// The path, the places and the actions on one line that is never wider than its room: the places stand
/// in the middle for as long as the path has room beside them, then the path gives way, then they scroll.
struct BarLayout: Layout {
    var gap: CGFloat = 8
    /// The least the path keeps.
    static let leastPath: CGFloat = 140

    /// Where the places start, how wide they are, and how wide the path is.
    static func fit(_ width: CGFloat, path: CGFloat, places: CGFloat, actions: CGFloat, gap: CGFloat) -> (path: CGFloat, places: ClosedRange<CGFloat>) {
        let end = max(0, width - actions - gap)
        let places = min(places, max(0, end - gap - min(path, leastPath)))
        let path = min(path, max(0, end - gap - places))
        let start = max(path + gap, min((width - places) / 2, end - places))
        return (path, start...(start + places))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let ideal = sizes.reduce(0) { $0 + $1.width } + gap * CGFloat(max(0, sizes.count - 1))
        return CGSize(width: proposal.replacingUnspecifiedDimensions(by: CGSize(width: ideal, height: 0)).width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        let fit = Self.fit(bounds.width, path: ideal[0], places: ideal[1], actions: ideal[2], gap: gap)
        let place = { (view: LayoutSubview, x: CGFloat, width: CGFloat) in
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: bounds.height))
        }
        place(subviews[0], 0, fit.path)
        place(subviews[1], fit.places.lowerBound, fit.places.upperBound - fit.places.lowerBound)
        place(subviews[2], bounds.width - ideal[2], ideal[2])
    }
}

#if os(macOS)
/// A Mac's toolbar drops an item for which there is no room: Search, how everything is, the person. So
/// the path takes only what the others leave, worked out before anything is laid out.
enum BarRoom {
    /// The widths at which the bar is made anew. Between them it keeps what fits the narrower one.
    static let steps: [CGFloat] = [800, 870, 950, 1024, Size.roomy, 1190, 1280, 1360, 1440, 1600]

    static func step(_ width: CGFloat) -> CGFloat { steps.last { $0 <= width } ?? steps[0] }

    static func path(in width: CGFloat, words: [String], saysMore: Bool = false) -> CGFloat {
        let tight = width < Size.roomy, air = PlaceWords.air(words.count, in: width)
        let font = NSFont.systemFont(ofSize: TypeStep.body.points, weight: .medium)
        let places = words.reduce(0) { $0 + ceil(($1 as NSString).size(withAttributes: [.font: font]).width) + 2 * air }
        // The window's own buttons, the actions with the longest the state may say, and what the toolbar keeps between them.
        return width - 92 - places - (!tight ? 242 : saysMore ? 176 : 174) - 10
    }
}
#endif

extension EnvironmentValues {
    /// A laptop's page in a small window: the bar says less, so that all of it stays there.
    @Entry var isTight = false
    /// The path has no room for the environment beside the names of a project and a service, nor for a pull request's title.
    @Entry var isBrief = false
    #if os(macOS)
    /// The least the window's bar is wide until it is measured again.
    @Entry var barWidth = BarRoom.steps[0]
    #endif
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
        /// An update can be taken there.
        var update = false
    }

    let words: [Word]
    let current: String
    /// What the words belong to: another one brings its own in.
    let level: AnyHashable
    var floats = false
    let choose: (String) -> Void
    @Namespace private var space
    #if os(macOS)
    @Environment(\.barWidth) private var barWidth
    #else
    @Environment(\.isTight) private var tight
    #endif
    /// There are more words past an end of the row.
    @State private var more = (before: false, after: false)

    var body: some View {
        rows
            .padding(floats ? 4 : 0)
            .id(level)
            .transition(.opacity.animation(.surface))
            .sensoryFeedback(.selection, trigger: current)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Places")
    }

    /// Where there is little room the words give up air, and then they scroll.
    @ViewBuilder
    private var rows: some View {
        #if os(macOS)
        row(air: Self.air(words.count, in: barWidth))
        #else
        ViewThatFits(in: .horizontal) {
            row(air: floats ? 10 : tight ? 8 : 12)
            row(air: floats ? 7 : 6)
            row(air: 5)
            scrolling
        }
        #endif
    }

    #if os(macOS)
    static func air(_ words: Int, in width: CGFloat) -> CGFloat { width >= 1280 ? 12 : words > 5 && width < Size.roomy || width < 950 ? 5 : 8 }
    #endif

    private var scrolling: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) { row(air: 9) }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onScrollGeometryChange(for: [Bool].self) { [$0.visibleRect.minX > 1, $0.visibleRect.maxX < $0.contentSize.width - 1] } action: { more = ($1[0], $1[1]) }
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(more.before ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: 24)
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(more.after ? 0 : 1)], startPoint: .leading, endPoint: .trailing).frame(width: 24)
                    }
                }
                .clipShape(.capsule)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: current, initial: true) { withAnimation(.panel) { reader.scrollTo(current, anchor: .center) } }
        }
    }

    private func row(air: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(words) { word in
                let on = word.id == current
                Button { choose(word.id) } label: {
                    Text(word.label)
                        .type(floats ? .caption : .body, .medium)
                        .foregroundStyle(on ? .fg : .fgMuted)
                        .lineLimit(1)
                        .fixedSize()
                        .updateMark(word.update)
                        .padding(.horizontal, air)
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
        .animation(.panel, value: current)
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
            // The one place there is needs no word.
            guard places.count > 1 else { return nil }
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
            words = HomePlace.allCases.filter { $0 != .servers || session.isAdmin }.map { .init(id: $0.rawValue, label: $0.label, update: $0 == .settings && model.needs?.updates.isEmpty == false) }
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
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(\.isWide) private var wide
    @Environment(\.isTight) private var tight
    /// While nobody answers there is nothing to add to and little to find, and their room goes to the
    /// words that say so and to the name of what is open.
    private var waits: Bool { (tight || !wide) && model.needsUnanswered }

    var body: some View {
        HStack(spacing: Size.target > 40 ? 0 : 2) {
            if !waits { BarButton(.search, "Search", keys: "⌘K") { route.searching = true } }
            if !waits, AddSurface.mayAdd(place.project.map(model.open), session, model) {
                BarButton(.plus, place.project == nil ? "New Project" : "Add", keys: place.project == nil ? "⇧⌘N" : "⌘N") { route.add() }
                    // Until it is known who is here, only its room.
                    .opacity(session.user == nil ? 0 : 1)
                    .disabled(session.user == nil)
            }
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
    @State private var hovered = false

    init(_ icon: Icons, _ label: String, keys: String? = nil, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.keys = keys
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Icon(icon, size: Size.target > 40 ? 20 : 18).foregroundStyle(hovered ? .fg : .fgMuted).frame(width: 36, height: 36)
                .padding(.vertical, (Size.target - 36) / 2)
        }
        .buttonStyle(QuietRound())
        .onHover { hovered = $0 }
        .animation(.press, value: hovered)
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
