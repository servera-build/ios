import SwiftUI

// Whatever ends the app, a window comes back where it was (docs/design.md, "Three distances").

/// A place of an installation, as a window remembers it. Whatever is added to a Place later has to be
/// optional: one that does not read is as good as none, and the window starts at every project.
struct WindowPlace: Codable, Hashable, Sendable {
    let installation: UUID
    let place: Place

    /// Where a window on this installation starts.
    static func start(_ kept: WindowPlace?, on installation: UUID) -> Place? {
        kept?.installation == installation ? kept?.place.kept(names: true) : nil
    }
}

extension Place {
    /// What of it is worth coming back to: the page, and not what was going on there. A question, a page
    /// with something begun, a shell, a search and a line that was open are over when the app is.
    /// `names`: whether the name of what is open in a database may be kept; that of a key may be a secret.
    func kept(names: Bool) -> Place {
        var place = self
        place.page = nil
        place.terminal = false
        place.look = nil
        let inData = service != nil && servicePlace == .data
        if !inData { place.section = nil }
        if !inData || !names || place.open?.hasPrefix(DataPlace.newDocument) == true { place.open = nil }
        return place
    }
}

extension Installation {
    /// Whether windows come back to it: neither the demo nor what a launch argument names is there at the next
    /// start. `-comesBack YES` has a check see it all the same.
    var comesBack: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "comesBack") { return true }
        #endif
        return !isDemo && !isDebug
    }
}

/// Stands where a page says that something is not there. A person who asked for it reads that; where the
/// window only came back to it, nobody did, and the nearest place that still is shows instead.
private struct NotHere: ViewModifier {
    let leave: (inout Place) -> Void
    @Environment(Route.self) private var route

    func body(content: Content) -> some View {
        if route.cameBack {
            Color.clear.onAppear {
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { route.settle(leave) }
            }
        } else {
            content
        }
    }
}

extension View {
    /// For the words of a page whose thing is gone; `leave` takes just that thing out of the place.
    func notHere(_ leave: @escaping (inout Place) -> Void) -> some View { modifier(NotHere(leave: leave)) }
}

#if os(iOS)
/// Where the windows of an iPhone or iPad are, by the name the system has for each. SceneStorage would be the
/// system's own way, but iOS writes it only once the app is in the background, and throws it away when the app
/// crashed. A window has the same name after a crash, and a new one after a person closed it in the app
/// switcher, which is to start anew.
@MainActor
final class WindowPlaces {
    static let shared = WindowPlaces()

    private static let key = "windowPlaces"
    private let defaults: UserDefaults
    private var places: [String: WindowPlace] = [:]
    /// What the next start finds.
    private var stored: [String: WindowPlace] {
        didSet { if stored != oldValue { defaults.set(try? JSONEncoder().encode(stored), forKey: Self.key) } }
    }
    /// The window that is being made, for its first view to ask.
    private(set) var newest = ""

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        stored = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: WindowPlace].self, from: $0) } ?? [:]
    }

    /// Before the first window is made.
    func start() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: nil) { note in
            guard let scene = note.object as? UIWindowScene else { return }
            MainActor.assumeIsolated {
                guard case let session = scene.session, session.role == .windowApplication else { return }
                self.connect(session.persistentIdentifier, open: UIApplication.shared.openSessions.map(\.persistentIdentifier))
            }
        }
        // Closed in the switcher while it was in front, a window keeps its name, but the app hears of it.
        center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { if UIApplication.shared.connectedScenes.isEmpty { self.closed() } }
        }
    }

    /// A window is about to show. What is stored of it goes, until its page has stood for a while: a page that
    /// ends the app does so once and not at every start. Windows that are not open any more are forgotten.
    func connect(_ window: String, open: [String]) {
        newest = window
        // One that connects again while the app runs is known better than it is stored.
        places[window] = places[window] ?? stored[window]
        stored = stored.filter { $0.key != window && open.contains($0.key) }
    }

    func place(of window: String) -> WindowPlace? { places[window] }

    func keep(_ place: WindowPlace, of window: String) {
        places[window] = place
        stored[window] = place
    }

    /// This device is not paired with it any more.
    func forget(_ installation: UUID) {
        places = places.filter { $0.value.installation != installation }
        stored = stored.filter { $0.value.installation != installation }
    }

    /// A person closed them.
    func closed() { (places, stored) = ([:], [:]) }
}
#endif
