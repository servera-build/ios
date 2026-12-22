import SwiftUI

/// What the service writes, and what it is asked.
struct ServiceLogsPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @State private var place = LogPlace()

    /// Requests come through a domain; a database has none.
    private var isAsked: Bool { item.service.kind != "database" && !(item.domains ?? []).isEmpty }

    var body: some View {
        Group {
            if place.requests != nil, isAsked {
                LogRequests(project: project, item: item, place: $place) { views }
            } else {
                LogStream(project: project, item: item, place: $place, push: { next in route.go { $0.ask(next) } }) { if isAsked { views } }
            }
        }
        .id(item.id)
        .modifier(LogPlaceKept(place: $place, isHere: { $0.service == item.id && $0.servicePlace == .logs }))
    }

    private var views: some View {
        Segmented("Show", selection: Binding { place.requests != nil } set: { place = LogPlace(requests: $0 ? "http" : nil) }, options: [(false, "Output"), (true, "Requests")])
    }
}
