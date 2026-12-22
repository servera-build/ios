import SwiftUI

/// What the service writes, and what it is asked.
struct ServiceLogsPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @State private var place = LogPlace()

    /// Requests come through a domain; a database has none.
    private var isAsked: Bool { item.service.kind != "database" && !(item.domains ?? []).isEmpty }
    private var isHere: Bool { route.place.service == item.id && route.place.servicePlace == .logs }
    @State private var requests: String?

    var body: some View {
        Group {
            if let requests, isAsked {
                LogRequests(project: project, item: item, search: requests == "5xx" ? "5xx" : "", line: { id in place = LogPlace(line: id); self.requests = nil }) { views }
            } else {
                LogStream(project: project, item: item, place: $place, push: { next in route.go { $0.ask(next) } }) { if isAsked { views } }
            }
        }
        .id(item.id)
        .modifier(LogPlaceKept(place: $place, isHere: { $0.service == item.id && $0.servicePlace == .logs }))
        .onChange(of: route.place, initial: true) { if isHere, requests != route.place.asked.requests { requests = route.place.asked.requests } }
        .onChange(of: requests) { if isHere, requests != route.place.asked.requests { route.settle { $0.asked.requests = requests } } }
    }

    private var views: some View {
        Segmented("Lines", selection: Binding { requests != nil } set: { requests = $0 ? "http" : nil }, options: [(false, "Output"), (true, "Requests")])
    }
}
