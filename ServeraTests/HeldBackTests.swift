import Foundation
import Testing
@testable import Servera

/// A version that was not put live because the first visitor saw something broken (ADR 0105): the cases of
/// the dashboard's deployment.test.ts, cardLine.test.ts and activity.test.ts.
@MainActor
struct HeldBackTests {
    private static let ended = "Not switched: /checkout answers 500 on the new version. Visitors still have the version before."

    private static func json(_ value: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self) }

    private static func deployment(_ status: String = "failed", _ detail: String = ended, minutes: Double = 0, check: [String: Any]? = nil) throws -> Deployment {
        let start = Date(timeIntervalSince1970: 1_790_000_000 + minutes * 60), at = { (s: Double) in start.addingTimeInterval(s).formatted(.iso8601) }
        var fields: [String: Any] = ["id": UUID().uuidString, "status": status, "statusDetail": detail, "createdAt": at(0), "buildStartedAt": at(1), "startedAt": at(30), "finishedAt": at(55)]
        fields["check"] = check
        return try APIClient.decode(Deployment.self, from: json(fields))
    }

    private static func page(_ path: String, _ more: [String: Any] = [:]) -> [String: Any] { ["path": path, "before": 200, "after": 200, "ms": 12].merging(more) { $1 } }
    private static func leak(_ name: String, _ path: String = "/app.js", before: Bool? = nil) -> [String: Any] {
        var leak: [String: Any] = ["name": name, "path": path]
        leak["before"] = before
        return leak
    }
    private static func held(_ what: String, pages: [[String: Any]] = [page("/")], leaks: [[String: Any]] = []) throws -> Deployment {
        try deployment("failed", "Not switched: \(what). Visitors still have the version before.", check: ["result": "held", "at": "2026-12-22T10:00:00Z", "pages": pages, "leaks": leaks])
    }

    @Test func knowsTheSentence() {
        #expect(Words.held(Self.ended) == "/checkout answers 500 on the new version")
        #expect(Words.held("Not switched: KEY can be read in /a.js; the source code can be read in /.git") == "KEY can be read in /a.js; the source code can be read in /.git")
        #expect(Words.held("container exited with code 1") == nil && Words.held("Visitors still have the version before.") == nil && Words.held(nil) == nil)
    }

    @Test func saysWhatWasSeen() throws {
        let lines = ["GET /checkout", "TypeError: total is undefined", "    at render (/app/checkout.js:12:9)"]
        let checkout = try Self.held("/checkout answers 500 on the new version", pages: [Self.page("/"), Self.page("/checkout", ["after": 500, "broken": true, "lines": lines])])
        let problem = try #require(checkout.problem)
        #expect(problem == DeployProblem(title: "Held back", detail: "/checkout answers 500 on the new version.", line: "TypeError: total is undefined", held: true))
        #expect(problem.reason == "Held back. /checkout answers 500 on the new version." && problem.tone == .warning)
        #expect(checkout.steps([]).last?.state == .held)
        #expect(try Self.deployment("failed", "container exited with code 1").steps([]).last?.state == .failed)
        #expect([checkout].brokenNow == checkout)
    }

    @Test(arguments: [
        (["Traceback (most recent call last):", "  File \"app.py\", line 3", "KeyError: 'total'"], "KeyError: 'total'"),
        (["java.lang.NullPointerException: total", "\tat shop.Cart"], "java.lang.NullPointerException: total"),
        (["panic: runtime error: index out of range"], "panic: runtime error: index out of range"),
        (["GET /a 500"], nil), ([], nil),
    ] as [([String], String?)])
    func findsTheLine(lines: [String], says: String?) { #expect(Deployment.telling(lines) == says) }

    @Test(arguments: [("active", -1.0, true), ("active", 1, false), ("building", 1, false), ("failed", 1, true), ("removed", 1, true), ("waiting", 1, true)])
    func goesLiveAllTheSame(status: String, minutes: Double, can: Bool) throws {
        let held = try Self.deployment()
        #expect(try held.canGoAnyway([held, Self.deployment(status, "", minutes: minutes)]) == can)
    }

    @Test func asksAboutSecretsOnlyWhenTheyAreAllOfIt() throws {
        func names(_ leaks: [[String: Any]], broken: Bool = false) throws -> [String] { try Self.held("x", pages: [Self.page("/", ["broken": broken])], leaks: leaks).meantPublic }
        #expect(try names([Self.leak("MAPS_KEY"), Self.leak("MAPS_KEY", "/")]) == ["MAPS_KEY"])
        #expect(try names([Self.leak("A"), Self.leak("OLD", "/", before: true)]) == ["A"])
        #expect(try names([Self.leak("A"), Self.leak("B")]) == ["A", "B"])
        #expect(try names([Self.leak("A"), Self.leak("B"), Self.leak("C")]).isEmpty)
        #expect(try names([Self.leak("A"), Self.leak(".git", "/.git/config")]).isEmpty)
        #expect(try names([Self.leak("A")], broken: true).isEmpty)
        #expect(try Self.deployment().meantPublic.isEmpty)
        let check: [String: Any] = ["result": "passed", "pages": [], "leaks": [Self.leak("A"), Self.leak("B", "/")]]
        #expect(try Self.deployment("active", "", check: check).shownSecrets(["A"]).map(\.name) == ["B"])
        #expect(try Self.deployment("removed", "", check: check).shownSecrets([]).isEmpty)
    }

    @Test func onTheMap() throws {
        func item(_ state: [String: Any], _ more: [String: Any]) throws -> CanvasService {
            let service: [String: Any] = ["id": UUID().uuidString, "name": "web", "kind": "app"]
            return try APIClient.decode(CanvasService.self, from: Self.json(["service": service, "state": state].merging(more) { $1 }))
        }
        let failed: [String: Any] = ["id": UUID().uuidString, "status": "failed", "createdAt": "2026-12-22T10:00:00Z",
                                     "statusDetail": "Not switched: /checkout answers 500 on the new version, and 2 other pages are broken too. Visitors still have the version before."]
        let line = try CardFace.line(of: item(["is": "online", "lastFailed": true, "lastHeld": true], ["failed": failed]), installation: nil)
        #expect(line == .init(text: "Held back: /checkout answers 500, and 2 other pages are broken too", tone: .warning))
        let next: [String: Any] = ["id": UUID().uuidString, "status": "deploying", "createdAt": "2026-12-22T10:00:00Z", "statusDetail": "Waiting for prices"]
        #expect(try CardFace.line(of: item(["is": "online", "doing": "deploying"], ["next": next]), installation: nil) == .init(text: "Waiting for prices", tone: .work))
    }

    @Test func searchFindsItsSettingWhereItHasOne() {
        func finds(_ kind: SearchSettings.Kind) -> Bool { SearchSettings.service.contains { $0.row == "deploy.pageCheck" && $0.fits(kind) } }
        #expect(finds(.init(kind: "app", source: "image")))
        #expect(!finds(.init(kind: "app", source: "image", volume: true)))
        #expect(!finds(.init(kind: "app", source: "image", cron: true)))
        #expect(!finds(.init(kind: "app", source: "code")))
    }

    @Test func inTheActivity() {
        func outcome(_ all: [(status: String, detail: String?, service: String?)]) -> Happening {
            var h = Happening(id: UUID(), at: .now, title: "", services: [])
            HealthActivity.outcome(&h, all)
            return h
        }
        let alone = outcome([("failed", Self.ended, nil)])
        #expect(alone.problem == "Held back: /checkout answers 500 on the new version" && alone.held)
        let one = outcome([("active", "", "api"), ("failed", Self.ended, "web")])
        #expect(one.problem == "web was held back: /checkout answers 500 on the new version" && one.held)
        // What really failed comes before what was only held back.
        let both = outcome([("failed", Self.ended, "web"), ("failed", "out of memory", "api")])
        #expect(both.problem?.hasPrefix("api: ") == true && !both.held)
    }

    /// The Mac's own notifications, from two looks at a service.
    @Test(arguments: [
        (["deploying", 5], ["active", 5], .live), (["deploying", 5], ["active", 5, "lastHeld"], .held), (["deploying", 5], ["active", 5, "lastFailed"], .failed),
        // Cancelled: the one that was held back before it, or the live one, is no news.
        (["deploying", 9], ["active", 5, "lastHeld"], nil), (["building", 9], ["active", 5], nil), (["building", 9], ["failed", 5], nil),
        (["building", 5], ["failed", 5], .failed), (["building", 5], ["deploying", 5], nil), (["active", 5], ["active", 5, "lastHeld"], nil),
        (["active", 5], ["failed", 5], .down), (["active", 5], ["crashed", 5], .down), (["active", 5], ["removed", 5], nil),
    ] as [([any Sendable], [any Sendable], ServiceNews?)])
    func whatTheMacSays(before: [any Sendable], after: [any Sendable], says: ServiceNews?) throws {
        func look(_ v: [any Sendable]) throws -> ServicePreview {
            var state: [String: Any] = ["is": "online"]
            if v.count > 2 { state["lastFailed"] = true; state["lastHeld"] = v[2] as? String == "lastHeld" }
            let fields: [String: Any] = ["id": UUID().uuidString, "name": "web", "kind": "app", "template": "", "icon": "", "sourceType": "image",
                                         "status": v[0], "at": "2026-12-22T10:0\(v[1]):00Z", "state": state]
            return try APIClient.decode(ServicePreview.self, from: Self.json(fields))
        }
        #expect(try look(after).news(since: look(before)) == says)
    }

    @Test func aSwitchThatIsOnByItself() {
        let path = "deploy.pageCheck"
        func config(_ on: JSONValue) -> JSONValue { .object(["deploy": .object(["pageCheck": on])]) }
        #expect(SettingRules.isOn(path, .null) && SettingRules.isOn(path, .bool(true)) && !SettingRules.isOn(path, .bool(false)))
        #expect(SettingRules.isSet(config(.bool(false)), path) && !SettingRules.isSet(config(.bool(true)), path) && !SettingRules.isSet(config(.null), path))
        #expect(SettingRules.same(config(.bool(true)), config(.null), path) && !SettingRules.same(config(.bool(false)), config(.null), path))
        // Silence would leave it off.
        var on = config(.bool(true))
        SettingRules.putBack(&on, deployed: config(.null))
        #expect(on[path] == .bool(true))
        #expect(ChangeWords.value(path, nil) == "on" && ChangeWords.value(path, .bool(false)) == "off" && SettingRules.words(path, .null) == "on")
    }
}
