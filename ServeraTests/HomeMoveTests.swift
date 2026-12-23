import Foundation
import Testing
@testable import Servera

/// The move of Servera itself, as the dashboard says it (web/src/features/nodes/home.test.ts), and what
/// belongs to it: the names that lead to a server, and a server that is emptied.
struct HomeMoveTests {
    private static let small = UUID(), big = UUID()
    private static let at = Date(timeIntervalSince1970: 1_782_208_800)

    private func move(_ change: (inout HomeMove) -> Void = { _ in }) -> HomeMove {
        var move = HomeMove(attempt: "a", fromId: Self.small, fromName: "small", toId: Self.big, toName: "big", state: "running", step: "prepare")
        change(&move)
        return move
    }

    private func stages(_ step: String, _ state: String = "running", away: Bool = false) -> [UpgradeStage] {
        move { $0.step = step; $0.state = state }.steps(away: away).map(\.stage)
    }

    private func decoded<T: Decodable>(_ json: String) throws -> T { try APIClient.jsonDecoder.decode(T.self, from: Data(json.utf8)) }

    @Test func goesThroughItsSteps() {
        #expect(stages("check") == [.now, .later, .later])
        #expect(stages("hold") == [.now, .later, .later])
        #expect(stages("switch") == [.done, .now, .later])
        #expect(stages("start") == [.done, .now, .later])
        #expect(stages("follow") == [.done, .done, .now])
        #expect(stages("done", "done") == [.done, .done, .done])
    }

    @Test func takesNoAnswerForTheChange() {
        #expect(stages("hold", away: true) == [.done, .now, .later])
        #expect(stages("follow", away: true) == [.done, .done, .now])
    }

    @Test func saysHowFarItIs() {
        let steps = move { $0.percent = 40; $0.detail = "Copying the buckets"; $0.expectedSeconds = 22 }.steps()
        #expect(steps.map(\.name) == ["Copy everything", "Start on big", "Connect small"])
        #expect([steps[0].value, steps[0].note, steps[1].note] == ["40%", "Copying the buckets", "Servera is away for about 25 seconds"])
        #expect(move { $0.step = "hold"; $0.waitsFor = ["a backup of db", "a build of web"] }.steps()[0].note == "Waits for a backup of db, a build of web")
        #expect(move { $0.expectedSeconds = 600 }.steps()[1].note == "Servera is away for about 10 minutes")
        #expect(move { $0.expectedSeconds = 1 }.steps()[1].note == "Servera is away for about 5 seconds")
        let away = move { $0.percent = 100; $0.detail = "Copying"; $0.expectedSeconds = 22 }.steps(away: true)
        #expect([away[0].value, away[0].note, away[1].note] == [nil, nil, "Servera answers again in a moment"])
    }

    @Test func canBeCalledOffUntilServeraStepsAside() {
        let steps = ["check", "prepare", "hold", "switch", "start", "follow"]
        #expect(steps.filter { step in move { $0.step = step }.cancellable } == ["check", "prepare", "hold"])
        #expect(!move { $0.state = "failed" }.cancellable)
    }

    @Test func tellsOfAFailureForADay() {
        let failed = move { $0.state = "failed"; $0.endedAt = Self.at }
        #expect(failed.failedLately(now: Self.at + 3_600))
        #expect(!failed.failedLately(now: Self.at + 90_000))
        #expect(!move().failedLately(now: Self.at))
    }

    @Test func saysWhatKeepsTheAddressWhereItWas() {
        #expect(SystemHome.Address(through: "mac", step: "certificate", problem: "big does not answer: open TCP 443").note == "big does not answer: open TCP 443")
        #expect(SystemHome.Address(through: "mac", step: "certificate").note == "The address moves once its certificate is here.")
        #expect(SystemHome.Address(through: "mac", step: "pointed").note.contains("leads here now"))
        #expect(SystemHome.Address(through: "mac", step: "tunnel").note == "Its tunnel is moving.")
    }

    private func node(_ more: String = "") throws -> ServerNode {
        try decoded(#"{"id":"\#(Self.small)","name":"small","status":"online","schedulable":false,"online":true\#(more)}"#)
    }

    @Test func saysWhereAPrivateInstallationOpens() {
        let home = SystemHome(nodeId: Self.small, name: "small", url: "https://k7f3q.example.com")
        #expect(home.opens(door: "none") == "k7f3q.example.com")
        #expect([home.opens(door: "address"), home.opens(door: "cloudflare"), home.opens(door: nil), SystemHome(nodeId: Self.small, name: "small").opens(door: "none")] == [nil, nil, nil, nil])
    }

    @Test func asksAnewHowItIsReached() {
        let before = SystemHome(nodeId: Self.small, name: "small")
        var moving = before, moved = SystemHome(nodeId: Self.big, name: "big"), through = moved
        moving.move = move()
        moved.move = move { $0.state = "done" }
        through.address = .init(through: "small", step: "pointed")
        #expect(Set([before, moving, moved, through].map(\.reach)).count == 4)
        // How far the copy is says nothing about that.
        var further = moving
        further.move?.percent = 50
        #expect(further.reach == moving.reach)
    }

    @Test func anEmptiedServerGoesWhenNothingLeadsThere() throws {
        let node = try node(), home = SystemHome(nodeId: Self.big, name: "big")
        func name(_ type: String) -> NodeNames.Name { .init(record: "a.example.com", kind: "domain", type: type, value: nil, cloudflare: nil) }
        #expect(node.canGo(NodeNames(), home))
        // Not known yet.
        #expect(!node.canGo(nil, home) && !node.canGo(NodeNames(), nil))
        #expect(!node.canGo(NodeNames(names: [name("A")]), home) && !node.canGo(NodeNames(unread: ["b.example.com"]), home))
        // An IPv6 address is listed, and holds nothing back.
        #expect(node.canGo(NodeNames(names: [name("AAAA")]), home) && NodeNames(names: [name("AAAA")]).still == nil)
        // Visitors come in through it: no record says so, and it would take the way in with it.
        var through = home
        through.address = .init(through: "small", step: "certificate", throughId: Self.small)
        #expect(!node.canGo(NodeNames(), through))
        through.address = .init(through: "small", step: "certificate")
        #expect(!node.canGo(NodeNames(), through))
        through.address = .init(through: "small", step: "certificate", throughId: Self.big)
        #expect(node.canGo(NodeNames(), through))
    }

    @Test func readsWhereServeraRuns() throws {
        let home: SystemHome = try decoded("""
        {"nodeId":"\(Self.small)","name":"small","copies":[{"nodeId":"\(Self.big)","name":"big"}],"former":["\(Self.big)"],"reachable":true,
         "move":{"attempt":"a","fromId":"\(Self.small)","fromName":"small","toId":"\(Self.big)","toName":"big","state":"running","step":"something new",
                 "startedAt":"2026-12-23T10:00:00Z","updatedAt":"2026-12-23T10:00:00Z","percent":12}}
        """)
        #expect(home.moving && home.pause == 2)
        #expect(home.wasOn(Self.big) && !home.wasOn(Self.small) && home.hasCopy(on: Self.big))
        // A step this app does not know of is the first one still, and cannot be called off.
        #expect(home.move?.steps().map(\.stage) == [.now, .later, .later] && home.move?.cancellable == false)
        let bare: SystemHome = try decoded(#"{"nodeId":"\#(Self.small)","name":"small"}"#)
        #expect(!bare.moving && bare.pause == 60 && !bare.wasOn(Self.big))
        // The one it runs on now is none it was on.
        var back = home
        back.former = [Self.small]
        #expect(!back.wasOn(Self.small))
    }

    @Test func asksWhatItWaitsFor() throws {
        let clear: HomeCheck = try decoded(#"{"problems":[],"waitsFor":["a backup of db","a build of web"]}"#)
        #expect(clear.clear && clear.question.hasSuffix("where they are. It starts now and waits for a backup of db, a build of web."))
        #expect(HomeCheck().question.hasSuffix("Your apps keep running where they are."))
        #expect(!HomeCheck(problems: ["big is offline"]).clear)
    }

    @Test func namesWhatStillLeadsHere() throws {
        func names(_ records: [String]) -> NodeNames {
            NodeNames(names: records.map { .init(record: $0, kind: "domain", type: "A", value: "203.0.113.10", cloudflare: nil) })
        }
        #expect(names([]).warning == nil && names([]).still == nil)
        #expect(names(["a.example.com"]).warning == "a.example.com still leads here and will stop working.")
        // One record has an A and an AAAA.
        #expect(names(["a.example.com", "a.example.com"]).warning == "a.example.com still leads here and will stop working.")
        #expect(names(["a", "b", "c"]).warning == "a, b and c still lead here and will stop working.")
        #expect(names(["a", "b", "c", "d"]).warning == "4 names still lead here and will stop working.")
        #expect(names(["a"]).still == "1 name still leads here" && names(["a", "b"]).still == "2 names still lead here")

        let list: NodeNames = try decoded("""
        {"names":[{"record":"*.apps.example.com","kind":"apps","type":"A","value":"203.0.113.10","cloudflare":true},{"record":"shop.example.com","kind":"domain","type":"A"}],
         "unread":["old.example.com"],"to":"203.0.113.20","toName":"big"}
        """)
        #expect(list.own && list.toName == "big")
        #expect(NodeNames.doubt(list) == "Could not check whether old.example.com still leads here.")
        #expect(NodeNames.doubt(NodeNames(unread: ["a", "b"])) == "Could not check whether a and b still lead here.")
        #expect(NodeNames.doubt(nil) == "Could not check whether names still lead here." && NodeNames.doubt(names(["a"])) == nil)
        #expect(list.names.map(\.says) == ["A 203.0.113.10", "Behind Cloudflare: change it there"])
        #expect(list.names.map(\.purpose) == ["Generated addresses", nil])
    }

    @Test func countsWhatLeavesAServer() throws {
        let service = UUID(), environment = UUID(), gone = UUID()
        func left(_ id: UUID, _ name: String) -> ServerEmptying.Left { .init(serviceId: id, environmentId: environment, name: name, why: "It has a standby here") }
        func emptying(_ moved: Int, now: String?) -> ServerEmptying {
            .init(toId: nil, toName: "big", state: "running", total: 4, moved: moved, left: [left(service, "db"), left(gone, "cache")], now: now, detail: nil)
        }
        #expect(emptying(1, now: "web").title == "Moving web to big, 4 of 4")
        #expect(emptying(0, now: nil).title == "Moving everything to big, 3 of 4")
        #expect(emptying(4, now: "web").title == "Moving web to big, 4 of 4")

        // What was moved by hand since is no longer named.
        let contents: ServerContents = try decoded("""
        {"reported":true,"services":[],"others":[],"volumes":[{"id":"\(UUID())","name":"data","mountPath":"/data","usedBytes":1,"projectId":"\(UUID())","projectName":"shop",
         "serviceId":"\(service)","serviceName":"db","environmentId":"\(environment)","environmentName":"production"}],
         "emptying":{"nodeId":"\(UUID())","toId":"\(UUID())","toName":"big","state":"stopped","total":4,"moved":1,"left":[],"startedAt":"2026-12-23T10:00:00Z"}}
        """)
        #expect(emptying(1, now: nil).stayed(contents.volumes).map(\.left.name) == ["db"])
        #expect(contents.emptying?.runs == false)
    }

    @Test func anInstallationOnAComputerConnectsToTheServer() throws {
        #expect([nil, "address", "cloudflare", "none"].map(DialsOut.from(door:)) == [false, false, true, true])
        // Behind its tunnel still, but on a server: one behind a router finds it there.
        let computer = try node(), server = try node(#","meshEndpoint":"203.0.113.20:51820""#)
        #expect(["address", "cloudflare", "none"].map { DialsOut.fromComputer(door: $0, lead: computer) } == [false, true, true])
        #expect(["address", "cloudflare", "none"].map { DialsOut.fromComputer(door: $0, lead: server) } == [false, false, false])
        #expect(["203.0.113.10", "203.0.113", "example.com", "203.0.113.10:22", ""].map(DialsOut.isAddress) == [true, false, false, false, false])
    }

    @Test func anAddressAsksWhetherServeraMoves() throws {
        let asking = try #require(URL(string: "/servers/\(Self.big)#move-servera")), plain = try #require(URL(string: "/servers/\(Self.big)"))
        let place = try #require(Place(address: asking))
        #expect(place.server == Self.big && place.section == Place.moveHome)
        #expect(place.farther?.section == nil)
        #expect(Place(address: plain)?.section == nil)
    }
}
