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
