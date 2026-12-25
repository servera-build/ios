import Foundation

/// The networks this Mac is on, for the wall around its apps (ADR 0114). Most have private addresses, which the
/// wall names anyway. A VPN may give out any others, and what is there is no more for a visitor than the rest.
enum OwnNetworks {
    struct Interface: Equatable {
        var address: UInt32, mask: UInt32
    }

    /// Private, shared (Tailscale) and link-local addresses.
    static let known = ["10.0.0.0/8", "100.64.0.0/10", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16"]
    private static let loopback = "127.0.0.0/8"
    /// Some VPN programs answer every name on the Mac with an address from here: without them the VM would be
    /// without internet. Only the Mac's own address among them is kept from it.
    private static let standIns = "198.18.0.0/15"

    /// What is beyond the known ones, none inside another, as nftables wants a set.
    static func beyond(_ interfaces: [Interface]) -> [String] {
        let covered = (known + [loopback]).compactMap(Range.init)
        let names = Range(standIns)!
        var found: [Range] = []
        for i in interfaces where i.address != 0 {
            let own = Range(first: i.address, bits: 32)
            let bits = i.mask.nonzeroBitCount
            // A mask of a few bits is a way to the internet, and not a network the Mac is on.
            let net = bits >= 8 && i.mask.leadingZeroBitCount == 0 ? Range(first: i.address & i.mask, bits: bits) : own
            found.append(net.touches(names) || covered.contains { net.holds($0) } ? own : net)
        }
        found = found.filter { net in !covered.contains { $0.holds(net) } }
        let widest = Set(found).sorted { ($0.bits, $0.first) < ($1.bits, $1.first) }
        var kept: [Range] = []
        for net in widest where !kept.contains(where: { $0.holds(net) }) { kept.append(net) }
        return kept.sorted { $0.first < $1.first }.map(\.text)
    }

    static func now() -> [String] { beyond(interfaces()) }

    private static func interfaces() -> [Interface] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).compactMap { entry in
            guard let i = entry?.pointee, i.ifa_flags & UInt32(IFF_UP) != 0, let address = ipv4(i.ifa_addr, needsFamily: true) else { return nil }
            return Interface(address: address, mask: ipv4(i.ifa_netmask, needsFamily: false) ?? .max)
        }
    }

    /// The kernel leaves the family out of some masks.
    private static func ipv4(_ at: UnsafeMutablePointer<sockaddr>?, needsFamily: Bool) -> UInt32? {
        guard let at, !needsFamily || at.pointee.sa_family == UInt8(AF_INET), at.pointee.sa_len >= 8 else { return nil }
        return at.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
    }

    private struct Range: Hashable {
        var first: UInt32, bits: Int

        init(first: UInt32, bits: Int) { (self.first, self.bits) = (first, bits) }

        init?(_ text: String) {
            let parts = text.split(separator: "/")
            guard parts.count == 2, let bits = Int(parts[1]) else { return nil }
            let numbers = parts[0].split(separator: ".").compactMap { UInt32($0) }
            guard numbers.count == 4 else { return nil }
            self.init(first: numbers.reduce(0) { $0 << 8 | $1 }, bits: bits)
        }

        private var mask: UInt32 { bits == 0 ? 0 : .max << UInt32(32 - bits) }
        func holds(_ other: Range) -> Bool { other.bits >= bits && other.first & mask == first }
        func touches(_ other: Range) -> Bool { holds(other) || other.holds(self) }

        var text: String {
            let ip = [24, 16, 8, 0].map { String(first >> $0 & 255) }.joined(separator: ".")
            return bits == 32 ? ip : "\(ip)/\(bits)"
        }
    }
}
