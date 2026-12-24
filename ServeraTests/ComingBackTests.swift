import Foundation
import Testing
@testable import Servera

/// Where a window comes back to after the app ended, whatever ended it.
@MainActor
struct ComingBackTests {
    private static let installation = UUID(), other = UUID(), project = UUID(), service = UUID(), deployment = UUID()
    private static let at = "/projects/\(project.uuidString.lowercased())"

    private func place(_ address: String) throws -> Place { try #require(URL(string: address).flatMap(Place.init(address:))) }

    // MARK: What is kept

    @Test func pages() throws {
        for address in ["/", "/servers/\(Self.other)", "/settings/tokens", Self.at, "\(Self.at)?env=\(Self.other)", "\(Self.at)/settings/variables", "\(Self.at)/health",
                        "\(Self.at)?service=\(Self.service)", "\(Self.at)?service=\(Self.service)&tab=variables", "\(Self.at)?service=\(Self.service)&deployment=\(Self.deployment)",
                        "\(Self.at)?volume=\(Self.other)&tab=backups"] {
            let place = try place(address)
            #expect(place.kept(names: false) == place, "\(address) is not kept as it is")
        }
    }

    /// What was going on there is over: a question, a page with something begun, a shell, a search.
    @Test func notWhatWasGoingOn() throws {
        var place = Place(project: Self.project, service: Self.service, servicePlace: .logs)
        let page = place
        for over in [FullPage.question(Self.other), .newProject, .importRailway, .importCompose(project: Self.project)] {
            place.page = over
            #expect(place.kept(names: true) == page)
        }
        place.page = nil
        place.terminal = true
        #expect(place.kept(names: true) == page)
        #expect(try self.place("\(Self.at)?service=\(Self.service)&tab=logs&q=password&log=7").kept(names: true) == page)
        #expect(try self.place("\(Self.at)/logs?q=password").kept(names: true) == Place(project: Self.project, projectPlace: .logs))
        #expect(try self.place("/servers/\(Self.other)#\(Place.moveHome)").kept(names: true) == Place(home: .servers, server: Self.other), "it asks again whether Servera moves")
        #expect(try self.place("\(Self.at)?service=\(Self.service)&section=networking").kept(names: true).section == nil)
    }

    /// The name of a table is; that of a key may be a secret, and a new document was being written.
    @Test func whatIsOpenInADatabase() {
        let table = Place(project: Self.project, service: Self.service, servicePlace: .data, section: "browse", open: "public.orders")
        #expect(table.kept(names: true) == table)
        let list = table.kept(names: false)
        #expect(list.open == nil && list.section == "browse" && list.servicePlace == .data)
        var new = table
        new.open = DataPlace.newDocument + "orders"
        #expect(new.kept(names: true).open == nil)
    }

    @Test func anotherInstallation() {
        let kept = WindowPlace(installation: Self.installation, place: Place(project: Self.project))
        #expect(WindowPlace.start(kept, on: Self.installation) == kept.place)
        #expect(WindowPlace.start(kept, on: Self.other) == nil)
        #expect(WindowPlace.start(nil, on: Self.installation) == nil)
    }

    @Test func notTheDemo() { #expect(!Demo.installation.comesBack) }

    // MARK: The route

    /// It came back only until somebody goes anywhere; a mended place is no step.
    @Test func cameBack() {
        let route = Route(Place(project: Self.project, service: Self.service), cameBack: true)
        #expect(route.cameBack && !route.canGoBack)
        route.settle { $0.leaveService() }
        #expect(route.cameBack && !route.canGoBack && route.place == Place(project: Self.project))
        route.open(service: Self.other)
        #expect(!route.cameBack)
        let followed = Route(Place(project: Self.project), cameBack: true)
        followed.follow(Place(project: Self.project))
        #expect(!followed.cameBack, "a link to where it is was asked for")
        #expect(!Route().cameBack)
    }

    #if os(iOS)
    // MARK: Windows

    /// A start of the app, with what the one before left.
    private struct Starts {
        let defaults: UserDefaults
        init() throws {
            let name = "coming-back-\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: name))
            defaults.removePersistentDomain(forName: name)
        }
        @MainActor func start(_ window: String = "a", open: [String]? = nil) -> WindowPlaces {
            let places = WindowPlaces(defaults: defaults)
            places.connect(window, open: open ?? [window])
            return places
        }
    }

    private let shop = WindowPlace(installation: installation, place: Place(project: project)), servers = WindowPlace(installation: other, place: Place(home: .servers))

    @Test func again() throws {
        let starts = try Starts()
        let first = starts.start()
        #expect(first.newest == "a" && first.place(of: "a") == nil)
        first.keep(shop, of: "a")
        // After a crash iOS has no window open, and gives the next one the same name.
        #expect(starts.start(open: []).place(of: "a") == shop)
    }

    @Test func aPageThatEndsTheApp() throws {
        let starts = try Starts()
        starts.start().keep(shop, of: "a")
        #expect(starts.start().place(of: "a") == shop)
        #expect(starts.start().place(of: "a") == nil, "it is opened at every start")
    }

    @Test func closed() throws {
        let starts = try Starts()
        starts.start().keep(shop, of: "a")
        #expect(starts.start("b").place(of: "b") == nil, "a new window starts where another was")
        #expect(starts.start("a").place(of: "a") == nil, "what was closed is still stored")
        let last = starts.start()
        last.keep(shop, of: "a")
        last.closed()
        #expect(starts.start().place(of: "a") == nil)
    }

    @Test func eachItsOwn() throws {
        let starts = try Starts()
        let first = starts.start("a", open: ["a", "b"])
        first.keep(shop, of: "a")
        first.connect("b", open: ["a", "b"])
        first.keep(servers, of: "b")
        let next = starts.start("b", open: ["a", "b"])
        #expect(next.place(of: "b") == servers)
        next.connect("a", open: ["a", "b"])
        #expect(next.place(of: "a") == shop)
        // Made anew while the app runs, it goes on where it was a moment ago.
        next.keep(servers, of: "a")
        next.connect("a", open: ["a", "b"])
        #expect(next.place(of: "a") == servers)
    }

    @Test func unpaired() throws {
        let starts = try Starts()
        let first = starts.start()
        first.keep(shop, of: "a")
        first.forget(Self.other)
        #expect(first.place(of: "a") == shop)
        first.forget(Self.installation)
        #expect(first.place(of: "a") == nil)
        #expect(starts.start().place(of: "a") == nil)
    }

    /// Saved by another version, or not what it should be: the start is an ordinary one.
    @Test(arguments: ["", "[]", "nonsense", #"{"a":{}}"#, #"{"a":{"installation":"1","place":{}}}"#,
                      #"{"a":{"installation":"00000000-0000-4000-8000-0000000000db","place":{"home":"galaxies","projectPlace":"services","servicePlace":"overview","terminal":false}}}"#])
    func unreadable(stored: String) throws {
        let starts = try Starts()
        starts.defaults.set(Data(stored.utf8), forKey: "windowPlaces")
        #expect(starts.start().place(of: "a") == nil)
        starts.defaults.set(stored, forKey: "windowPlaces")
        let places = starts.start()
        #expect(places.place(of: "a") == nil)
        places.keep(shop, of: "a")
        #expect(starts.start().place(of: "a") == shop)
    }

    /// What build 15 writes is read by every later one: a field that is new has to be optional.
    @Test func readLater() throws {
        let starts = try Starts()
        starts.defaults.set(Data(#"{"a":{"installation":"00000000-0000-4000-8000-0000000000db","place":{"home":"servers","projectPlace":"services","servicePlace":"overview","terminal":false,"tomorrow":1}}}"#.utf8), forKey: "windowPlaces")
        #expect(starts.start().place(of: "a")?.place == Place(home: .servers))
    }
    #endif
}
