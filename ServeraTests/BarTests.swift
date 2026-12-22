import Foundation
import SwiftUI
import Testing
@testable import Servera

/// How the bar shares its width, and what a window keeps of what was begun.
@MainActor
struct BarTests {
    private func fit(_ width: CGFloat, _ path: CGFloat, _ places: CGFloat, _ actions: CGFloat = 170) -> (path: CGFloat, places: ClosedRange<CGFloat>) {
        BarLayout.fit(width, path: path, places: places, actions: actions, gap: 8)
    }

    @Test func thePlacesStandInTheMiddle() {
        let bar = fit(1400, 300, 400)
        #expect(bar.path == 300 && bar.places == 500...900)
    }

    @Test func theyMakeWayForTheActionsAndThePath() {
        let bar = fit(900, 200, 520)
        #expect(bar.path == 194 && bar.places == 202...722)
        #expect(fit(1000, 360, 400).places == 368...768)
    }

    @Test func thePathGivesWayFirst() {
        let bar = fit(800, 400, 440)
        #expect(bar.path == 174 && bar.places == 182...622)
    }

    @Test(arguments: [320, 480, 640, 700, 750, 874, 1100] as [CGFloat]) func nothingLeavesTheBar(_ width: CGFloat) {
        for path in [60, 220, 640] as [CGFloat] {
            for places in [0, 200, 520, 900] as [CGFloat] {
                let bar = fit(width, path, places)
                #expect(bar.path + 8 <= bar.places.lowerBound && bar.places.upperBound <= width - 170 - 8, "\(width) \(path) \(places)")
                #expect(bar.path >= min(path, BarLayout.leastPath, width - 170 - 16), "\(width) \(path) \(places)")
            }
        }
    }

    /// The project's name gives way first and keeps enough to be known by, then the environment's, and what is open last.
    @Test func oneNameAfterTheOtherGivesWay() {
        let mark = PathRow.Part(wants: 36), project = PathRow.Part(wants: 200, turn: .first, keeps: 80)
        let staging = PathRow.Part(wants: 120, turn: .next, keeps: 80), service = PathRow.Part(wants: 220, turn: .last)
        let share = { PathRow.share($0, among: [mark, project, staging, service]) }
        #expect(share(576) == [36, 200, 120, 220] && share(.infinity) == share(576))
        #expect(share(500) == [36, 124, 120, 220])
        #expect(share(440) == [36, 80, 104, 220])
        #expect(share(300) == [36, 80, 80, 104])
        #expect(share(0) == [36, 80, 80, 0])
    }

    /// Of a pull request only the title gives way, before the names around it.
    @Test func aPullRequestKeepsItsNumber() {
        let parts = [PathRow.Part(wants: 200, turn: .next, keeps: 80), .init(wants: 260, turn: .first, keeps: PathRow.number), .init(wants: 90, turn: .last)]
        #expect(PathRow.share(500, among: parts) == [200, 210, 90])
        #expect(PathRow.share(400, among: parts) == [174, 136, 90])
        let number = [PathRow.Part(wants: 200, turn: .next, keeps: 80), .init(wants: 70, turn: .first, keeps: .infinity)]
        #expect(PathRow.share(180, among: number) == [110, 70])
    }

    @Test func aShortNameLeavesNoGap() {
        #expect(PathRow.known("api", most: 112) < 24 && PathRow.known("commerce-platform-europe", most: 112) == 112)
    }

    @Test func aDatabaseVolumeHasOnePlace() {
        #expect(ServicePlace.ofVolume(database: true) == [.overview])
        #expect(ServicePlace.ofVolume(database: false).count == 3)
    }

    @Test func addKeepsWhatWasTypedUntilItIsLeft() throws {
        let installation = try installation("https://servera.example.com")
        let route = Route(), toasts = Toasts()
        let add = AddModel(project: nil, session: Session(installation: installation), model: InstallationModel(installation), route: route, toasts: toasts) {}
        route.show(.newProject)
        route.begun["page"] = add
        route.go { $0.pane = .backups }
        #expect(route.begun["page"] === add)
        route.go { $0.page = nil }
        #expect(route.begun.isEmpty)

        route.adding = .init()
        route.begun["add"] = add
        route.adding = route.adding
        #expect(route.begun["add"] === add)
        route.adding = nil
        #expect(route.begun["add"] == nil)
    }

    /// Only silence makes what is on the page doubtful: a server that says why it cannot is there.
    @Test func onlySilenceIsSilence() throws {
        let home = try installation("http://192.168.1.10:8080"), far = try installation("https://servera.example.com")
        #expect(Unanswered(URLError(.timedOut), on: far).silence)
        #expect(Unanswered(URLError(.cannotConnectToHost), on: home).silence)
        #expect(Unanswered(URLError(.notConnectedToInternet), on: far).offline)
        for status in [502, 503, 504] { #expect(Unanswered(APIError(status: status, message: nil), on: far).silence) }
        for status in [400, 403, 500] { #expect(!Unanswered(APIError(status: status, message: "No"), on: far).silence) }
    }

    /// An installation from before it said so: nothing failed with these changes, as far as anyone knows.
    @Test func whatJustFailedIsOptional() throws {
        let canvas = { (more: String) in
            try APIClient.decode(CanvasService.self, from: """
            {"service":{"id":"\(UUID())","name":"api","kind":"app"}\(more)}
            """)
        }
        #expect(try canvas("").justFailed == nil)
        #expect(try canvas(#","changes":2,"justFailed":true"#).justFailed == true)
    }

    private func installation(_ server: String) throws -> Installation {
        try JSONDecoder().decode(Installation.self, from: Data("""
        {"id":"\(UUID())","server":"\(server)","deviceID":"\(UUID())","userName":"A","userEmail":"a@example.com","version":"1"}
        """.utf8))
    }
}
