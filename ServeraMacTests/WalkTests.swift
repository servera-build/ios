import AppKit
import Testing
@testable import Servera

/// The Mac app's pages in the demo, walked inside the app: no pointer, no window in front of anyone's
/// own. The window's route goes from place to place, as every control in the frame does, and each page
/// has to draw something that the one before did not. The controls are pressed in ServeraMacUITests.
@MainActor
@Suite(.serialized)
struct WalkTests {
    private func window() async throws -> (NSWindow, Route) {
        for _ in 0..<200 {
            for window in NSApp.windows {
                if let route = MacWindows.shared.entry(window).route {
                    // Wherever the person's pointer lies, over this window too: what it rests on lights up, and the lines
                    // of a service on the map run for as long as it does.
                    window.ignoresMouseEvents = true
                    return (window, route)
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Lost()
    }

    private struct Lost: Error, CustomStringConvertible { var description: String { "The main window did not show" } }

    /// What the window shows below the bar, small and in grey.
    private func picture(_ window: NSWindow) throws -> [UInt8] {
        let view = try #require(window.contentView), layer = try #require(view.layer)
        let width = 330, height = 215
        var grey = [UInt8](repeating: 0, count: width * height)
        let context = try #require(CGContext(data: &grey, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.scaleBy(x: Double(width) / view.bounds.width, y: Double(height) / view.bounds.height)
        if !layer.isGeometryFlipped { context.translateBy(x: 0, y: view.bounds.height); context.scaleBy(x: 1, y: -1) }
        layer.render(in: context)
        let bar = Int((52 / view.bounds.height * Double(height)).rounded(.up))
        return Array(grey[(bar * width)...])
    }

    /// Goes somewhere, and waits until it stands still and shows something of its own: more than an
    /// empty page, and not what was there before.
    private func arrives(_ name: String, _ window: NSWindow, _ go: () -> Void) async throws {
        let before = try picture(window)
        go()
        var last = before, ink = 0, new = 0, moving = 0
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(150))
            let now = try picture(window)
            let paper = Dictionary(now.map { ($0, 1) }, uniquingKeysWith: +).max { $0.value < $1.value }?.key ?? 0
            ink = now.count { abs(Int($0) - Int(paper)) > 16 }
            new = zip(before, now).count { abs(Int($0) - Int($1)) > 16 }
            moving = zip(last, now).count { abs(Int($0) - Int($1)) > 16 }
            last = now
            if moving < 20, ink > 100, new > 100 { return }
        }
        guard ink <= 100 || new <= 100 else {
            Issue.record("\(name) does not stand still (\(moving) points move)")
            return
        }
        Issue.record("\(name) shows nothing of its own (\(ink) points drawn, \(new) of them new)")
    }

    /// A project of the demo, by name, and the services in it.
    private func demo(_ name: String) throws -> Shop {
        var request = URLRequest(url: Demo.server.appending(path: "/api/v1/projects"))
        request.httpMethod = "GET"
        let body = try #require(DemoAnswers.shared.answer(request)?.body)
        return try #require(JSONDecoder().decode([Shop].self, from: Data(body.utf8)).first { $0.name == name })
    }

    @Test func closerAndBack() async throws {
        let (window, route) = try await window()
        let storefront = try demo("storefront"), api = try storefront.service("api")
        await home(route)
        try await arrives("the project", window) { route.open(project: storefront.id) }
        try await arrives("the service", window) { route.open(service: api) }
        #expect(route.place.distance == 2)
        try await arrives("the project again", window) { route.farther() }
        try await arrives("the projects again", window) { route.farther() }
        #expect(route.place.distance == 0)
        try await arrives("back", window) { route.back() }
        #expect(route.place.project == storefront.id)
        try await arrives("forward", window) { route.forward() }
        #expect(route.place.distance == 0)
    }

    /// Turning around before a page has arrived must not leave the window empty.
    @Test func turningAroundOnTheWay() async throws {
        let (window, route) = try await window()
        let storefront = try demo("storefront"), api = try storefront.service("api")
        await home(route)
        route.open(project: storefront.id)
        try await Task.sleep(for: .milliseconds(120))
        route.farther()
        try await Task.sleep(for: .seconds(1.5))
        try await arrives("the project", window) { route.open(project: storefront.id) }
        route.open(service: api)
        try await Task.sleep(for: .milliseconds(120))
        route.farther()
        try await Task.sleep(for: .milliseconds(120))
        route.farther()
        try await arrives("the projects", window) {}
        try await arrives("the servers", window) { route.home(.servers) }
    }

    /// The system or a window manager sizes the window while a page arrives. SwiftUI then sized it on by itself until
    /// AppKit ended the app (MacWindows.laysOutFirst): a failure here ends the whole run.
    @Test func sizedWhileAPageArrives() async throws {
        let (window, route) = try await window()
        await home(route)
        let first = window.frame, sizes = [CGSize(width: 820, height: 580), CGSize(width: 1200, height: 800), window.minSize, CGSize(width: 1000, height: 600)]
        for step in 0..<48 {
            if step % 3 == 0 { route.open(settings: [.people, .you, .extensions, .domains][step / 3 % 4]) }
            window.setFrame(CGRect(origin: first.origin, size: sizes[step % 4]), display: step % 2 == 0)
            if step % 8 < 4 { await Task.yield() } else { try await Task.sleep(for: .milliseconds(10)) }
        }
        try await Task.sleep(for: .milliseconds(500))
        #expect(window.frame.size == sizes[3])
        window.setFrame(first, display: true)
    }

    @Test func homePlaces() async throws {
        let (window, route) = try await window()
        await home(route)
        for place in [HomePlace.servers, .settings, .projects] {
            try await arrives(place.rawValue, window) { route.home(place) }
        }
    }

    @Test func projectPlaces() async throws {
        let (window, route) = try await window()
        await home(route)
        let storefront = try demo("storefront")
        for place in ProjectPlace.allCases {
            try await arrives(place.rawValue, window) { route.open(project: storefront.id, at: place) }
        }
    }

    @Test(arguments: [("api", [ServicePlace.overview, .deployments, .logs, .variables, .settings]),
                      ("postgres", [.overview, .data, .backups, .logs, .settings])])
    func servicePlaces(name: String, places: [ServicePlace]) async throws {
        let (window, route) = try await window()
        await home(route)
        let storefront = try demo("storefront"), service = try storefront.service(name)
        try await arrives("the project", window) { route.open(project: storefront.id) }
        for place in places {
            try await arrives("\(name) \(place.rawValue)", window) { route.open(service: service, at: place) }
        }
    }

    @Test func settingsPanes() async throws {
        let (window, route) = try await window()
        await home(route)
        for pane in SettingsPane.allCases {
            try await arrives(pane.rawValue, window) { route.open(settings: pane) }
        }
    }

    /// An extension, one of its pages, and the way back: each draws something of its own, and each begins at its top.
    @Test func extensionPages() async throws {
        let (window, route) = try await window()
        await home(route)
        let body = try #require(DemoAnswers.shared.answer(URLRequest(url: Demo.server.appending(path: "/api/v1/extensions")))?.body)
        struct Named: Decodable { let id: UUID }
        let id = try #require(JSONDecoder().decode([Named].self, from: Data(body.utf8)).first).id
        try await arrives("the extensions", window) { route.open(settings: .extensions) }
        try await arrives("the extension", window) { route.open(extension: id) }
        try await arrives("one error", window) { route.go { $0.turn(to: "error.e1") } }
        #expect(route.names[id] == "Errors")
        try await arrives("the extension again", window) { route.farther() }
        try await arrives("the extensions again", window) { route.farther() }
        #expect(route.place.extensionID == nil && route.place.pane == .extensions)
    }

    @Test func overThePage() async throws {
        let (window, route) = try await window()
        await home(route)
        try await arrives("search", window) { route.searching = true }
        try await arrives("the projects under it", window) { route.searching = false }
        try await arrives("the state", window) { route.showingState = true }
        try await arrives("the projects under it", window) { route.showingState = false }
        try await arrives("a new project", window) { route.add() }
        #expect(route.place.page == .newProject)
        try await arrives("the projects", window) { route.farther() }
        let storefront = try demo("storefront")
        try await arrives("the project", window) { route.open(project: storefront.id) }
        route.add()
        #expect(route.adding != nil)
    }

    /// Every page of every service: the demo has an answer for all they ask, so that none of them says
    /// that Servera did not answer. App Review sees the app through it.
    @Test func demoAnswersEverything() async throws {
        let (_, route) = try await window()
        await home(route)
        func look(_ go: () -> Void) async throws { go(); try await Task.sleep(for: .milliseconds(700)) }
        for place in [HomePlace.servers, .settings, .projects] { try await look { route.home(place) } }
        for pane in SettingsPane.allCases { try await look { route.open(settings: pane) } }
        for name in ["storefront", "analytics", "docs"] {
            let project = try demo(name)
            for place in ProjectPlace.allCases { try await look { route.open(project: project.id, at: place) } }
            for pane in ProjectPane.allCases { try await look { route.open(project: project.id, at: .settings); route.go { $0.projectPane = pane } } }
            for service in project.preview {
                for place in ServicePlace.allCases { try await look { route.open(project: project.id); route.open(service: service.id, at: place) } }
            }
        }
        try await look { route.add() }
        try await look { route.showingState = true }
        #expect(DemoAnswers.shared.missing == [])
    }

    private func home(_ route: Route) async {
        route.searching = false; route.showingState = false; route.adding = nil
        route.home()
        try? await Task.sleep(for: .seconds(1.5))
    }
}

private struct Shop: Decodable {
    struct Service: Decodable { let id: UUID, name: String }
    let id: UUID, name: String, preview: [Service]

    func service(_ name: String) throws -> UUID { try #require(preview.first { $0.name == name }).id }
}
