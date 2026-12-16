import SwiftUI

@main
struct ServeraApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

/// The installation that shows, or how to connect one; a pairing link from the camera or
/// another app asks before it connects, as a link can come from anyone.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var offered: PairingLink?

    var body: some View {
        Group {
            if let installation = model.current {
                InstallationView(installation: installation)
                    .id(installation.id)
            } else {
                WelcomeView(onLink: { offered = $0 })
            }
        }
        .onOpenURL { url in
            if let link = PairingLink(url) { offered = link }
        }
        #if DEBUG
        // UI tests hand a pairing link in as a launch argument (-pairLink …): the system's
        // "Open in Servera?" prompt for a URL is not the app's to tap through.
        .task {
            if let text = UserDefaults.standard.string(forKey: "pairLink"), let link = PairingLink(text: text) { offered = link }
        }
        #endif
        .sheet(item: $offered) { link in
            ConnectSheet(link: link)
        }
    }
}

extension PairingLink: Identifiable {
    var id: String { code }
}
