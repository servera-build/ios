import SwiftUI

/// What the service writes.
struct ServiceLogsPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            #if os(macOS)
            MacServiceLogs(context: context)
            #else
            LogsTab(context: context)
            #endif
        }
    }
}
