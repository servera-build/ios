import SwiftUI

/// A shell in the service, one step closer than its page.
struct TerminalPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        if let context = project.context(for: item, route: route) {
            if wide {
                Closer("Terminal", back: { route.farther() }) { TerminalTab(context: context) }
            } else {
                TerminalTab(context: context)
            }
        }
    }
}
