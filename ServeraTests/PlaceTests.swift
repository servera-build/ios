import Foundation
import Testing
@testable import Servera

/// Where an address leads, by its names of today and of earlier versions, and the way back from there.
struct PlaceTests {
    private static let project = UUID(), service = UUID(), other = UUID()
    private static let at = "/projects/\(project.uuidString.lowercased())"

    private func place(_ address: String) throws -> Place {
        let url = try #require(URL(string: address))
        return try #require(Place(address: url), "\(address) leads nowhere")
    }

    // MARK: Addresses

    @Test func everything() throws {
        for address in ["/", "https://servera.example.com", "/projects"] { #expect(try place(address) == Place(), "\(address)") }
        for address in ["/servers", "/nodes"] { #expect(try place(address) == Place(home: .servers), "\(address)") }
        for address in ["/servers", "/nodes"] { #expect(try place("\(address)/\(Self.other)") == Place(home: .servers, server: Self.other), "\(address)") }
        #expect(try place("/agents") == Place(home: .settings, pane: .agents))
        for address in ["/new", "/welcome"] { #expect(try place(address).page == .newProject, "\(address)") }
        #expect(try place("/import/railway").page == .importRailway)
        #expect(try place("/import").page == .importCompose(project: nil))
        #expect(try place("/import?project=\(Self.project)").page == .importCompose(project: Self.project))
    }

    @Test func nowhere() {
        for address in ["/nothing", "/projects/shop", "/login"] { #expect(Place(address: URL(string: address)!) == nil, "\(address)") }
    }

    @Test(arguments: SettingsPane.allCases)
    func settings(pane: SettingsPane) throws {
        #expect(try place("/settings/\(pane.rawValue)") == Place(home: .settings, pane: pane))
        #expect(try place("/settings#\(pane.rawValue)") == Place(home: .settings, pane: pane))
    }

    @Test(arguments: [("account", SettingsPane.you), ("audit", .activity), ("cloudflare", .domains), ("github", .sources), ("members", .people), ("registries", .sources),
                      ("signin", .signIn), ("workspace", .people), ("phone", .notifications), ("cli", .agents), ("tokens", .agents)])
    func oldSettings(name: String, pane: SettingsPane) throws {
        #expect(try place("/settings/\(name)").pane == pane)
    }

    @Test func projects() throws {
        #expect(try place(Self.at) == Place(project: Self.project))
        #expect(try place("\(Self.at)?env=\(Self.other)") == Place(project: Self.project, environment: Self.other))
        let logs = try place("\(Self.at)/logs?q=timeout&log=7")
        #expect(logs.projectPlace == .logs && logs.asked.q == "timeout" && logs.asked.line == 7)
        for name in ["health", "observability"] { #expect(try place("\(Self.at)/\(name)").projectPlace == .health, "\(name)") }
        for pane in ProjectPane.allCases {
            let expected = Place(project: Self.project, projectPlace: .settings, projectPane: pane)
            #expect(try place("\(Self.at)/settings/\(pane.rawValue)") == expected)
            #expect(try place("\(Self.at)/settings?section=\(pane.rawValue)") == expected)
        }
        for (name, group) in [("environments", ProjectGroup.environments), ("previews", .environments), ("access", .tokens), ("tokens", .tokens), ("webhooks", .webhooks), ("danger", nil)] {
            let expected = Place(project: Self.project, projectPlace: .settings, projectPane: .general, section: group?.rawValue)
            #expect(try place("\(Self.at)/settings?section=\(name)") == expected, "\(name)")
            #expect(try place("\(Self.at)/settings/\(name)") == expected, "\(name)")
        }
        #expect(try place("\(Self.at)/settings/general#tokens").section == "tokens")
    }

    @Test func services() throws {
        let service = "\(Self.at)?service=\(Self.service)"
        #expect(try place(service) == Place(project: Self.project, service: Self.service))
        for tab in ServicePlace.allCases { #expect(try place("\(service)&tab=\(tab.rawValue)").servicePlace == tab) }
        for (name, tab) in [("bucket", ServicePlace.overview), ("files", .overview), ("database", .data), ("metrics", .overview)] {
            #expect(try place("\(service)&tab=\(name)").servicePlace == tab, "\(name)")
        }
        let deployment = try place("\(service)&deployment=\(Self.other)")
        #expect(deployment.deployment == Self.other && deployment.servicePlace == .deployments)
        let section = try place("\(service)&section=networking")
        #expect(section.section == "networking" && section.servicePlace == .settings)
        for shell in ["&tab=terminal", "&terminal=true"] { #expect(try place(service + shell).terminal, "\(shell)") }
        #expect(try place("\(Self.at)?volume=\(Self.other)&tab=backups") == Place(project: Self.project, volume: Self.other, servicePlace: .backups))
        let request = try place("\(service)&tab=logs&target=5xx&request=1k2j")
        #expect(request.servicePlace == .logs && request.asked.requests == "5xx" && request.asked.request == "1k2j")
        #expect(try !place("\(Self.at)?terminal=true").terminal, "a shell without a service")
    }

    /// The app's own links: widgets, Live Activities and notifications.
    @Test func ownLinks() throws {
        let start = "servera://open?installation=\(Self.other)"
        func destination(_ rest: String) throws -> Destination {
            let url = try #require(URL(string: start + rest))
            return try #require(Destination(url))
        }
        #expect(Place(try destination("")) == Place())
        #expect(try destination("&show=state").showsState)
        let deployment = Place(try destination("&project=\(Self.project)&service=\(Self.service)&deployment=\(Self.other)"))
        #expect(deployment.service == Self.service && deployment.deployment == Self.other && deployment.servicePlace == .deployments)
        var mended = Destination(installationID: Self.other)
        mended.address = "\(Self.at)?service=\(Self.service)&tab=settings&section=networking"
        let back = try #require(Destination(mended.url))
        #expect(back.address == mended.address, "an address does not survive its way through a link")
        #expect(Place(back) == Place(project: Self.project, service: Self.service, servicePlace: .settings, section: "networking"))
        #expect(Destination(URL(string: "servera://open")!) == nil)
    }

    // MARK: Back

    /// The way back from everywhere ends at every project, never twice at the same place.
    @Test func farther() throws {
        let from = ["/settings/tokens", "/settings/administrators", "/settings/activity", "/servers/\(Self.other)", "/new", "\(Self.at)/settings/access", "\(Self.at)/logs",
                    "\(Self.at)?service=\(Self.service)&tab=terminal", "\(Self.at)?service=\(Self.service)&deployment=\(Self.other)",
                    "\(Self.at)?service=\(Self.service)&tab=settings&section=networking", "\(Self.at)?volume=\(Self.other)"]
        for address in from {
            for back in [\Place.farther, \.fartherOnPhone] {
                var seen = [try place(address)]
                while let next = seen.last![keyPath: back] {
                    #expect(!seen.contains(next), "\(address) goes round")
                    guard !seen.contains(next) else { break }
                    seen.append(next)
                }
                #expect(seen.count > 1, "\(address) has no way back")
                #expect(seen.last?.project == nil && seen.last?.page == nil && seen.last?.server == nil, "\(address) does not end at the start")
            }
        }
    }

    /// Back undoes any step, whatever it was; farther is where a thing belongs.
    @MainActor @Test func backAndForward() {
        let route = Route()
        #expect(!route.canGoBack && !route.canGoForward)
        route.open(settings: .backups)
        route.open(project: Self.project)
        route.open(service: Self.service, at: .logs)
        let deep = route.place
        route.back()
        #expect(route.place.project == Self.project && route.place.distance == 1)
        route.back()
        #expect(route.place == Place(home: .settings, pane: .backups))
        route.forward()
        route.forward()
        #expect(route.place == deep && !route.canGoForward)
        route.farther()
        #expect(route.place.project == Self.project && route.place.service == nil)
        route.farther()
        #expect(route.place.project == nil && route.place.home == .projects)
        route.farther()
        #expect(route.place.home == .projects, "there is nothing farther than every project")
        route.back()
        #expect(route.place.project == Self.project)
    }

    @Test func fartherStepByStep() throws {
        var place = try place("\(Self.at)?service=\(Self.service)&deployment=\(Self.other)")
        place = try #require(place.farther)
        #expect(place.deployment == nil && place.service == Self.service && place.servicePlace == .deployments)
        place = try #require(place.farther)
        #expect(place.service == nil && place.project == Self.project && place.distance == 1)
        place = try #require(place.farther)
        #expect(place.project == nil && place.distance == 0)
        #expect(place.farther == nil)
    }

    #if os(iOS)
    /// On a phone a pane of Settings is a page of its own.
    @Test func fartherOnPhone() throws {
        let pane = try place("/settings/tokens")
        #expect(pane.fartherOnPhone?.pane == .you)
        #expect(pane.fartherOnPhone?.fartherOnPhone == Place(home: .settings))
        #expect(try place("/settings/administrators").fartherOnPhone?.pane == .people)
        // The settings of a service are one page: a part of them is no step.
        #expect(try place("\(Self.at)?service=\(Self.service)&section=networking").fartherOnPhone?.distance == 1)
        #expect(try place("\(Self.at)/settings/access").fartherOnPhone == Place(project: Self.project, projectPlace: .settings))
    }
    #endif

    #if os(iOS)
    /// A pane under another is a page over that one's: on the way back the one that leaves is still itself, and the
    /// one under it is the page that was there.
    @Test func panesOnAPhone() {
        var place = Place()
        (place.home, place.pane) = (.settings, .administrators)
        let under = Step.steps(to: place)
        #expect(under == [.pane(.people), .pane(.administrators)])
        under.last?.leave(&place)
        #expect(place.pane == .people && Step.steps(to: place) == [.pane(.people)])
        Step.steps(to: place).last?.leave(&place)
        #expect(place.pane == nil && Step.steps(to: place) == [])
    }
    #endif
}
