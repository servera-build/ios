import SwiftUI

/// Where a window is, and the ways from there: every link, menu, key and row changes this and
/// nothing else.
@MainActor
@Observable
final class Route {
    /// SwiftUI may draw just before a new value is stored, when it still has something else to draw. What is drawn
    /// then reads the old place and hears of no change after it: at a start the page was open and the bar stood
    /// at every project. So the change is told once more when it is there; nobody else is listening by then.
    private(set) var place = Place() { didSet { if place != oldValue { withMutation(keyPath: \.place) {} } } }
    private var before: [Place] = []
    private var after: [Place] = []
    /// Where the window last was at each distance.
    private var last: [Int: Place] = [:]

    /// Search (⌘K) is open.
    var searching = false { didSet { if searching { hang(nil) } } }
    /// Something is being added to the project in view, or a project is being started.
    var adding: AddRequest? {
        didSet {
            if adding != oldValue { begun["add"] = nil }
            if adding != nil { hang(nil) }
        }
    }
    /// A service is about to be stopped or deleted.
    var asking: ServiceQuestion?
    /// The list of what needs someone is open.
    var showingState = false { didSet { if showingState { hang(\.showingState) } } }
    /// The account's menu, where the app draws it itself.
    var showingAccount = false { didSet { if showingAccount { hang(\.showingAccount) } } }
    /// Search or Add lies over the page and the bar: nothing opens from the bar under it.
    var covered: Bool { searching || adding != nil }
    /// Something hangs from the bar over the page: Esc is its.
    var hangs: Bool { showingState || showingAccount }
    /// One thing hangs at a time, and none under what opens over the page.
    private func hang(_ one: KeyPath<Route, Bool>?) {
        if one != \.showingState, showingState { showingState = false }
        if one != \.showingAccount, showingAccount { showingAccount = false }
    }
    /// A dialog that belongs to no page (FrameDialog).
    var dialog: FrameDialog? { didSet { if dialog != nil { hang(nil) } } }
    /// A folder was dropped or chosen, to be put online (FolderHost).
    var folder: FolderAsk?
    /// The list of shortcuts is open.
    var showingShortcuts = false { didSet { if showingShortcuts { hang(nil) } } }

    /// What Add opens with: its first page, or one thing at once.
    struct AddRequest: Identifiable, Equatable {
        let id = UUID()
        var start: String?
    }

    /// The window came back to this place at a start, and nobody has gone anywhere in it since.
    private(set) var cameBack: Bool

    init(_ place: Place = Place(), cameBack: Bool = false) { (self.place, self.cameBack) = (place, cameBack) }

    /// The place as a page at a distance has it: where the window is or, for a page on its way out,
    /// where it was, so that nothing in it changes under the eye while it leaves.
    func seen(at distance: Int) -> Place { place.distance >= distance ? place : last[distance] ?? place }

    private func arrive(at next: Place) {
        cameBack = false
        for distance in 0..<3 where place.distance >= distance { last[distance] = place }
        if next.page != place.page { work = nil }
        if next.page != place.page || next.project != place.project || next.home != place.home { begun = [:] }
        place = next
    }

    /// Goes to a place. Changing only what is in view there (a pane, an environment) is a step too.
    func go(_ change: (inout Place) -> Void) {
        var next = place
        change(&next)
        go(to: next)
    }

    func go(to next: Place) {
        guard next != place else { return }
        before.append(place)
        if before.count > 60 { before.removeFirst() }
        after = []
        arrive(at: next)
    }

    /// Changes the place without a step to come back to: a pane chosen for the person, a section
    /// that has been shown.
    func settle(_ change: (inout Place) -> Void) { change(&place) }

    /// What the things in view are called, for the bar: a page that reads one says its name here.
    var names: [UUID: String] = [:]
    /// The extensions among them whose code Servera has not read: the bar marks their pages. One that is being removed
    /// has no pages any more, and says it where it says that.
    var unreviewed: Set<UUID> = []
    func names(_ ext: InstalledExtension) {
        if names[ext.id] != ext.name { names[ext.id] = ext.name }
        let marked = !ext.standing.reviewed && !ext.isLeaving
        if unreviewed.contains(ext.id) != marked { if marked { unreviewed.insert(ext.id) } else { unreviewed.remove(ext.id) } }
    }
    /// What Escape does on the page in view, where it is not the way out: a step back in it, or
    /// nothing while something typed there would be lost.
    var escape: (() -> Void)?
    /// What the full page in view has in hand. It outlasts the view, which is made anew when a phone unfolds
    /// or a window changes from narrow to wide.
    @ObservationIgnored var work: AnyObject?
    /// The page of an extension that is drawn anew in another place of the stack.
    @ObservationIgnored var handed: ExtensionScreen?
    /// What was begun in Add, by where it stands, for the same reason.
    @ObservationIgnored var begun: [String: AddModel] = [:]
    /// A Compose file that was dropped, for the import page to start with.
    var compose: String?

    // MARK: Asked for

    /// Adds to the project in view; outside one, starts a project.
    func add(_ start: String? = nil) {
        if place.project == nil { show(.newProject) } else { adding = AddRequest(start: start) }
    }

    /// A look at the map asked for by a menu or a key.
    struct MapLook: Equatable {
        enum Kind { case closer, farther, actual, all }
        let kind: Kind
        let id = UUID()
    }
    var mapLook: MapLook?
    func look(_ kind: MapLook.Kind) { mapLook = MapLook(kind: kind) }

    // MARK: Ways

    func home(_ to: HomePlace = .projects) {
        go { $0.leaveProject(); $0.page = nil; $0.server = nil; $0.pane = nil; $0.leaveExtension(); $0.home = to }
    }

    func open(project id: UUID, environment: UUID? = nil, at place: ProjectPlace = .services) {
        go { p in
            p.leaveProject()
            p.page = nil
            // Going back from a project leads to the projects, wherever it was opened from.
            p.home = .projects
            p.project = id
            p.environment = environment
            p.projectPlace = place
        }
    }

    func open(service id: UUID, at place: ServicePlace = .overview, section: String? = nil, target: String? = nil) {
        go { p in
            p.leaveService()
            p.projectPlace = .services
            p.service = id
            p.servicePlace = place
            p.section = section
            // The row of the pane that lights up.
            if let target { p.asked.requests = target }
        }
    }

    func open(volume id: UUID, at place: ServicePlace = .overview) {
        go { p in
            p.leaveService()
            p.projectPlace = .services
            p.volume = id
            p.servicePlace = place
        }
    }

    func open(terminal id: UUID) {
        go { p in
            if p.service != id { p.leaveService(); p.service = id; p.servicePlace = .overview }
            p.projectPlace = .services
            p.terminal = true
        }
    }

    /// The project's Logs, showing what `query` asks for.
    func open(logs query: String?) {
        go { $0.leaveService(); $0.projectPlace = .logs; $0.asked.q = query ?? "" }
    }

    func open(deployment id: UUID) { go { $0.servicePlace = .deployments; $0.deployment = id } }

    func open(settings pane: SettingsPane?) {
        go { $0.leaveProject(); $0.page = nil; $0.server = nil; $0.home = .settings; $0.pane = pane; $0.leaveExtension() }
    }

    func open(extension id: UUID) { go(to: Place(extensionID: id, page: nil)) }

    /// `asking`: whether Servera itself moves there.
    func open(server id: UUID, asking: Bool = false) {
        // Asked on its own page, there is no step to come back from.
        if asking, place.distance == 0, place.page == nil, place.home == .servers, place.server == id { return settle { $0.section = Place.moveHome } }
        go { $0.leaveProject(); $0.page = nil; $0.home = .servers; $0.server = id; $0.section = asking ? Place.moveHome : nil }
    }

    /// Goes where a link, a row or a notification leads. A question is asked over the place one is at,
    /// and answering it leads back there.
    func follow(_ next: Place) {
        cameBack = false
        guard let page = next.page, next.question != nil else { return go(to: next) }
        (searching, showingState, showingAccount) = (false, false, false)
        show(page)
    }

    /// Something is begun that a page over it would end.
    var isBusy: Bool { work != nil || adding != nil || place.page == .newProject }

    func show(_ page: FullPage) { go { $0.page = page } }

    /// One step back from what is in view, whatever way it was reached.
    func farther() { if let place = place.farther { go(to: place) } }

    // MARK: Back and forward

    var canGoBack: Bool { !before.isEmpty }
    var canGoForward: Bool { !after.isEmpty }

    func back() {
        guard let earlier = before.popLast() else { return }
        after.append(place)
        arrive(at: earlier)
    }

    func forward() {
        guard let next = after.popLast() else { return }
        before.append(place)
        arrive(at: next)
    }
}
