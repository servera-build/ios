import SwiftUI

// The servers as the API gives them to the installation's administrator (GET /nodes and the
// node's own calls), and how the dashboard words their state (features/nodes/node.ts).

/// A server with its capacity and workload (ClusterNode).
struct NodeInfo: Decodable, Sendable, Identifiable, Equatable {
    struct Capacity: Decodable, Sendable, Equatable {
        let os: String?
        let arch: String?
        let cpus: Int?
        let cpuPercent: Double?
        let memoryBytes: Double?
        let memoryUsed: Double?
        let diskBytes: Double?
        let diskFree: Double?
        let docker: String?
        let load1: Double?
        let storage: NodeStorage?
    }
    let id: UUID
    let name: String
    let status: String
    let address: String?
    let version: String?
    let capacity: Capacity?
    let lastSeenAt: Date?
    let createdAt: Date?
    let meshIndex: Int?
    let meshEndpoint: String?
    let schedulable: Bool
    let online: Bool
    let services: Int?
    let volumes: Int?
    let controlPlane: Bool?
    /// False for a server behind a router (ADR 0085).
    var `public`: Bool? = nil
    /// The installation runs through a Cloudflare Tunnel (ADR 0086).
    var tunnel: Bool? = nil

    /// The address a server is reached at from outside: its own, else the mesh endpoint's host.
    /// Behind a router (ADR 0085), or the whole installation behind a Cloudflare Tunnel (ADR 0086):
    /// no address of its own reaches it from outside.
    var behindRouter: Bool { `public` == false }

    var publicAddress: String {
        if behindRouter || tunnel == true { return "" }
        if let address, !address.isEmpty { return address }
        return meshEndpoint?.replacing(/:\d+$/, with: "") ?? ""
    }

    var meshAddress: String { meshIndex.map { "10.127.0.\($0)" } ?? "" }

    /// Where the server is, in a list: its public address, else how it is reached (node.ts's whereText).
    var whereText: String {
        tunnel == true ? "Cloudflare Tunnel" : behindRouter ? "Behind a router" : publicAddress.homeNonEmpty ?? meshAddress
    }

    /// CPU, memory and disk in use, in percent, and the disk's bytes in use.
    var usage: (cpu: Double?, memory: Double?, disk: Double?, diskUsed: Double?) {
        let c = capacity
        let diskUsed = c?.diskBytes.flatMap { total in c?.diskFree.map { total - $0 } }
        let memory = c?.memoryUsed.flatMap { used in c?.memoryBytes.flatMap { $0 > 0 ? used / $0 * 100 : nil } }
        let disk = diskUsed.flatMap { used in c?.diskBytes.flatMap { $0 > 0 ? used / $0 * 100 : nil } }
        return (c?.cpuPercent, memory, disk, diskUsed)
    }

    var state: NodeState { NodeState(self) }
}

/// RAID arrays and each disk's SMART result, as the agent last read them.
struct NodeStorage: Decodable, Sendable, Equatable {
    struct Array: Decodable, Sendable, Equatable {
        let name: String
        let level: String
        let devices: Int
        let active: Int
        let sync: String?
    }
    struct Disk: Decodable, Sendable, Equatable {
        let device: String
        let model: String?
        let passed: Bool
        let problem: String?
        let wearPercent: Int?
    }
    let arrays: [Array]?
    let disks: [Disk]?
    let smartCheckedAt: Date?

    /// The disks in a few words: problems first, otherwise what is healthy. Nil without data.
    var summary: (text: String, problem: Bool)? {
        let arrays = arrays ?? []
        let disks = disks ?? []
        let degraded = arrays.filter { $0.active < $0.devices }
        let failing = disks.filter { !$0.passed || !($0.problem ?? "").isEmpty }
        if !degraded.isEmpty || !failing.isEmpty {
            let parts = degraded.map { "\($0.name) degraded (\($0.active) of \($0.devices) disks\($0.sync.map { ", \($0)" } ?? ""))" }
                + failing.map { "\($0.device): \(($0.problem ?? "").isEmpty ? "failing" : $0.problem!)" }
            return (parts.joined(separator: " · "), true)
        }
        var parts: [String] = []
        if let raid = arrays.first(where: { $0.level.hasPrefix("raid") && $0.level != "raid0" }) {
            parts.append("\(NodeStorage.levelName(raid.level)) healthy")
        }
        if !disks.isEmpty {
            let wear = disks.map { $0.wearPercent ?? 0 }.max() ?? 0
            parts.append("\(disks.count) \(disks.count == 1 ? "disk" : "disks") OK\(wear > 0 ? ", \(wear)% worn" : "")")
        }
        return parts.isEmpty ? nil : (parts.joined(separator: " · "), false)
    }

    /// "raid1" as "RAID 1".
    static func levelName(_ level: String) -> String { level.uppercased().replacing("RAID", with: "RAID ") }
}

/// Where a server stands, in words, with the tone of its dot.
struct NodeState: Equatable {
    enum ID: Int { case offline, pending, disk, cordoned, online }
    let id: ID
    let label: String
    let tone: Color
    var detail: String?

    init(_ n: NodeInfo) {
        if n.status == "pending" {
            self.init(id: .pending, label: "Waiting to join", tone: Theme.fgSubtle, detail: "Run its join command on the machine.")
        } else if !n.online {
            self.init(id: .offline, label: "Offline", tone: Theme.danger,
                      detail: n.lastSeenAt.map { "Last seen \(relativeTime($0))" } ?? "Never connected")
        } else if let disks = n.capacity?.storage?.summary, disks.problem {
            self.init(id: .disk, label: "Disk problem", tone: Theme.warning, detail: disks.text)
        } else if !n.schedulable {
            self.init(id: .cordoned, label: "Not taking new services", tone: Theme.warning)
        } else {
            self.init(id: .online, label: "Online", tone: Theme.success)
        }
    }

    init(id: ID, label: String, tone: Color, detail: String? = nil) {
        self.id = id
        self.label = label
        self.tone = tone
        self.detail = detail
    }
}

/// GET /nodes/{id}/services: what runs on a server and what it keeps.
struct NodeContents: Decodable, Sendable {
    struct Service: Decodable, Sendable, Identifiable {
        let serviceId: UUID
        let serviceName: String
        let serviceKind: String
        let serviceTemplate: String?
        let serviceIcon: String?
        let sourceType: String?
        let repo: String?
        let projectId: UUID
        let projectName: String
        let environmentId: UUID
        let environmentName: String
        let containers: Int
        let healthy: Int
        let state: String
        let cpuPercent: Double
        let memoryBytes: Double
        let restarts: Int
        var id: String { "\(serviceId)-\(environmentId)" }
    }
    struct Volume: Decodable, Sendable, Identifiable {
        let id: UUID
        let name: String
        let mountPath: String
        let usedBytes: Double
        let projectId: UUID
        let projectName: String
        let serviceId: UUID?
        let serviceName: String?
        let environmentId: UUID
        let environmentName: String
    }
    struct Other: Decodable, Sendable { let name: String }
    let reported: Bool
    let services: [Service]
    let volumes: [Volume]
    let others: [Other]
}

/// GET /nodes/{id}/metrics: CPU, memory and disk over a time.
struct NodeMetrics: Decodable, Sendable {
    struct Point: Decodable, Sendable {
        let ts: Date
        let cpuPercent: Double
        let memoryBytes: Double
        let memoryTotal: Double
        let diskTotal: Double?
        let diskFree: Double?
    }
    let points: [Point]
}

/// A new server's (or a new token's) join command, shown once.
struct NodeJoin: Decodable, Sendable, Identifiable {
    struct Ref: Decodable, Sendable { let id: UUID; let name: String }
    let joinCommand: String
    let node: Ref
    var id: UUID { node.id }
}

/// POST /nodes/{id}/drain: what moved, and what stays with its volumes.
struct NodeDrainResult: Decodable, Sendable {
    let moved: [String]
    let needsVolumeMove: [String]
}

/// A server pushed on a navigation stack.
struct NodeRoute: Hashable { let id: UUID }

/// "42%", or a dash without a figure.
func nodePercent(_ p: Double?) -> String { p.map { "\(Int($0.rounded()))%" } ?? "—" }
