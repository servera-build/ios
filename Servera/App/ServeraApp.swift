#if canImport(ActivityKit)
import ActivityKit
#endif
import SwiftUI
import UserNotifications

@main
struct ServeraApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            // -widgets home|tinted|clear|standby|lock|activity: what shows while the app is closed.
            if let page = UserDefaults.standard.string(forKey: "widgets") {
                WidgetGallery(page: page)
            } else {
                RootView().environment(delegate.model)
            }
            #else
            RootView().environment(delegate.model)
            #endif
        }
    }
}

/// The app's side of notifications: Apple's token goes to the push registry; one tapped opens the
/// place its `link` names (Destination); one that arrives while the app is open shows as a banner
/// all the same.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Demo.register()
        WindowPlaces.shared.start()
        UNUserNotificationCenter.current().delegate = self
        model.push.refresh(installations: model.installations.filter { !$0.isDemo })
        #if DEBUG
        // -demo YES opens the demo at launch (screenshots, UI tests).
        if UserDefaults.standard.bool(forKey: "demo") { model.startDemo() }
        #endif
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        model.push.tokenArrived(deviceToken, installations: model.installations.map(\.id))
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        model.push.tokenFailed(error)
    }

    // The completion handler forms, not the async ones: an async delegate method finishes on a
    // background thread, and UIKit asserts that a notification response's completion handler is
    // called on the main thread, so tapping a notification crashed the app.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let link = response.notification.request.content.userInfo["link"] as? String
        let done = UncheckedSendable(value: completionHandler)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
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

/// Carries a value the compiler cannot prove Sendable across a hop to the main queue, where it is
/// used once (a UIKit completion handler).
private struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
}

/// The installation that shows, or how to connect one; a pairing link from the camera or
/// another app asks before it connects, as a link can come from anyone.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var offered: PairingLink?
    @State private var window = WindowPlaces.shared.newest

    var body: some View {
        ZStack {
            if let installation = model.current {
                // Everything below keeps the address it was made with.
                InstallationFrame(installation, kept: WindowPlaces.shared.place(of: window)) { WindowPlaces.shared.keep($0, of: window) }
                    .id(installation.server)
                    .id(installation.id)
            } else {
                WelcomeView(onLink: { offered = $0 }, onDemo: { model.startDemo() }).transition(.opacity)
            }
        }
        .animation(.panel, value: model.current == nil)
        .onOpenURL { url in
            if let link = PairingLink(url) {
                offered = link
            } else if let destination = Destination(url) {
                model.open(destination)
            }
        }
        #if DEBUG
        // UI tests hand links in as launch arguments (-pairLink …, -openLink …): the system's
        // "Open in Servera?" prompt for a URL is not the app's to tap through.
        .task {
            DebugStart.look()
            if let text = UserDefaults.standard.string(forKey: "pairLink"), let link = PairingLink(text: text) { offered = link }
            if let text = UserDefaults.standard.string(forKey: "openLink"), let url = URL(string: text), let destination = Destination(url) {
                model.open(destination)
            }
            // -pushCheck <base64 of a relay payload>: what the notification service extension does
            // with it, shown as a local notification. The simulator's `simctl push` skips the
            // extension; only Apple's servers run it.
            if let text = UserDefaults.standard.string(forKey: "pushCheck"), let raw = Data(base64Encoded: text),
               let userInfo = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
                let content = UNMutableNotificationContent()
                content.title = "Servera"
                content.body = "New notification"
                content.sound = .default
                _ = PushBox.reveal(into: content, from: userInfo)
                let request = UNNotificationRequest(identifier: UUID().uuidString, content: content,
                                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false))
                try? await UNUserNotificationCenter.current().add(request)
            }
            // -activityCheck <base64 of a relay's Live Activity payload>: applied to the activities
            // running, as Apple would apply it (the simulator cannot receive one from the relay).
            if let text = UserDefaults.standard.string(forKey: "activityCheck"), let raw = Data(base64Encoded: text) {
                await DeployActivities.apply(raw)
            }
            // -notifyDemo "title|body": a notification eight seconds later, for the store's pictures.
            if let text = UserDefaults.standard.string(forKey: "notifyDemo") {
                for activity in Activity<DeployAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
                let parts = text.split(separator: "|", maxSplits: 1).map(String.init)
                let center = UNUserNotificationCenter.current()
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                let content = UNMutableNotificationContent()
                content.title = parts.first ?? ""
                content.body = parts.count > 1 ? parts[1] : ""
                content.sound = .default
                try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content,
                                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 8, repeats: false)))
            }
            // -activityDemo <phase>: a Live Activity for the demo's api, for the store's pictures.
            if let phase = UserDefaults.standard.string(forKey: "activityDemo") {
                UNUserNotificationCenter.current().removeAllDeliveredNotifications()
                DeployActivities.startDemo(phase: phase)
            }
        }
        #endif
        .dialog(item: $offered, size: .small) { ConnectSheet(link: $0) }
    }
}
