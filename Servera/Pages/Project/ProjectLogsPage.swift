import SwiftUI

/// What every service of the project writes, in one stream.
struct ProjectLogsPage: View {
    let project: ProjectModel
    @Environment(Route.self) private var route
    @State private var place = LogPlace()

    var body: some View {
        LogStream(project: project, place: $place, push: { next in route.go { $0.ask(next) } }) {}
            .modifier(LogPlaceKept(place: $place, isHere: { $0.project == project.id && $0.near == nil && $0.projectPlace == .logs }))
    }
}

/// Keeps where someone is in the lines with where the window is: a link leads there, and Back undoes
/// a span that was picked.
struct LogPlaceKept: ViewModifier {
    @Binding var place: LogPlace
    let isHere: (Place) -> Bool
    @Environment(Route.self) private var route

    init(place: Binding<LogPlace>, isHere: @escaping (Place) -> Bool) {
        _place = place
        self.isHere = isHere
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: route.place, initial: true) { if isHere(route.place), place != LogPlace(route.place) { place = LogPlace(route.place) } }
            .onChange(of: place) { if isHere(route.place), place != LogPlace(route.place) { route.settle { $0.ask(place) } } }
    }
}

extension LogPlace {
    init(_ place: Place) {
        let asked = place.asked
        self.init(q: asked.q, span: asked.from.map { LogSpan(from: $0, until: asked.until) }, line: asked.line, requests: asked.requests, request: asked.request)
    }
}

extension Place {
    mutating func ask(_ next: LogPlace) {
        asked = Look(q: next.q, from: next.span?.from, until: next.span?.until, line: next.line, requests: next.requests, request: next.request)
    }
}

extension Route {
    /// The project's Logs as they are shown elsewhere: the same search, span and line.
    func open(logs asked: LogPlace) {
        go { p in
            p.leaveService()
            p.projectPlace = .logs
            p.asked = Place.Look()
            p.ask(asked)
        }
    }

    /// A service's Logs: its output, or what it was asked. Going back leads to the page that asked.
    func open(logsOf service: UUID, _ look: Place.Look) {
        go { p in
            if p.service != service { p.leaveService(); p.service = service }
            p.servicePlace = .logs
            p.asked = look
        }
    }
}
