import Foundation
import Testing
@testable import Servera

private let node = UUID(uuidString: "0b8e7c52-3c1b-4b0e-9d0a-5b7f7a3f9f10")!
private let worker = VMLook(role: .worker(.init(dials: "http://10.127.0.2:51880", nodeID: node, installationURL: "https://k7f3q.servera.run")))

/// This Mac with an installation of its own, as the helper keeps it.
private func own(_ phase: HostStatus.Phase = .running) -> HostStatus {
    var s = HostStatus()
    (s.mode, s.phase, s.installed, s.step) = (.installation, phase, true, .ready)
    (s.nodeName, s.cpus, s.memoryGB, s.diskGB, s.panelPort, s.appsPort) = ("mac", 4, 8, 100, 4081, 4080)
    (s.keepAwake, s.reachesHome) = (false, true)
    return s
}

private func moved(_ phase: HostStatus.Phase = .running) -> HostStatus {
    var s = own(phase).settled(by: worker, marked: true)!
    s.phase = phase
    return s
}

/// What the VM answers when the helper asks what it is (ADR 0115).
struct VMLookTests {
    @Test func aServerSaysWhoseItIs() {
        let look = VMLook("""
        there
        SERVERA_SERVER_URL=http://10.127.0.2:51880
        SERVERA_NODE_ID=\(node.uuidString.lowercased())
        SERVERA_INSTALLATION_URL="https://k7f3q.servera.run"
        whole
        """)
        #expect(look == worker)
    }

    @Test func anInstallationNamesNoOtherServer() {
        #expect(VMLook("there\n\nwhole") == VMLook(role: .home))
        #expect(VMLook("there\nSERVERA_SERVER_URL=\nwhole") == VMLook(role: .home))
        #expect(VMLook("there\n\nmoving\nwhole") == VMLook(role: .home, moving: true))
        #expect(VMLook("whole") == VMLook(role: .empty))
    }

    @Test func aServerThatJoinedByHandHasNoMoreThanItsAddress() {
        #expect(VMLook("there\nSERVERA_SERVER_URL=https://a.example\nwhole") == VMLook(role: .worker(.init(dials: "https://a.example"))))
        #expect(VMLook("there\nSERVERA_SERVER_URL=https://a.example\nSERVERA_NODE_ID=nonsense\nwhole") == VMLook(role: .worker(.init(dials: "https://a.example"))))
    }

    /// Cut off, it would be taken for an installation or for nothing at all.
    @Test func anAnswerThatIsNotWholeIsNone() {
        for text in ["", "there", "there\nSERVERA_SERVER_URL=http://10.127.0.2:51880", "ssh: connection closed"] { #expect(VMLook(text) == nil) }
    }
}

/// The command itself, run by the shell over files of a test.
struct VMLookCommandTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("look-\(UUID().uuidString)")
    private var mark: URL { root.appendingPathComponent("opt/servera/mac-helper") }
    private var move: URL { root.appendingPathComponent("var/lib/servera/home/mover.json") }
    private let retired = "var/lib/docker/volumes/servera_servera-server-data/_data/retired.json"

    private func write(_ text: String, _ path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    /// `docker` is what it answers in the place of Docker.
    private func look(docker: String = "echo 1a2b") throws -> VMLook? {
        let shell = Process(), out = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "timeout() { shift; \"$@\"; }\ndocker() { \(docker); }\n" + VMLook.command(root: root.path)]
        shell.standardOutput = out
        try shell.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        shell.waitUntilExit()
        #expect(!text.contains("secret"))
        return VMLook(text)
    }

    @Test func anInstallationGetsTheMarkOfItsHelperAndAServerNone() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try look() == VMLook(role: .empty))
        #expect(!FileManager.default.fileExists(atPath: mark.path))

        try write("SERVERA_SECRET_KEY=secret\nSERVERA_NODE_NAME=mac\n", "opt/servera/.env")
        #expect(try look() == VMLook(role: .home))
        #expect(try String(contentsOf: mark, encoding: .utf8) == "1\n")
        let mode = try FileManager.default.attributesOfItem(atPath: mark.path)[.posixPermissions] as? Int
        #expect(mode == 0o644)

        try FileManager.default.removeItem(at: mark)
        try write("SERVERA_NODE_TOKEN=secret\nSERVERA_SERVER_URL=http://10.127.0.2:51880\nSERVERA_NODE_ID=\(node.uuidString)\nSERVERA_INSTALLATION_URL=https://k7f3q.servera.run\n", "opt/servera/.env")
        #expect(try look() == worker)
        #expect(!FileManager.default.fileExists(atPath: mark.path))
    }

    @Test func aCopyBroughtBackFromABackupSaysThatItIsOne() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("A=1\n", "opt/servera/.env")
        #expect(try look()?.retired == false)
        try write(#"{"term":2,"found":true}"#, retired)
        #expect(try look() == VMLook(role: .home, retired: true))
        // A server that keeps the copy it was moved from is a server.
        try write("SERVERA_SERVER_URL=http://10.127.0.2:51880\nSERVERA_NODE_ID=\(node.uuidString)\nSERVERA_INSTALLATION_URL=https://k7f3q.servera.run\n", "opt/servera/.env")
        #expect(try look() == worker)
    }

    @Test func aMoveCountsWhileItsProgramIsThere() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("A=1\n", "opt/servera/.env")
        try write("{}", "var/lib/servera/home/mover.json")
        // It has just begun: its program may not be there yet.
        #expect(try look(docker: ":")?.moving == true)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-3600)], ofItemAtPath: move.path)
        #expect(try look()?.moving == true)
        #expect(try look(docker: "return 1")?.moving == true)
        #expect(try look(docker: ":")?.moving == false)
        try FileManager.default.removeItem(at: move)
        #expect(try look()?.moving == false)
    }
}

/// An installation that moved leaves a server behind, whatever cut the change off.
struct SettlingTests {
    @Test func theInstallationBecomesAServerAndKeepsWhatIsTheMacs() {
        let next = moved()
        #expect(next.mode == .node && next.joined && !next.installed && next.step == nil)
        #expect(next.nodeID == node && next.installationURL == "https://k7f3q.servera.run")
        #expect(next.panelPort == 4081 && next.appsPort == 4080 && next.size == HostSize(cpus: 4, memoryGB: 8, diskGB: 100))
        #expect(!next.keepAwake && next.reachesHome == true && next.phase == .running && next.passesOn)
        #expect(next.elsewhere == "k7f3q.servera.run")
    }

    @Test func nothingChangesWhereItIsThatAlready() {
        #expect(moved().settled(by: worker, marked: false) == nil)
        #expect(own().settled(by: VMLook(role: .home), marked: true) == nil)
        #expect(own().settled(by: VMLook(role: .empty), marked: true) == nil)
        var joined = HostStatus()
        (joined.phase, joined.joined, joined.nodeID, joined.installationURL) = (.running, true, UUID(), "https://a.example")
        #expect(joined.settled(by: VMLook(role: .worker(.init(dials: "https://a.example"))), marked: false) == nil)
        #expect(!joined.passesOn)
    }

    /// The three states a disk may be found in: before, with the state written, and with the mark gone too.
    @Test func whereverItIsCutOffTheNextLookEndsIt() {
        let mark = HostMark(own())
        for (saved, there) in [(own(), true), (moved(), true), (moved(), false)] {
            let start = HostStatus.takenUp(saved, mark: there ? mark : nil)
            #expect(!start.byMark)
            let end = start.status.settled(by: worker, marked: there) ?? start.status
            #expect(end == moved())
            #expect(end.settled(by: worker, marked: false) == nil)
        }
    }

    @Test func aStateThatIsLostIsReadFromTheMark() {
        let start = HostStatus.takenUp(nil, mark: HostMark(own()))
        #expect(start.byMark && start.status.mode == .installation && start.status.phase == .stopped && start.status.panelPort == 4081)
        #expect(start.status.settled(by: worker, marked: true)?.passesOn == true)
        #expect(HostStatus.takenUp(nil, mark: nil).status == HostStatus())
        #expect(HostStatus.takenUp(nil, mark: HostMark()).status.phase == .installing)
    }

    @Test func aCopyMadeTheHomeAgainIsAnInstallation() throws {
        let back = try #require(moved().settled(by: VMLook(role: .home), marked: false))
        #expect(back.mode == .installation && back.installed && back.nodeID == nil && !back.passesOn && back.panelPort == 4081)
    }

    @Test func theMoveReachesTheAppAndAHelperOfBeforeSaysNothing() throws {
        var status = own()
        (status.moving, status.unsettled, status.isCopy) = (true, true, true)
        #expect(try JSONDecoder().decode(HostStatus.self, from: JSONEncoder().encode(status)) == status)
        #expect(try JSONDecoder().decode(HostStatus.self, from: Data(#"{"phase":"running"}"#.utf8)).moving == nil)
    }
}

/// What a move, and what it leaves behind, does to Stop, Resize and Remove, and to the Mac's sleep.
struct MovingTests {
    @Test func nothingTakesTheVMAwayInTheMiddle() {
        for ask in [HostAsk.stop, .resize, .remove(.installation), .remove(.node)] {
            #expect(ask.refusal(VMLook(role: .home, moving: true), moving: true, joined: false) == HostAsk.moving)
        }
        #expect(HostAsk.stop.refusal(VMLook(role: .home), moving: false, joined: false) == nil)
        #expect(HostAsk.resize.refusal(worker, moving: false, joined: true) == nil)
    }

    @Test func removeTakesOnlyWhatItIsAskedFor() {
        #expect(HostAsk.remove(.installation).refusal(worker, moving: false, joined: false) == HostAsk.elsewhere)
        #expect(HostAsk.remove(.installation).refusal(VMLook(role: .home), moving: false, joined: false) == nil)
        #expect(HostAsk.remove(.node).refusal(worker, moving: false, joined: true) == nil)
        #expect(HostAsk.remove(.node).refusal(VMLook(role: .home), moving: false, joined: true) == HostAsk.holdsInstallation)
        // One that is broken, or whose setup was, can go.
        #expect(HostAsk.remove(.installation).refusal(nil, moving: false, joined: false) == nil)
        #expect(HostAsk.remove(.node).refusal(VMLook(role: .home), moving: false, joined: false) == nil)
    }

    /// The move was seen, and ended or not since: only a look can say whose the VM is by now.
    @Test func oneThatWasMovingAndSaysNothingIsKeptUntilThePersonInsists() {
        let remove = HostAsk.remove(.installation)
        #expect(remove.refusal(nil, moving: false, joined: false, unsettled: true) == HostAsk.unread)
        #expect(remove.refusal(nil, moving: true, joined: false, unsettled: true) == HostAsk.moving)
        #expect(remove.refusal(VMLook(role: .home), moving: false, joined: false, unsettled: true) == nil)
        // It is not held for ever: it can be stopped, and removed by whoever was told.
        #expect(HostAsk.stop.refusal(nil, moving: false, joined: false, unsettled: true) == nil)
        #expect(HostAsk.removeUnread.refusal(nil, moving: false, joined: false, unsettled: true) == nil)
        #expect(HostAsk.removeUnread.refusal(nil, moving: true, joined: false, unsettled: true) == HostAsk.moving)
        #expect(HostAsk.removeUnread.refusal(worker, moving: false, joined: true, unsettled: false) == HostAsk.elsewhere)
    }

    /// "Broken" is also what Lima says of a VM whose host agent was slow to answer, and nothing when it failed.
    @Test func onlyAVMThatIsOffIsNotAsked() {
        for state in ["Running", "Broken", ""] { #expect(HostAsk.asksFirst(lima: state, there: true)) }
        #expect(!HostAsk.asksFirst(lima: "Stopped", there: true))
        #expect(!HostAsk.asksFirst(lima: "", there: false))
    }

    @Test func aMoveHoldsTheMacAndNotForEver() {
        let now = Date.now
        #expect(HostMove.holds(seen: now.addingTimeInterval(-60), phase: .running, now: now))
        #expect(HostMove.holds(seen: now.addingTimeInterval(-60), phase: .failed, now: now))
        #expect(!HostMove.holds(seen: now.addingTimeInterval(-60), phase: .stopped, now: now))
        #expect(!HostMove.holds(seen: now.addingTimeInterval(-601), phase: .running, now: now))
        #expect(!HostMove.holds(seen: nil, phase: .running, now: now))
    }

    @Test func theMacStaysAwakeThroughAMoveWhateverIsSet() {
        #expect(!HostMove.keepsAwake(own(), seen: nil))
        #expect(HostMove.keepsAwake(own(), seen: .now))
        #expect(!HostMove.keepsAwake(own(.stopped), seen: .now))
        var awake = moved()
        awake.keepAwake = true
        #expect(HostMove.keepsAwake(awake, seen: nil))
    }

    @Test func theMacStaysAwakeWhileItIsSetUp() {
        var status = own()
        status.keepAwake = true
        for (phase, awake) in [(HostStatus.Phase.creating, true), (.starting, true), (.joining, true), (.installing, true), (.stopping, false), (.stopped, false), (.failed, false), (.removing, false)] {
            status.phase = phase
            #expect(HostMove.keepsAwake(status, seen: nil) == awake, "\(phase)")
        }
    }
}

/// When the app leaves this Mac's own address for the installation's new one.
struct FollowingTests {
    private let here = Installation(id: UUID(), server: URL(string: "http://127.0.0.1:4081")!, deviceID: UUID(), userName: "", userEmail: "", version: "",
                                    local: .init(publicURL: URL(string: "https://k7f3q.servera.run")!, appsPort: 4080))
    private func said(_ json: String) throws -> HomeWord { .said(try APIClient.jsonDecoder.decode(SystemHome.self, from: Data(json.utf8))) }
    private func home(_ rest: String) throws -> HomeWord { try said(#"{"nodeId":"\#(node.uuidString)","name":"fra","copies":[]\#(rest)}"#) }
    private let there = #","movedAt":"2026-12-23T15:07:22.123Z","url":"https://k7f3q.servera.run/","reachable":true"#

    @Test func itGoesOnceTheNewAddressLeadsThere() throws {
        #expect(HomeFollowing.next(here, helper: moved(), word: try home(there)) == URL(string: "https://k7f3q.servera.run"))
        #expect(HomeFollowing.next(here, helper: moved(), word: try home(there.replacingOccurrences(of: "true", with: "false"))) == nil)
        #expect(HomeFollowing.next(here, helper: moved(), word: try home("")) == nil)
        #expect(HomeFollowing.next(here, helper: moved(), word: .nothing) == nil)
    }

    @Test func onlyFromAnInstallationThatLeftThisMac() throws {
        // Made the home by hand on this Mac, it says it moved as well.
        #expect(HomeFollowing.next(here, helper: own(), word: try home(there)) == nil)
        #expect(HomeFollowing.next(here, helper: nil, word: try home(there)) == nil)
        var gone = here
        (gone.local, gone.server) = (nil, URL(string: "https://k7f3q.servera.run")!)
        #expect(HomeFollowing.next(gone, helper: moved(), word: try home(there)) == nil)
    }

    @Test func whereNobodyPassesOnTheHelperKnowsTheAddress() {
        #expect(HomeFollowing.next(here, helper: moved(.stopped), word: .silent) == URL(string: "https://k7f3q.servera.run"))
        #expect(HomeFollowing.next(here, helper: own(.stopped), word: .silent) == nil)
    }

    @Test func theTokenGoesNowhereInTheOpen() throws {
        for url in ["http://k7f3q.servera.run", "http://127.0.0.1:4081", "", "nonsense here"] {
            #expect(HomeFollowing.next(here, helper: moved(), word: try home(#","movedAt":"2026-12-23T15:07:22Z","url":"\#(url)","reachable":true"#)) == nil)
        }
        #expect(HomeFollowing.next(here, helper: moved(), word: try home(#","movedAt":"2026-12-23T15:07:22Z","url":"http://servera.localhost","reachable":true"#)) != nil)
    }

    @Test func itIsTheOneItWasPairedWith() {
        #expect(HomeFollowing.isSame(Data(#"{"installation":"\#(here.id.uuidString.lowercased())","term":1,"proof":"x"}"#.utf8), as: here))
        #expect(!HomeFollowing.isSame(Data(#"{"installation":"\#(UUID().uuidString)","term":1}"#.utf8), as: here))
        #expect(!HomeFollowing.isSame(Data("<html>".utf8), as: here))
    }

    @Test func aRefusalIsAWordAndSilenceIsNone() {
        for status in [403, 404] { if case .nothing = HomeWord(APIError(status: status, message: nil)) {} else { Issue.record("\(status) is an answer") } }
        for error in [APIError(status: 503, message: nil), APIError(status: 0, message: nil), URLError(.cannotConnectToHost)] as [any Error] {
            if case .silent = HomeWord(error) {} else { Issue.record("\(error) is no answer") }
        }
    }
}

/// What Remove takes away on a Mac whose installation may have moved.
struct MacRemovalTests {
    private let there = SystemHome(nodeId: node, name: "fra", movedAt: .now, url: nil, reachable: false)

    @Test func anInstallationThatMovedIsNeverRemovedFromHere() {
        #expect(MacRemoval.of(own(), seen: true, home: nil) == .installation)
        #expect(MacRemoval.of(own(.stopped), seen: false, home: nil) == .installation)
        #expect(MacRemoval.of(moved(), seen: true, home: nil) == .server)
        #expect(MacRemoval.of(moved(.stopped), seen: false, home: nil) == .server)
    }

    /// Nothing is closed at Cloudflare and no key is deleted where the installation may go on elsewhere.
    @Test func whatLivesOnKeepsItsKeysAndItsAddresses() {
        #expect(!MacRemoval.mayLiveOn(own(), seen: true))
        #expect(!MacRemoval.mayLiveOn(own(), seen: false))
        #expect(!MacRemoval.mayLiveOn(nil, seen: false))
        var copy = own()
        copy.isCopy = true
        #expect(MacRemoval.of(copy, seen: true, home: nil) == .installation)
        #expect(MacRemoval.mayLiveOn(copy, seen: true) && MacRemoval.mayLiveOn(copy, seen: false))
        var unsettled = own()
        unsettled.unsettled = true
        #expect(MacRemoval.mayLiveOn(unsettled, seen: false) && !MacRemoval.mayLiveOn(unsettled, seen: true))
    }

    /// The app needs this Mac while the installation answers through it, and only then.
    @Test func anInstallationThatIsGoneDoesNotHoldTheMac() {
        #expect(HomeWay.left(by: .said(there)) == .thisMac)
        #expect(HomeWay.left(by: .silent) == .unknown)
        #expect(HomeWay.left(by: .nothing) == .unknown)
    }

    @Test func inTheMiddleItIsNot() {
        var moving = own()
        moving.moving = true
        #expect(MacRemoval.of(moving, seen: true, home: nil) == .no(HostAsk.moving))
        // The VM did not say what it is, and the installation says that it left.
        guard case .no = MacRemoval.of(own(), seen: false, home: there) else { Issue.record("It would be removed"); return }
    }
}
