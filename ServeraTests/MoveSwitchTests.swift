import Foundation
import Testing
@testable import Servera

/// The switch of a move, from Railway and from Dokploy: its steps, its plan and its words, as the dashboard reads
/// them (web/src/features/project/migration.test.ts), and what is asked of the installation for it.
@MainActor
@Suite(.serialized)
struct MoveSwitchTests {
    nonisolated private static let web = UUID(uuidString: "00000000-0000-4000-8000-00000000000A")!, db = UUID(uuidString: "00000000-0000-4000-8000-00000000000B")!
    nonisolated private static let shop = UUID(uuidString: "00000000-0000-4000-8000-00000000000D")!, place = UUID(uuidString: "00000000-0000-4000-8000-00000000000E")!
    nonisolated private static let staging = UUID(uuidString: "00000000-0000-4000-8000-00000000000F")!
    private typealias Values = [String: Any]

    nonisolated private static func at(_ time: String) -> Date { try! Date("2026-12-22T\(time)Z", strategy: .iso8601) }
    private static func made<T: Decodable>(_ value: Any) throws -> T { try APIClient.jsonDecoder.decode(T.self, from: JSONSerialization.data(withJSONObject: value)) }

    // MARK: How things are

    private func service(_ name: String, _ state: Values = ["is": "online"], domain: String? = nil, volumes: [String] = []) throws -> CanvasService {
        try Self.made(["service": ["id": (name == "web" ? Self.web : Self.db).uuidString, "name": name, "kind": name == "web" ? "app" : "database"], "state": state,
                       "volumes": volumes.map { ["mountPath": $0] },
                       "domains": domain.map { [["id": Self.shop.uuidString, "hostname": "shop.example.test", "kind": "custom", "dns": ["state": $0]]] } ?? []])
    }

    private func copy(_ name: String, _ state: String = "done", path: String? = nil, from: String = "10:00:00", to: String = "10:02:00") -> Values {
        var one: Values = ["serviceId": (name == "web" ? Self.web : Self.db).uuidString, "state": state, "startedAt": "2026-12-22T\(from)Z", "counts": [Any]()]
        if let path { one["path"] = path }
        if state != "running" { one["finishedAt"] = "2026-12-22T\(to)Z" }
        return one
    }

    nonisolated private static func cutover(_ state: String, _ more: [String: Any] = [:]) -> [String: Any] {
        ["state": state, "pause": true, "startedAt": "2026-12-22T11:00:00Z", "steps": [Any](), "domains": [Any](), "stopped": [String]()].merging(more) { $1 }
    }
    nonisolated private static func domain(_ mode: String, switched: Bool = false) -> [String: Any] { ["domainId": shop.uuidString, "hostname": "shop.example.test", "mode": mode, "proxy": false, "switched": switched] }
    nonisolated private static func step(_ id: String, _ state: String) -> [String: Any] { ["id": id, "title": id, "state": state] }
    nonisolated private static var command: [String: Any] { ["madeAt": "2026-12-22T10:20:00Z", "expiresAt": "2026-12-22T11:20:00Z"] }

    private func environment(_ copies: [Values], _ more: Values = [:], volumes: [String] = []) throws -> MoveEnvironment {
        try Self.made(["environmentId": Self.place.uuidString, "copies": copies,
                       "services": [["serviceId": Self.db.uuidString, "name": "db", "kind": "database", "engine": "postgres", "container": "shop-db"],
                                    ["serviceId": Self.web.uuidString, "name": "web", "kind": "app", "volumes": volumes, "container": "shop-web"]]].merging(more) { $1 })
    }

    private func said(_ move: Move?) -> String? { move.map { "\($0.current.id) \($0.done)/\($0.steps.count)\($0.tone.map { " \($0)" } ?? "")" } }

    // MARK: From Railway

    private func railway(_ copies: [Values], _ cutover: Values? = nil, _ canvas: [CanvasService]? = nil, now: String = "12:00:00") throws -> Move? {
        Move(try environment(copies, cutover.map { ["cutover": $0] } ?? [:]), try canvas ?? [service("web", domain: "elsewhere"), service("db")], from: .railway, now: Self.at(now))
    }

    @Test func staysAtTheSwitchWhileItActsAndWhenItFailed() throws {
        let broken = try [service("web", ["is": "down"], domain: "elsewhere"), service("db")], copies = [copy("db", "running")]
        #expect(try said(railway(copies, Self.cutover("running"), broken)) == "switch 3/5 warning")
        #expect(try said(railway(copies, Self.cutover("failed"), broken)) == "switch 3/5 danger")
        #expect(try said(railway(copies, Self.cutover("moving-back"), broken)) == "switch 3/5 warning")
        #expect(try railway(copies, Self.cutover("moving-back"), broken)?.current.title == "Move back to Railway")
        // Back on Railway, the steps count again.
        #expect(try said(railway(copies, Self.cutover("moved-back"), broken)) == "data 1/5 warning")
    }

    /// Production is here, staging is not: one switch moves both, and the move is not over with one of them.
    @Test func leadsToTheOtherEnvironments() throws {
        let done = [copy("db")], here = try [service("web", domain: "live"), service("db")]
        let production = try #require(try railway(done, Self.cutover("switched"), here)), away = try #require(try railway(done))
        func other(_ move: Move, _ name: String = "staging") -> Move.Other { .init(id: Self.staging, name: name, move: move) }
        #expect(production.over && !away.over)
        let left = production.with([other(away)])
        #expect(said(left) == "others 4/6" && left.current.title == "Switch staging" && left.along.map(\.name) == ["staging"] && left.elsewhere == ["shop.example.test"])
        #expect(left.steps.map(\.id) == [.bring, .data, .services, .switch, .others, .finish] && left.steps.filter { $0.state == .now }.map(\.id) == [.others])
        #expect(production.with([other(away), other(away, "test")]).current.title == "Switch the other environments")
        // With all of them here it is over.
        #expect(said(production.with([other(production)])) == "finish 4/5")
        // Before the one in view is switched, the others only go along.
        #expect(said(away.with([other(away)])) == said(away) && away.with([other(away)]).along.count == 1)
        for (cutover, word, tone, goes) in [(Self.cutover("running"), "Switching", " warning", false), (Self.cutover("failed"), "Failed", " danger", true),
                                            (Self.cutover("failed", ["stopped": ["web"]]), "Failed", " danger", false), (Self.cutover("moved-back"), "Not switched", "", true)] {
            let move = production.with([other(try #require(try railway(done, cutover)))])
            #expect(said(move) == "others 4/6" + tone && move.others.first?.word == word && !move.along.isEmpty == goes, "\(word)")
        }
    }

    @Test func isOnePlanForSeveralEnvironments() throws {
        let one = try plan(["apps": ["web"], "databases": ["db"], "copied": true]), two = try plan(["apps": ["web", "worker"], "databases": ["db"]])
        let both = try #require(SwitchPlan.together([one, two]))
        #expect(both.apps == ["web", "worker"] && both.databases == ["db"] && both.domains.count == one.domains.count + two.domains.count && both.copied == false)
        #expect(SwitchPlan.together([]) == nil)
    }

    @Test func isDoneOnceEveryDomainIsHere() throws {
        let done = [copy("db")], away = try [service("web", domain: "elsewhere"), service("db")]
        #expect(try said(railway(done, Self.cutover("switched"), [service("web", ["is": "down"], domain: "live"), service("db")])) == "finish 4/5")
        #expect(try said(railway(done, nil, [service("web", domain: "live"), service("db")])) == "finish 4/5")
        let hand = Self.cutover("switched", ["domains": [Self.domain("manual")]])
        #expect(try said(railway(done, hand, away)) == "switch 3/5")
        #expect(try railway(done, hand, away)?.leftByHand.map(\.domain.hostname) == ["shop.example.test"])
        #expect(try said(railway(done, hand, [service("web", domain: "ready"), service("db")])) == "finish 4/5")
        // The map still has the domains here right after a Move Back.
        let back = Self.cutover("moved-back", ["finishedAt": "2026-12-22T11:10:00Z"]), here = try [service("web", domain: "live"), service("db")]
        #expect(try railway(done, back, here, now: "11:10:03")?.current.id == .switch)
        #expect(try railway(done, back, here, now: "11:20:00")?.current.id == .finish)
    }

    @Test(arguments: [("failed", "11:05:00", "switch 3/5 danger"), ("running", "11:20:00", "data 1/5 warning"), ("failed", "11:20:00", "data 1/5 danger"), ("done", "11:20:00", "switch 3/5 danger")])
    func followsACopyMadeAfterASwitchFailed(_ state: String, _ began: String, _ expected: String) throws {
        #expect(try said(railway([copy("db", state, from: began)], Self.cutover("failed", ["finishedAt": "2026-12-22T11:10:00Z"]))) == expected)
    }

    @Test func isNotAlarmedByASwitchThatWasCancelled() throws {
        #expect(try said(railway([copy("db")], Self.cutover("failed"))) == "switch 3/5 danger")
        #expect(try said(railway([copy("db")], Self.cutover("failed", ["cancelled": true]))) == "switch 3/5")
    }

    @Test func knowsWhenASwitchUndoesWhatItDid() throws {
        func back(_ state: String, _ more: Values) throws -> Bool { try (Self.made(Self.cutover(state, more)) as MoveEnvironment.Cutover).puttingBack }
        #expect(try back("running", ["steps": [Self.step("copy", "failed")]]))
        #expect(try !back("running", ["steps": [Self.step("copy", "done"), Self.step("proxy", "failed")]]))
        #expect(try !back("failed", ["steps": [Self.step("copy", "failed")]]))
        // From the moment of cancelling, before its step has ended.
        #expect(try back("running", ["cancelled": true]))
        #expect(try !back("failed", ["cancelled": true]))
    }

    /// The server lets a command last longer once something of it has come.
    @Test func tellsANewerCommandFromOneThatRuns() throws {
        func replaced(_ made: String, _ expires: String) throws -> Bool {
            try environment([], ["command": ["madeAt": "2026-12-22T\(made)Z", "expiresAt": "2026-12-22T\(expires)Z"]]).replaces(Self.at("11:20:00"))
        }
        #expect(try !replaced("10:20:00", "11:20:00") && !replaced("10:20:00", "11:45:00") && !replaced("10:10:00", "11:45:00"))
        #expect(try replaced("10:20:05", "11:20:05") && !environment([]).replaces(Self.at("11:20:00")))
    }

    @Test func namesWhatASwitchCopiesRightNow() throws {
        #expect(try environment([copy("db"), copy("web", "running", path: "/uploads")], volumes: ["/uploads"]).copyingNow == ["web /uploads"])
        #expect(try environment([copy("db")], volumes: ["/uploads"]).copyingNow.isEmpty)
    }

    @Test func goesBackWhileSomethingOfItStands() throws {
        func can(_ state: String, _ more: Values = [:]) throws -> Bool { try (Self.made(Self.cutover(state, more)) as MoveEnvironment.Cutover).canMoveBack }
        #expect(try can("switched", ["domains": [Self.domain("cloudflare", switched: true)]]))
        #expect(try can("failed", ["stopped": ["x"]]))
        #expect(try !can("failed", ["domains": [Self.domain("cloudflare")]]))
        #expect(try !can("running", ["stopped": ["x"]]))
    }

    // MARK: From Dokploy

    private static let folders = ["/data", "/uploads"]
    private var all: [Values] { [copy("db"), copy("web", path: "/data"), copy("web", path: "/uploads")] }

    private func dokploy(_ copies: [Values], _ more: Values = [:], _ domain: String? = "elsewhere", web: Values = ["is": "online"], switches: Bool = true) throws -> Move {
        try #require(Move(environment(copies, more, volumes: Self.folders), [service("web", web, domain: domain, volumes: Self.folders), service("db")], from: .dokploy, switches: switches, now: Self.at("10:30:00")))
    }
    private func steps(_ move: Move) -> [Move.Kind] { move.steps.map(\.id) }

    @Test func needsNoCopyBeforeTheSwitch() throws {
        let short: [Move.Kind] = [.bring, .services, .switch, .finish], whole: [Move.Kind] = [.bring, .data, .services, .switch, .finish]
        #expect(try steps(dokploy([])) == short)
        #expect(try steps(dokploy(all)) == whole)
        // A command to copy first is out; that of a switch belongs to the switch.
        #expect(try steps(dokploy([], ["command": Self.command])) == whole)
        #expect(try steps(dokploy([], ["command": Self.command, "cutover": Self.cutover("running")])) == short)
        // Nor is what a switch copies a step that was done before it.
        #expect(try steps(dokploy([copy("db", "running")], ["command": Self.command, "cutover": Self.cutover("running")])) == short)
        #expect(try steps(dokploy(all, ["cutover": Self.cutover("running")])) == short)
        #expect(try steps(dokploy(all, ["cutover": Self.cutover("failed")])) == whole)
        #expect(try dokploy([], ["cutover": Self.cutover("moving-back")]).current.title == "Move back to Dokploy")
    }

    @Test(arguments: ["live", "ready", "local"])
    func isNotFinishedWithoutItsData(_ state: String) throws {
        #expect(try dokploy([], [:], state).current.id == .data)
        #expect(try dokploy(all, [:], state).current.id == .finish)
        // Nor does it seem so while the map still has the domains here, right after a Move Back.
        let back = Self.cutover("moved-back", ["finishedAt": "2026-12-22T10:29:50Z"])
        #expect(try dokploy([copy("db", "failed")], ["cutover": back], state).current.id == .switch)
    }

    @Test func countsOnThroughASwitchForWhoeverCopiedFirst() throws {
        func count(_ copies: [Values], _ state: String? = nil) throws -> String {
            let move = try dokploy(copies, state.map { ["cutover": Self.cutover($0, ["copied": true])] } ?? [:])
            return "\(move.current.id) \(move.done)/\(move.steps.count)"
        }
        #expect(try count(all) == "switch 3/5")
        #expect(try count([copy("db", "running"), all[1], all[2]], "running") == "switch 3/5")
        #expect(try count(all, "switched") == "finish 4/5")
        #expect(try count(all, "moving-back") == "switch 3/5")
    }

    @Test func followsACopyThatAPersonMakesAfterASwitchFailed() throws {
        func after(_ copies: [Values], _ more: Values = [:], _ cutover: Values = [:]) throws -> Move {
            let failed = Self.cutover("failed", ["startedAt": "2026-12-22T09:50:00Z", "finishedAt": "2026-12-22T10:10:00Z"].merging(cutover) { $1 })
            return try dokploy(copies, ["cutover": failed].merging(more) { $1 }, web: ["is": "down"])
        }
        func how(_ m: Move) -> String { "\(m.current.id) \(m.tone.map { "\($0)" } ?? "calm") \(m.waiting ? "waiting " : "")\(m.data.map(\.state).joined(separator: ","))" }
        let its = copy("db", "failed"), out: Values = ["command": Self.command]
        func later(_ state: String) -> Values { copy("db", state, from: "10:25:00", to: "10:26:00") }
        // The copy that failed was the switch's own: that is told by the switch.
        #expect(try how(after([its])) == "switch danger failed,none,none")
        #expect(try steps(after([its])) == [.bring, .services, .switch, .finish])
        #expect(try how(after([its], [:], ["cancelled": true])) == "switch calm failed,none,none")
        // Then somebody copies.
        #expect(try how(after([its], out)) == "data warning waiting none,none,none")
        #expect(try how(after([later("running")], out)) == "data warning waiting running,none,none")
        #expect(try how(after([later("failed")])) == "data danger failed,none,none")
        #expect(try how(after([later("done")])) == "data calm done,none,none")
        #expect(try how(after([later("done"), all[1], all[2]])) == "switch danger done,done,done")
    }

    /// v0.1.0-rc.52 and older: the data is a step, and the domains are the person's.
    @Test func staysAsItWasWhereNothingSwitches() throws {
        let whole: [Move.Kind] = [.bring, .data, .services, .finish]
        #expect(try steps(dokploy([], switches: false)) == whole && steps(dokploy(all, switches: false)) == whole)
        #expect(try dokploy([], switches: false).current.id == .data && dokploy(all, switches: false).current.id == .finish)
        #expect(try steps(dokploy([], ["command": Self.command], switches: false)) == whole)
        // One without a domain of its own has no switch either way.
        #expect(try steps(dokploy([], [:], nil)) == whole)
    }

    // MARK: The plan

    private func domain(_ name: String, _ mode: String, proxy: Bool = false) -> Values {
        ["domainId": UUID().uuidString, "hostname": name, "mode": mode, "proxy": proxy].merging(mode == "cloudflare" ? ["plan": ["hash": "#\(name)"]] : [:]) { $1 }
    }
    private func plan(_ more: Values = [:]) throws -> SwitchPlan {
        try Self.made(["source": "railway", "hasToken": true, "copied": false, "apps": ["web"], "databases": ["db"], "domains": [domain("a", "cloudflare")]].merging(more) { $1 })
    }
    private func said(_ steps: [SwitchPlan.Step]) -> [String] { steps.map { "\($0.id): \($0.note ?? $0.domains.map(\.hostname).joined(separator: ","))" } }

    @Test func fromDokployNeedsOneCommandOrNoneOnceTheDataIsHere() throws {
        let new = try plan(["source": "dokploy", "databases": ["db", "web /data"]]).steps(pause: true, copyTook: 1)
        #expect(new.map(\.title) == ["Run one command on Dokploy’s server", "Pause the apps on Dokploy", "Copy the data", "Point the domains here", "Wait for the certificates"])
        #expect(new[0].note == "You get it next. Nothing stops before it runs")
        let here = try plan(["source": "dokploy", "databases": ["db", "web /data"], "copied": true]), without = here.steps(pause: true, copyTook: 1, copy: false)
        #expect(without.map(\.id) == [.pause, .copy, .dns, .certificate])
        // What is turned off keeps its name.
        #expect(without[1].title == here.steps(pause: true, copyTook: 1)[2].title && without[1].title == "Copy the data a last time")
        #expect(without[1].note == "What was written on Dokploy since the last copy stays there")
    }

    @Test func listsWhatHappensInOrderEachDomainOnce() throws {
        let p = try plan(["domains": [domain("a", "cloudflare", proxy: true), domain("b", "cloudflare"), domain("c", "manual"), domain("d", "here")]])
        #expect(said(p.steps(pause: false, copyTook: nil)) == ["pause: No downtime, but what is written there meanwhile is left behind", "copy: db, with a backup of what is here first",
                                                               "dns: a,b", "certificate: ", "proxy: a", "hand: c"])
        #expect(try said(plan(["apps": [String](), "domains": [domain("d", "here")]]).steps(pause: true, copyTook: nil)) == ["copy: db, with a backup of what is here first"])
        #expect(try said(plan(["apps": [String](), "databases": [String](), "domains": [domain("c", "manual")]]).steps(pause: true, copyTook: nil)) == ["hand: c"])
    }

    @Test func saysHowLongTheAppsAreDown() throws {
        func first(_ more: Values = [:], pause: Bool = true, _ took: TimeInterval? = nil) throws -> String? { try plan(more).steps(pause: pause, copyTook: took).first { $0.id == .pause }?.note }
        #expect(try first([:], 11 * 60) == "Down for about 12 minutes, so that nothing written there is lost")
        #expect(try first() == "Down for about 2 minutes, so that nothing written there is lost")
        #expect(try first(["databases": [String]()]) == "Down for about a minute")
        // From Dokploy only a copy of everything tells.
        #expect(try first(["source": "dokploy", "copied": true], 11 * 60) == "Down for about 12 minutes, so that nothing written there is lost")
        #expect(try first(["source": "dokploy"], 5) == "Down for as long as the copy takes, so that nothing written there is lost")
        #expect(try first(["source": "dokploy"]) == "Down for as long as the copy takes, so that nothing written there is lost")
        #expect(try first(["databases": [String]()], pause: false) == "No downtime")
        #expect(try first(["domains": [domain("c", "manual")]], 1) == "Down until you have changed the records below")
        #expect(try first(["source": "dokploy", "global": ["agent"]]) == "agent ran in the Swarm mode Global, which Dokploy cannot stop. Set it to Replicated there, remove its service with docker service rm and deploy again first")
        #expect(try first(["source": "dokploy", "global": ["agent"]], pause: false) == "No downtime, but what is written there meanwhile is left behind")
        #expect([1, 90, 89 * 60, 170 * 60].map(SwitchPlan.about) == ["about a minute", "about 2 minutes", "about 89 minutes", "about 3 hours"])
    }

    @Test func saysWhichOfSeveralEnvironmentsItPauses() throws {
        func note(_ parts: SwitchPlan.Part...) -> String? { SwitchPlan.steps(parts, copyTook: nil).first { $0.id == .pause }?.note }
        let production = SwitchPlan.Part(name: "production", plan: try plan(), pause: true)
        let paused = "down for about 2 minutes, so that nothing written there is lost"
        #expect(note(production, .init(name: "staging", plan: try plan(), pause: true)) == "Down" + paused.dropFirst(4))
        #expect(try note(production, .init(name: "staging", plan: plan(["databases": [String]()]), pause: false)) == "Only production: " + paused)
        #expect(try note(production, .init(name: "staging", plan: plan(["domains": [domain("c", "manual")]]), pause: false))
            == "Only production: \(paused). What is written in staging meanwhile is left behind")
        #expect(SwitchPlan.steps([], copyTook: nil).isEmpty)
    }

    @Test func pausesAtFirstOnlyWhereThatSavesData() throws {
        #expect(try plan().pausesAtFirst())
        #expect(try !plan(["databases": [String]()]).pausesAtFirst())
        #expect(try !plan().pausesAtFirst(copy: false))
        #expect(try !plan(["domains": [domain("c", "manual")]]).pausesAtFirst())
    }

    @Test func asksForTheTokenOnlyWhereItIsUsed() throws {
        let railway = try plan(["hasToken": false]), dokploy = try plan(["hasToken": false, "source": "dokploy"])
        #expect(railway.needsToken(pause: false, owes: false) && dokploy.needsToken(pause: true, owes: false))
        // A command copies from Dokploy, without the key; what is still stopped there needs it.
        #expect(!dokploy.needsToken(pause: false, owes: false) && dokploy.needsToken(pause: false, owes: true))
        #expect(try !plan().needsToken(pause: true, owes: true))
        #expect(MoveSource.railway.tokenNote == "Used for this, and not kept" && MoveSource.dokploy.tokenNote == "It needs the right to deploy. Used for this, and not kept")
    }

    /// A plan from before Dokploy could switch is one from Railway.
    @Test func readsThePlanOfAnOlderInstallation() throws {
        let old: SwitchPlan = try Self.made(["hasToken": true, "apps": ["web"], "databases": ["db"], "domains": [Any]()])
        #expect(old.steps(pause: true, copyTook: nil).map(\.title) == ["Pause the apps on Railway", "Copy the data a last time"])
    }

    @Test func sendsBackTheRecordsThatWereReviewed() throws {
        #expect(try Array(plan(["domains": [domain("a", "cloudflare"), domain("c", "manual")]]).reviewed.values) == ["#a"])
    }

    @Test func knowsHowLongTheLastCopyTook() throws {
        let two = try environment([copy("db"), copy("web", path: "/data", to: "10:01:00"), copy("web", "failed", path: "/uploads", to: "12:00:00")])
        #expect(two.lastCopyTook(.railway) == 120 && two.lastCopyTook(.dokploy) == 180)
        #expect(try environment([]).lastCopyTook(.railway) == nil && environment([]).lastCopyTook(.dokploy) == nil)
    }

    @Test(arguments: [("start", "started switching shop over"), ("done", "switched shop over"), ("fail", "could not switch shop over"), ("cancel", "cancelled switching shop over")])
    func isToldInTheActivityLog(_ what: String, _ says: String) throws {
        let entry: LogEntry = try Self.made(["id": UUID().uuidString, "at": "2026-12-22T10:00:00Z", "actor": ["kind": "user", "name": "Ada"], "action": "migration.cutover.\(what)", "targetKind": "project", "targetName": "shop"])
        #expect(LogWords.sentence(entry) == says)
    }

    // MARK: What is asked of the installation

    private final class Answers: URLProtocol {
        struct State {
            let host = "\(UUID().uuidString.lowercased()).switches.test"
            var asked: [String] = [], bodies: [String] = []
            /// The query of each change.
            var at: [String] = []
            /// What GET /api/move/switch answers without a token.
            var says = 410
            var cutover: [String: Any]?, command: [String: Any]?
            /// A second environment, with a switch of its own.
            var staging: [String: Any]?
            /// When the next command that is made stops working.
            var expires = "2026-12-22T11:20:00Z"
            var refuses = false
            /// The next answer to GET migration is held back until something was changed.
            var holds = false, held: [() -> Void] = []
        }
        nonisolated(unsafe) static var now = State()
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host()?.hasSuffix(".switches.test") == true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        private static var migration: [String: Any] {
            var env: [String: Any] = ["environmentId": place.uuidString, "copies": [Any](), "services": [["serviceId": web.uuidString, "name": "web", "kind": "app", "container": "shop-web"]]]
            env["cutover"] = now.cutover
            env["command"] = now.command
            let envs = [env] + (now.staging.map { [env.merging(["environmentId": staging.uuidString, "cutover": NSNull(), "command": NSNull()]) { $1 }.merging($0) { $1 }] } ?? [])
            return ["source": "dokploy", "sourceUrl": "https://dokploy.example.com", "sourceProjectId": "p", "sourceProjectName": "shop", "hasToken": false, "environments": envs]
        }

        override func startLoading() {
            let method = request.httpMethod ?? "", path = request.url!.path(), last = String(path.split(separator: "/").last ?? "")
            guard request.url?.host() == Self.now.host else { return client?.urlProtocol(self, didFailWithError: URLError(.cancelled)) ?? () }
            if method != "GET" { (Self.now.bodies.append("\(last) \(sent())"), Self.now.at.append(request.url?.query() ?? "")) }
            switch (method, last) {
            case ("GET", "switch"):
                Self.now.asked.append(path)
                answer(Self.now.says, "")
            case ("GET", "migration"):
                let before = Self.migration
                if Self.now.holds {
                    Self.now.holds = false
                    Self.now.held.append { self.answer(200, before) }
                } else { answer(200, before) }
            case ("GET", "canvas"):
                answer(200, ["connections": [Any](), "services": [["service": ["id": web.uuidString, "name": "web", "kind": "app"], "state": ["is": "online"], "domains": [Any](), "volumes": [Any]()]]])
            case ("POST", "command") where Self.now.refuses: answer(409, ["error": "not now"])
            case ("POST", "command"):
                let new = ["madeAt": (at(String(Self.now.expires.dropFirst(11).dropLast())) - 3600).ISO8601Format(), "expiresAt": Self.now.expires]
                if request.url?.query()?.contains(staging.uuidString) == true { Self.now.staging?["command"] = new } else { Self.now.command = new }
                answer(201, ["command": "curl \(Self.now.expires)", "expiresAt": Self.now.expires])
            case ("POST", "cutover"):
                (Self.now.cutover, Self.now.command) = (cutover("running", ["steps": [step("command", "running")]]), nil)
                answer(202, Self.migration)
                Self.now.held.forEach { $0() }
            case ("POST", "move-back"): answer(202, Self.migration)
            default: answer(404, ["error": "not here"])
            }
        }

        private func answer(_ status: Int, _ body: Any) {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: (body as? String).map { Data($0.utf8) } ?? (try! JSONSerialization.data(withJSONObject: body)))
            client?.urlProtocolDidFinishLoading(self)
        }

        private func sent() -> String {
            guard let stream = request.httpBodyStream else { return String(decoding: request.httpBody ?? Data(), as: UTF8.self) }
            stream.open()
            defer { stream.close() }
            var all = Data(), part = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&part, maxLength: part.count), n > 0 { all.append(contentsOf: part[0..<n]) }
            return String(decoding: all, as: UTF8.self)
        }
    }

    /// The follower of a project whose map is read, and the reading that a window keeps up, for as long as `work` takes.
    private func following(_ state: Answers.State = .init(), _ work: (MoveFollow) async throws -> Void) async throws {
        URLProtocol.registerClass(Answers.self)
        defer { URLProtocol.unregisterClass(Answers.self) }
        Answers.now = state
        let one = Installation(id: UUID(), server: URL(string: "https://\(state.host)")!, deviceID: UUID(), userName: "", userEmail: "", version: "")
        let project = ProjectModel(one, id: UUID(), environment: Self.place), follow = MoveFollow.of(project)
        await project.loadServices()
        let run = Task { await follow.run(nil) }
        defer { run.cancel() }
        try await until { follow.migration != nil }
        try await work(follow)
    }

    private func until(_ is: () -> Bool) async throws {
        for _ in 0..<500 where !`is`() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(`is`())
    }

    /// The command of a switch asks at an address that v0.1.0-rc.52 does not know. Whoever may not switch is told
    /// apart as well.
    @Test(arguments: [(410, true), (404, false), (502, nil), (200, nil)] as [(Int, Bool?)])
    func knowsWhetherItSwitches(_ says: Int, _ switches: Bool?) async throws {
        var state = Answers.State()
        state.says = says
        try await following(state) { follow in
            #expect(follow.switchesDokploy == switches && Answers.now.asked == ["/api/move/switch"])
        }
    }

    @Test func aSwitchSaysThatItCan() async throws {
        var state = Answers.State()
        (state.says, state.cutover) = (404, Self.cutover("moved-back"))
        try await following(state) { follow in #expect(follow.switchesDokploy == true && Answers.now.asked.isEmpty) }
    }

    private func begin(_ follow: MoveFollow, copy: Bool = true) async throws { try await follow.begin(plan(["source": "dokploy", "domains": [Any]()]), pause: true, copy: copy, token: "key") }

    /// Each environment is asked for by itself, also one that is not in view.
    @Test func beginsAnEnvironmentThatIsNotInView() async throws {
        var state = Answers.State()
        state.staging = [:]
        try await following(state) { follow in
            try await follow.begin(plan(["domains": [Any]()]), of: Self.staging, pause: true, token: nil)
            #expect(Answers.now.at.last?.contains(Self.staging.uuidString) == true)
            try await follow.begin(plan(["domains": [Any]()]), pause: true, token: nil)
            #expect(Answers.now.at.last?.contains(Self.place.uuidString) == true)
        }
    }

    @Test func leavesTheCopyOutOnlyWhenAsked() async throws {
        try await following { follow in
            try await begin(follow)
            try await begin(follow, copy: false)
            #expect(Answers.now.bodies == [#"cutover {"hashes":{},"pause":true,"token":"key"}"#, #"cutover {"hashes":{},"pause":true,"skipCopy":true,"token":"key"}"#])
        }
    }

    /// It is made once, shown again while the switch waits, and gone with that.
    @Test func keepsTheCommandWhileTheSwitchWaits() async throws {
        var state = Answers.State()
        state.cutover = Self.cutover("running", ["steps": [Self.step("command", "running")]])
        try await following(state) { follow in
            #expect(!follow.makesNewCommand)
            follow.showSwitchCommand()
            try await until { follow.switchCommand?.made != nil && follow.move?.env.command != nil }
            #expect(follow.switchCommand?.again == false && !follow.makesNewCommand && !follow.hasNewerCommand)
            follow.showSwitchCommand()
            try await Task.sleep(for: .milliseconds(50))
            #expect(Answers.now.bodies == ["command {}"])
            // It runs, and lasts longer for that.
            Answers.now.command?["expiresAt"] = "2026-12-22T11:35:00Z"
            try await until { follow.move?.env.command?.expiresAt == Self.at("11:35:00") }
            #expect(!follow.hasNewerCommand && !follow.makesNewCommand)
            // Somebody makes one elsewhere.
            Answers.now.command = ["madeAt": "2026-12-22T10:40:00Z", "expiresAt": "2026-12-22T11:40:00Z"]
            try await until { follow.hasNewerCommand }
            #expect(follow.makesNewCommand)
            Answers.now.expires = "2026-12-22T11:50:00Z"
            await follow.makeSwitchCommand()
            try await until { !follow.hasNewerCommand }
            #expect(follow.switchCommand?.again == true && follow.switchCommand?.made?.command == "curl 2026-12-22T11:50:00Z")
            Answers.now.cutover = Self.cutover("running", ["steps": [Self.step("command", "done"), Self.step("copy", "running")]])
            try await until { follow.switchCommand == nil }
        }
    }

    @Test func keepsACommandForEachEnvironment() async throws {
        var state = Answers.State()
        state.cutover = Self.cutover("running", ["steps": [Self.step("command", "running")]])
        state.staging = ["cutover": Self.cutover("running", ["steps": [Self.step("command", "running")]])]
        try await following(state) { follow in
            let project = follow.project
            // Its answer comes when the other one is in view.
            let making = Task { await follow.makeSwitchCommand() }
            try await until { follow.switchCommand != nil }
            project.wanted = Self.staging
            await making.value
            try await until { follow.move != nil }
            #expect(follow.switchCommand == nil && !follow.makesNewCommand)
            Answers.now.expires = "2026-12-22T11:50:00Z"
            follow.showSwitchCommand()
            try await until { follow.switchCommand?.made != nil }
            project.wanted = Self.place
            try await until { follow.move?.env.command != nil }
            #expect(follow.switchCommand?.made?.command == "curl 2026-12-22T11:20:00Z" && !follow.makesNewCommand)
            // One ends, the other waits on.
            Answers.now.cutover = Self.cutover("moved-back")
            try await until { follow.switchCommand == nil }
            project.wanted = Self.staging
            try await until { follow.move?.env.command != nil }
            #expect(follow.switchCommand?.made?.command == "curl 2026-12-22T11:50:00Z" && !follow.makesNewCommand)
        }
    }

    @Test func makesAnotherWhereNoneWasMadeHere() async throws {
        var state = Answers.State()
        (state.cutover, state.command, state.refuses) = (Self.cutover("running", ["steps": [Self.step("command", "running")]]), Self.command, true)
        try await following(state) { follow in
            #expect(follow.makesNewCommand)
            await follow.makeSwitchCommand()
            #expect(follow.switchCommand?.failure == "Not now" && follow.switchCommand?.made == nil)
            Answers.now.refuses = false
            follow.showSwitchCommand()
            try await until { follow.switchCommand?.made != nil }
            #expect(follow.switchCommand?.again == true && follow.switchCommand?.failure == nil)
        }
    }

    /// A reading from before the switch would close the command that it waits for.
    @Test func aReadingFromBeforeAChangeIsNotBelieved() async throws {
        var state = Answers.State()
        state.command = ["madeAt": Date.now.ISO8601Format(), "expiresAt": (Date.now + 600).ISO8601Format()]
        try await following(state) { follow in
            Answers.now.holds = true
            try await until { !Answers.now.held.isEmpty }
            try await begin(follow)
            try await Task.sleep(for: .milliseconds(200))
            #expect(follow.move?.env.cutover?.waitsForCommand == true)
        }
    }

    @Test func cancellingNeedsNoKey() async throws {
        try await following { follow in
            try await begin(follow)
            #expect(follow.cancelled == nil)
            try await follow.cancelSwitch()
            #expect(follow.cancelled == Self.at("11:00:00") && Answers.now.bodies.last == "move-back {}")
        }
    }
}
