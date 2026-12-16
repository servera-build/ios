import Observation

/// Where the app is between its tabs: a screen anywhere can send the person to a Settings pane or
/// a server without stacking a copy of that tab inside its own.
@MainActor
@Observable
final class AppRouter {
    var tab: MainTabs.AppTab = .projects
    /// The Settings pane to show, set when something opens one.
    var settingsPane: SetPane?
    var settingsPath: [SetPane] = []

    func openSettings(_ pane: SetPane? = nil) {
        tab = .settings
        settingsPane = pane
        settingsPath = pane.map { [$0] } ?? []
    }
}
