import Foundation
import Testing
@testable import Servera

/// Whose server this Mac is, by what the helper keeps (Use This Mac asks).
struct HostStatusTests {
    private func status(_ phase: HostStatus.Phase, _ mode: HostStatus.Mode = .node, url: String? = "https://servera.example.com") -> HostStatus {
        var s = HostStatus()
        (s.phase, s.mode, s.installationURL) = (phase, mode, url)
        return s
    }

    @Test func aServerOfAnotherInstallationIsNamed() {
        for phase in [HostStatus.Phase.running, .stopped, .failed, .joining] { #expect(status(phase).elsewhere == "servera.example.com") }
        #expect(status(.running, url: nil).elsewhere == "another Servera")
    }

    @Test func aFreeMacAndItsOwnServeraAreNot() {
        #expect(status(.none).elsewhere == nil)
        #expect(status(.removing).elsewhere == nil)
        #expect(status(.running, .installation, url: nil).elsewhere == nil)
    }
}

/// Whether what runs on this Mac may reach its other programs (ADR 0114).
struct HostReachTests {
    @Test func aHelperOfBeforeSaysNothingOfIt() throws {
        let before = try JSONDecoder().decode(HostStatus.self, from: Data(#"{"phase":"running","version":"1.6.1"}"#.utf8))
        #expect(before.phase == .running && before.reachesHome == nil && before.homeProblem == nil)
    }

    @Test func whatThePersonChoseIsKept() throws {
        var status = HostStatus()
        (status.reachesHome, status.homeProblem) = (true, "No")
        let read = try JSONDecoder().decode(HostStatus.self, from: JSONEncoder().encode(status))
        #expect(read.reachesHome == true && read.homeProblem == "No")
    }
}

/// What a server on this Mac may use of it, and may be given later.
struct HostSizeTests {
    private let now = HostSize(cpus: 4, memoryGB: 8, diskGB: 100)
    private func refusal(_ cpus: Int, _ memory: Int, _ disk: Int) -> String? {
        HostSize(cpus: cpus, memoryGB: memory, diskGB: disk).refusal(from: now, cores: 10, memory: 32)
    }

    @Test func whatTheMacHasMayBeGiven() {
        #expect(refusal(10, 28, 500) == nil)
        #expect(refusal(1, 2, 100) == nil)
        #expect(refusal(11, 8, 100) == "This Mac has 10 cores")
        #expect(refusal(4, 32, 100) == "This Mac has 32 GB of memory")
        #expect(refusal(4, 1, 100) != nil)
        #expect(refusal(4, 8, 50) == "The disk cannot be made smaller")
    }

    @Test func theChoicesHoldWhatItHas() {
        #expect(MacShare.memories(10, of: 32) == [2, 4, 6, 8, 10, 12, 16, 24])
        #expect(MacShare.disks(100, from: 100) == [100, 200, 500, 1000, 2000])
        #expect(MacShare.disks(100, from: nil) == [50, 100, 200, 500, 1000, 2000])
    }

    @Test func anOlderHelpersStateIsRead() throws {
        let old = Data(#"{"phase":"running","cpus":4,"memoryGB":8,"diskGB":100,"mode":"installation","installed":true}"#.utf8)
        let status = try JSONDecoder().decode(HostStatus.self, from: old)
        #expect(status.size == now)
        #expect(status.sizeProblem == nil)
    }
}
