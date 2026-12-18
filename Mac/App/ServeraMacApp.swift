import SwiftUI
import UserNotifications

/// Servera on the Mac: the iPhone app's screens in a Mac window. A sidebar holds the workspace and
/// its projects, the project's canvas fills the window with the dashboard's floating service panel,
/// a project can open in a window of its own, Settings is the Mac's Settings window, and the menu
/// bar shows how everything is doing.
@main
struct ServeraMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Servera", id: "main") {
            MacRootView()
                .macStyle()
                .environment(delegate.model)
        }
        .defaultSize(width: 1320, height: 860)
        .windowToolbarStyle(.unified)
        // Links go to the app delegate, and on to the window in front: none opens a window of its own.
        .handlesExternalEvents(matching: [])
        .commands { MacCommands(model: delegate.model) }

        WindowGroup("Project", id: "project", for: MacProjectRef.self) { $ref in
            if let ref {
                MacProjectWindow(ref: ref)
                    .macStyle()
                    .environment(delegate.model)
            }
        }
        .defaultSize(width: 1240, height: 820)
        .windowToolbarStyle(.unified)
        .handlesExternalEvents(matching: [])

        // Settings is a window like the others, not SwiftUI's Settings scene: that one's title bar
        // left the split view's sidebar button below the window's buttons instead of beside them.
        // ⌘, and Servera → Settings… open it (MacCommands).
        Window("Settings", id: MacSettingsWindow.id) {
            MacSettingsWindow()
                .macStyle()
                .environment(delegate.model)
        }
        .defaultSize(width: 920, height: 680)
        .windowToolbarStyle(.unified(showsTitle: false))
        .handlesExternalEvents(matching: [])

        MenuBarExtra {
            MacStatusMenu()
                .environment(delegate.model)
        } label: {
            MacStatusIcon()
        }
        .menuBarExtraStyle(.window)
    }
}

/// A project, as a window remembers it.
struct MacProjectRef: Codable, Hashable {
    let installationID: UUID
    let projectID: UUID
}

/// The app's side of notifications and links: a tapped notification opens the place its `link`
/// names; one that arrives while the app is in front shows all the same.
@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Demo.register()
        MacAppearance.apply()
        UNUserNotificationCenter.current().delegate = self
        let model = self.model
        LiveNotifier.shared.start { model.installations.filter { !$0.isDemo } }
        _ = MacUpdater.shared
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demo") { model.startDemo() }
        MacDebug.launched(model: model)
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MacActive.shared.ensureMain()
        for url in urls { MacLinks.shared.handle(url, model: model) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let link = response.notification.request.content.userInfo["link"] as? String
        let done = MacUncheckedSendable(value: completionHandler)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                NSApp.activate()
                if let link, let url = URL(string: link), let destination = Destination(url) {
                    MacActive.shared.ensureMain()
                    self.model.open(destination)
                }
            }
            done.value()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

struct MacUncheckedSendable<T>: @unchecked Sendable {
    let value: T
}

/// Links handed to the app (servera://pair, servera://open): a pairing link asks before it
/// connects, as a link can come from anyone.
@MainActor
@Observable
final class MacLinks {
    static let shared = MacLinks()
    var offered: PairingLink?
    /// A dashboard address to follow, for the main window of its installation.
    var dashboard: MacDashboardLink?
    /// A project's section a dashboard address asked for, for its project's window.
    var section: (project: UUID, section: MacProjectSection, settings: ProjSettingsSection?, query: String?)?
    /// Why a link handed over could not be opened.
    var failure: String?
    /// A section of a service's Settings to bring into view when it opens (a link's `section`, a
    /// "needs attention" fix).
    var serviceSection: (service: UUID, section: String)?

    /// Opens a link: a pairing link asks first; the app's own links and dashboard addresses of a
    /// paired installation go to their place. Returns whether the link was one of those.
    @discardableResult
    func handle(_ url: URL, model: AppModel) -> Bool {
        if let link = PairingLink(url) {
            offered = link
        } else if let destination = Destination(url) {
            model.open(destination)
        } else if let link = MacDashboardLink(url, installations: model.installations) {
            if model.currentID != link.installationID { model.select(link.installationID) }
            dashboard = link
        } else {
            failure = url.scheme?.hasPrefix("http") == true
                ? "\(url.host() ?? "That address") is not an installation this Mac is connected to."
                : "This is not a Servera link."
            return false
        }
        return true
    }
}

/// How the app looks: as the Mac does, or always light or dark (the dashboard's Appearance).
enum MacAppearance: String, CaseIterable, Identifiable, Sendable {
    case automatic, light, dark

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    @MainActor static var current: MacAppearance {
        get { UserDefaults.standard.string(forKey: "appearance").flatMap(MacAppearance.init(rawValue:)) ?? .automatic }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "appearance")
            apply()
        }
    }

    @MainActor static func apply() {
        switch current {
        case .automatic: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

extension View {
    /// The Mac's defaults for the shared screens: their own fields and buttons draw the dashboard's
    /// look, so AppKit's bezels stay out of the way.
    func macStyle() -> some View {
        self
            .textFieldStyle(.plain)
            .buttonStyle(.borderless)
            // The shared menus draw their own chevrons, as iOS shows none.
            .menuIndicator(.hidden)
            .toggleStyle(.switch)
            .tint(Theme.fg)
            .environment(\.horizontalSizeClass, .regular)
    }
}

extension EnvironmentValues {
    /// The service a Settings page is for, so it can take a section asked for it.
    @Entry var macServiceID: UUID?
}
