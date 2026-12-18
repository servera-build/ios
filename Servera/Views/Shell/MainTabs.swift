import SwiftUI

#if os(iOS)
/// The installation's top level, as the dashboard's bar: Projects, Servers (for administrators),
/// Agents and Settings, as the system's tab bar (a sidebar on a wide iPad).
struct MainTabs: View {
    let installation: Installation
    @Environment(AppModel.self) private var model
    @State private var session: Session
    @State private var router = AppRouter()
    /// Template marks newer than the app, from this installation.
    @State private var marks: RemoteMarks

    enum AppTab: Hashable { case projects, servers, agents, settings }

    init(installation: Installation) {
        self.installation = installation
        _session = State(initialValue: Session(installation: installation))
        _marks = State(initialValue: RemoteMarks(installation: installation))
    }

    var body: some View {
        TabView(selection: $router.tab) {
            Tab("Projects", systemImage: "square.grid.2x2", value: AppTab.projects) {
                InstallationView(installation: installation)
            }
            if session.isAdmin {
                Tab("Servers", systemImage: "server.rack", value: AppTab.servers) {
                    NavigationStack { ServersScreen() }
                }
            }
            Tab("Agents", systemImage: "sparkles", value: AppTab.agents) {
                NavigationStack { AgentsScreen() }
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                NavigationStack(path: $router.settingsPath) { SettingsScreen() }
            }
        }
        .tabViewStyle(.tabBarOnly)
        .tint(Theme.fg)
        .environment(session)
        .environment(router)
        .environment(marks)
        .task { await session.load() }
        .onChange(of: model.destination) { if model.destination != nil { router.tab = .projects } }
    }
}
#else
/// The Mac has no tab bar: its sidebar holds these places (MacMainView), and Settings is a window.
enum MainTabs {
    enum AppTab: Hashable { case projects, servers, agents, settings }
}
#endif
