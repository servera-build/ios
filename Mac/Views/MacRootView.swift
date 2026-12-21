import SwiftUI

/// The main window: the installation in view, or how to connect one. A pairing link opened from
/// anywhere asks before it connects.
struct MacRootView: View {
    @Environment(AppModel.self) private var model
    @State private var links = MacLinks.shared

    var body: some View {
        Group {
            if let installation = model.current {
                MacInstallationScope(installation: installation) {
                    MacMainView(installation: installation)
                }
                .id(installation.id)
            } else {
                // The entrance runs under a clear title bar: no title strip over its two halves.
                WelcomeView(onLink: { links.offered = $0 }, onDemo: { model.startDemo() })
                    .navigationTitle("Servera")
                    .toolbar(removing: .title)
                    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                    .ignoresSafeArea(.container, edges: .top)
            }
        }
        .macWindowRoot()
        #if DEBUG
        .background(MacDebugSettingsOpener())
        #endif
        .sheet(item: $links.offered) { link in
            ConnectSheet(link: link)
                .frame(width: 460, height: 380)
        }
    }
}

extension PairingLink: Identifiable {
    var id: String { code }
}

/// What every screen of an installation reads from its environment: who is signed in and the
/// workspace in view, where Settings is asked to open, the template marks newer than the app, and
/// the terminals of the project in view.
struct MacInstallationScope<Content: View>: View {
    let installation: Installation
    @ViewBuilder var content: Content

    var body: some View {
        MacHomeGate(installation: installation) {
            MacInstallationState(installation: installation) { content }
                // Everything below keeps the address it was made with.
                .id(installation.server)
        }
    }
}

private struct MacInstallationState<Content: View>: View {
    let installation: Installation
    @ViewBuilder var content: Content
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var session: Session
    @State private var router = AppRouter()
    @State private var marks: RemoteMarks
    @State private var terminals = TermSessions()
    /// The installation's change stream: screens load again when something they show changes.
    @State private var live: LiveChanges

    init(installation: Installation, @ViewBuilder content: () -> Content) {
        self.installation = installation
        self.content = content()
        _session = State(initialValue: Session(installation: installation))
        _marks = State(initialValue: RemoteMarks(installation: installation))
        _live = State(initialValue: LiveChanges(installation: installation))
    }

    var body: some View {
        content
            .environment(session)
            .environment(router)
            .environment(marks)
            .environment(terminals)
            .environment(live)
            .task { await session.load() }
            .task { await live.run() }
            // A deploy that ends, a service that fails: the menu bar and notifications hear at once.
            .onChange(of: live.revision) { LiveNotifier.shared.poke() }
            // Settings is a page of the main window: a screen that asks for a pane opens it there.
            .onChange(of: router.tab) {
                guard router.tab == .settings else { return }
                let pane = router.settingsPane.map { MacSettingsItem.pane($0) }
                router.tab = .projects
                MacSettingsState.shared.open(pane)
            }
    }
}
