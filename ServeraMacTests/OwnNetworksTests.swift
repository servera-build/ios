import Testing
@testable import Servera

/// The networks the wall around this Mac's apps names beside the private ones.
struct OwnNetworksTests {
    private func on(_ address: String, _ bits: Int) -> OwnNetworks.Interface {
        .init(address: address.split(separator: ".").reduce(0) { $0 << 8 | UInt32($1)! }, mask: bits == 0 ? 0 : .max << UInt32(32 - bits))
    }

    @Test func leavesOutWhatTheWallNamesAnyway() {
        #expect(OwnNetworks.beyond([on("127.0.0.1", 8), on("192.168.1.52", 24), on("10.8.0.2", 24), on("100.101.4.5", 32), on("169.254.7.7", 16)]) == [])
    }

    @Test func namesTheNetworkOfAVPNWithOtherAddresses() {
        #expect(OwnNetworks.beyond([on("192.168.1.52", 24), on("26.12.13.14", 8)]) == ["26.0.0.0/8"])
        #expect(OwnNetworks.beyond([on("25.1.2.3", 32)]) == ["25.1.2.3"])
        #expect(OwnNetworks.beyond([on("84.1.2.3", 24)]) == ["84.1.2.0/24"])
    }

    /// nftables refuses a set in which one range lies inside another.
    @Test func keepsNoneInsideAnother() {
        #expect(OwnNetworks.beyond([on("26.12.13.14", 32), on("26.9.9.9", 8), on("26.12.13.1", 24), on("84.1.2.3", 24), on("84.1.2.3", 24)]) == ["26.0.0.0/8", "84.1.2.0/24"])
        #expect(OwnNetworks.beyond([on("172.8.0.1", 8)]) == ["172.8.0.1"])
    }

    /// Their VPN answers names with these: closed, the VM would have no internet.
    @Test func leavesTheStandInsOpen() {
        #expect(OwnNetworks.beyond([on("198.18.0.1", 16)]) == ["198.18.0.1"])
    }

    @Test func aWayToTheInternetIsNoNetwork() {
        #expect(OwnNetworks.beyond([on("84.1.2.3", 1), on("85.1.2.3", 0)]) == ["84.1.2.3", "85.1.2.3"])
    }

    /// This Mac's own: whatever they are, nothing private and nothing twice.
    @Test func readsThoseOfThisMac() {
        let now = OwnNetworks.now()
        #expect(Set(now).count == now.count)
        #expect(!now.contains { $0.hasPrefix("127.") || $0.hasPrefix("192.168.") || $0.hasPrefix("10.") })
    }
}
