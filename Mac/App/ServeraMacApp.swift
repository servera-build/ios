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

        Settings {
            MacSettingsWindow()
                .macStyle()
                .environment(delegate.model)
        }
        .defaultSize(width: 920, height: 680)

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
        UNUserNotificationCenter.current().delegate = self
        let model = self.model
        LiveNotifier.shared.start { model.installations.filter { !$0.isDemo } }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demo") { model.startDemo() }
        MacDebug.launched(model: model)
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { MacLinks.shared.handle(url, model: model) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let link = response.notification.request.content.userInfo["link"] as? String
        let done = MacUncheckedSendable(value: completionHandler)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                NSApp.activate()
                if let link, let url = URL(string: link), let destination = Destination(url) { self.model.open(destination) }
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

    func handle(_ url: URL, model: AppModel) {
        if let link = PairingLink(url) {
            offered = link
        } else if let destination = Destination(url) {
            model.open(destination)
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
