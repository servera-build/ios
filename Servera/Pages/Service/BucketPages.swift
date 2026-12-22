import SwiftUI

/// How to reach a bucket, and how much is in it.
struct BucketOverviewPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            #if os(macOS)
            MacBucketOverview(context: context).frame(maxWidth: 976)
            #else
            OverviewTab(context: context, showTab: { route.open(service: item.id, at: $0.place) }, openDeployment: { _ in })
            #endif
        }
    }
}

/// The files of a bucket.
struct FilesPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            DatabaseTab(context: context)
        }
    }
}
