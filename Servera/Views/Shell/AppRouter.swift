import Observation

/// Where the pages from before the new design ask to go: a pane of Settings.
@MainActor
@Observable
final class AppRouter {
    var asked: SetPane?
}
