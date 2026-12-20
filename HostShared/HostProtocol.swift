import Foundation

/// What the Mac app and Servera Host say to each other over XPC (ADR 0088): JSON in `Data`, so both
/// sides decode the same Codable types and NSSecureCoding never sees anything but data and strings.
enum HostLink {
    /// The helper's Mach service, registered by its launch agent.
    static let machService = "build.servera.vm"
    /// The launch agent's plist, in the app's Contents/Library/LaunchAgents.
    static let agentPlist = "build.servera.vm.plist"
    /// The app that may talk to the helper: Servera for Mac, signed by Servera's team.
    static let clientRequirement = #"identifier "build.servera.mac" and anchor apple generic and certificate leaf[subject.OU] = "PDC2FEBG96""#
}

@objc protocol HostProtocol {
    /// The current `HostStatus`, as JSON.
    func status(reply: @escaping (Data) -> Void)
    /// Starts making this Mac a server with a `HostSetup` (JSON); replies at once with an error, or
    /// nil when the work has begun. Its progress shows in `status`.
    func setUp(_ setup: Data, reply: @escaping (String?) -> Void)
    /// Starts or stops the VM of a Mac that is set up.
    func setRunning(_ running: Bool, reply: @escaping (String?) -> Void)
    /// Whether the Mac is kept from sleeping while it serves.
    func setKeepAwake(_ on: Bool, reply: @escaping (String?) -> Void)
    /// Stops and deletes the VM and forgets the setup. The app removes the server from the installation.
    func remove(reply: @escaping (String?) -> Void)
}

/// What the app asks for when the person clicks Use This Mac as a Server.
struct HostSetup: Codable, Sendable {
    var installationURL: String
    var nodeID: UUID
    var nodeName: String
    /// The installation's join command for a server behind a router (`--no-public-address`).
    var joinCommand: String
    var cpus: Int
    var memoryGB: Int
    var diskGB: Int
    var keepAwake: Bool
}

struct HostStatus: Codable, Sendable, Equatable {
    enum Phase: String, Codable, Sendable {
        /// Not a server.
        case none
        /// Creating the VM; the first time, downloading Ubuntu.
        case creating
        case starting
        /// Running the installation's join command in the VM.
        case joining
        case running
        case stopping
        case stopped
        case removing
        /// The last step failed; `detail` says why, and setting up again resumes.
        case failed
    }

    var phase: Phase = .none
    /// One line on what is happening or what went wrong.
    var detail: String = ""
    /// The last lines of what the current step printed.
    var log: [String] = []
    /// The setup, once made (no join command: it holds a one-time token).
    var installationURL: String?
    var nodeID: UUID?
    var nodeName: String?
    var cpus: Int?
    var memoryGB: Int?
    var diskGB: Int?
    var keepAwake: Bool = true
    /// Whether it has joined the installation: a failure after that is starting, not setting up.
    var joined: Bool = false
    /// The helper's own version, so the app can tell an old helper.
    var version: String = ""

    init(phase: Phase = .none, detail: String = "", log: [String] = [], installationURL: String? = nil, nodeID: UUID? = nil,
         nodeName: String? = nil, cpus: Int? = nil, memoryGB: Int? = nil, diskGB: Int? = nil, keepAwake: Bool = true,
         joined: Bool = false, version: String = "") {
        (self.phase, self.detail, self.log, self.installationURL, self.nodeID, self.nodeName) = (phase, detail, log, installationURL, nodeID, nodeName)
        (self.cpus, self.memoryGB, self.diskGB, self.keepAwake, self.joined, self.version) = (cpus, memoryGB, diskGB, keepAwake, joined, version)
    }

    /// Every field may be missing: the app and a helper of another version (one still running while
    /// the app updates) read each other's, and the helper its older saved state.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(phase: (try? c.decodeIfPresent(Phase.self, forKey: .phase)) ?? .none,
                  detail: try c.decodeIfPresent(String.self, forKey: .detail) ?? "",
                  log: try c.decodeIfPresent([String].self, forKey: .log) ?? [],
                  installationURL: try c.decodeIfPresent(String.self, forKey: .installationURL),
                  nodeID: try c.decodeIfPresent(UUID.self, forKey: .nodeID),
                  nodeName: try c.decodeIfPresent(String.self, forKey: .nodeName),
                  cpus: try c.decodeIfPresent(Int.self, forKey: .cpus),
                  memoryGB: try c.decodeIfPresent(Int.self, forKey: .memoryGB),
                  diskGB: try c.decodeIfPresent(Int.self, forKey: .diskGB),
                  keepAwake: try c.decodeIfPresent(Bool.self, forKey: .keepAwake) ?? true,
                  joined: try c.decodeIfPresent(Bool.self, forKey: .joined) ?? false,
                  version: try c.decodeIfPresent(String.self, forKey: .version) ?? "")
    }
}
