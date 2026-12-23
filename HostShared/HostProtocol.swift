import Foundation

/// What the Mac app and Servera Host say to each other over XPC (ADR 0088): JSON in `Data`, so both
/// sides decode the same Codable types and NSSecureCoding never sees anything but data and strings.
enum HostLink {
    /// The helper's Mach service, registered by its launch agent; also its bundle identifier, which
    /// names its container. The DebugHost configuration (project.yml) has an app, a helper and a VM of
    /// its own, to work on them beside the server an installed Servera runs on the same Mac.
    #if SERVERA_DEBUG_HOST
    static let machService = "build.servera.vmd"
    #else
    static let machService = "build.servera.vm"
    #endif
    /// The launch agent's plist, in the app's Contents/Library/LaunchAgents.
    static let agentPlist = machService + ".plist"
    /// The app that may talk to the helper: Servera for Mac, signed by Servera's team.
    #if SERVERA_DEBUG_HOST
    static let client = "build.servera.macd"
    #else
    static let client = "build.servera.mac"
    #endif
    static let clientRequirement = "identifier \"\(client)\" and anchor apple generic and certificate leaf[subject.OU] = \"PDC2FEBG96\""
}

@objc protocol HostProtocol {
    /// The current `HostStatus`, as JSON.
    func status(reply: @escaping (Data) -> Void)
    /// Starts making this Mac a server with a `HostSetup` (JSON); replies at once with an error, or
    /// nil when the work has begun. Its progress shows in `status`.
    func setUp(_ setup: Data, reply: @escaping (String?) -> Void)
    /// Starts installing a whole Servera on this Mac with a `HostInstall` (JSON, ADR 0099), or goes on
    /// where a failed try stopped. Replies like `setUp`.
    func install(_ setup: Data, reply: @escaping (String?) -> Void)
    /// The token the owner account is made with, or why there is none (token, error). It is in no
    /// status, log or file of the helper.
    func setupToken(reply: @escaping (String?, String?) -> Void)
    /// The installation's `.env`, for the app's recovery copy: without its secret key the
    /// installation's backups cannot be read (contents, error).
    func recoveryFile(reply: @escaping (Data?, String?) -> Void)
    /// Stops and deletes the VM with the whole installation in it. `remove` refuses to.
    func removeInstallation(reply: @escaping (String?) -> Void)
    /// The same for a VM that was in the middle of a move and does not say what became of it, which
    /// `removeInstallation` refuses with `HostAsk.unread`. Only after the person was told.
    func removeUnread(reply: @escaping (String?) -> Void)
    /// Looks at once, not within the minute, whether the VM still holds the installation and whether that is
    /// on its way to another server (ADR 0115). `status` then says so; replies with why it is not known.
    func look(reply: @escaping (String?) -> Void)
    /// Starts or stops the VM of a Mac that is set up.
    func setRunning(_ running: Bool, reply: @escaping (String?) -> Void)
    /// Changes what the VM may use of the Mac (a `HostSize`, JSON). One that runs starts again for it.
    func resize(_ size: Data, reply: @escaping (String?) -> Void)
    /// Whether the Mac is kept from sleeping while it serves.
    func setKeepAwake(_ on: Bool, reply: @escaping (String?) -> Void)
    /// Whether what runs in the VM may reach this Mac's own programs and its network. Replies when it holds.
    func setReachesHome(_ on: Bool, reply: @escaping (String?) -> Void)
    /// Stops and deletes the VM and forgets the setup. The app removes the server from the installation.
    func remove(reply: @escaping (String?) -> Void)
}

/// What the VM may use of the Mac. The disk is taken as it fills, and only grows.
struct HostSize: Codable, Sendable, Equatable {
    var cpus: Int
    var memoryGB: Int
    var diskGB: Int

    /// Why a VM of the size `now` cannot get this one, on a Mac of `cores` and `memory`.
    func refusal(from now: HostSize, cores: Int, memory: Int) -> String? {
        if cpus < 1 || cpus > max(2, cores) { return "This Mac has \(cores) cores" }
        if memoryGB < 2 || (memoryGB >= memory && memoryGB > now.memoryGB) { return "This Mac has \(memory) GB of memory" }
        if diskGB < now.diskGB { return "The disk cannot be made smaller" }
        return nil
    }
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

/// What the app asks for when the person clicks Use This Mac on the first screen (ADR 0099).
struct HostInstall: Codable, Sendable {
    var nodeName: String
    var cpus: Int
    var memoryGB: Int
    var diskGB: Int
    var keepAwake: Bool
    /// Development builds only: an installer, its images and a names service on this Mac.
    var dev: Dev?

    struct Dev: Codable, Sendable {
        var installer: String
        var images: String
        var version: String
        var names: String
    }
}

struct HostStatus: Codable, Sendable, Equatable {
    enum Mode: String, Codable, Sendable {
        /// A server of an installation elsewhere (ADR 0088), also of one that was made here and has moved
        /// (`passesOn`, ADR 0115).
        case node
        /// A whole installation (ADR 0099): its control plane and data are in the VM.
        case installation
    }

    /// How far installing has come; each is done before the next begins.
    enum Step: String, Codable, Sendable, CaseIterable {
        case download, start, install, ready
    }

    enum Phase: String, Codable, Sendable {
        /// Not a server.
        case none
        /// Creating the VM; the first time, downloading Ubuntu.
        case creating
        case starting
        /// Running the installation's join command in the VM.
        case joining
        /// Installing a whole Servera in the VM.
        case installing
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
    /// Why the last change of its size was not made; it runs as before.
    var sizeProblem: String?
    /// The person lets what runs in the VM reach this Mac's own programs and its network (ADR 0114); nil
    /// from a helper of before, whose VM reaches them.
    var reachesHome: Bool?
    /// Why it still can, though it should not.
    var homeProblem: String?
    var mode: Mode = .node
    /// Servera is on its way from this Mac to another server: until it is there, the VM is not stopped,
    /// changed or removed, and the Mac does not sleep by itself (ADR 0115).
    var moving: Bool?
    /// A move was seen, and the VM has not said since how it ended.
    var unsettled: Bool?
    /// What the VM holds is an old copy of an installation that runs elsewhere (`VMLook.retired`).
    var isCopy: Bool?
    /// A whole installation: the step under way or failed, when it began, and how much of Linux is
    /// downloaded (0…1, when known).
    var step: Step?
    var stepBegan: Date?
    var progress: Double?
    /// Whether the installation was made: a failure after that is starting, not installing.
    var installed: Bool = false
    /// The ports on this Mac's loopback the dashboard and the apps are at. They stay the same unless
    /// another program took one while the VM was off: the app reads them here, always.
    var panelPort: Int?
    var appsPort: Int?
    /// The helper's own version, so the app can tell an old helper.
    var version: String = ""

    init() {}

    /// What the VM may use, once it is made.
    var size: HostSize? {
        guard let cpus, let memoryGB, let diskGB else { return nil }
        return HostSize(cpus: cpus, memoryGB: memoryGB, diskGB: diskGB)
    }

    /// The installation elsewhere this Mac is a server of, as people name it: also one that has taken
    /// this Mac off its list meanwhile, which the helper is not told.
    var elsewhere: String? {
        guard mode == .node, phase != .none, phase != .removing else { return nil }
        return installationURL.flatMap { URL(string: $0)?.host() } ?? "another Servera"
    }

    /// Every field may be missing: the app and a helper of another version (one still running while
    /// the app updates) read each other's, and the helper its older saved state.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A phase this version does not know is a VM it must not take for none: making a server
        // starts by clearing away what is left of an earlier one.
        if c.contains(.phase) { phase = (try? c.decode(Phase.self, forKey: .phase)) ?? .failed }
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        log = try c.decodeIfPresent([String].self, forKey: .log) ?? []
        installationURL = try c.decodeIfPresent(String.self, forKey: .installationURL)
        nodeID = try c.decodeIfPresent(UUID.self, forKey: .nodeID)
        nodeName = try c.decodeIfPresent(String.self, forKey: .nodeName)
        cpus = try c.decodeIfPresent(Int.self, forKey: .cpus)
        memoryGB = try c.decodeIfPresent(Int.self, forKey: .memoryGB)
        diskGB = try c.decodeIfPresent(Int.self, forKey: .diskGB)
        keepAwake = try c.decodeIfPresent(Bool.self, forKey: .keepAwake) ?? true
        joined = try c.decodeIfPresent(Bool.self, forKey: .joined) ?? false
        sizeProblem = try c.decodeIfPresent(String.self, forKey: .sizeProblem)
        reachesHome = try c.decodeIfPresent(Bool.self, forKey: .reachesHome)
        homeProblem = try c.decodeIfPresent(String.self, forKey: .homeProblem)
        mode = (try? c.decodeIfPresent(Mode.self, forKey: .mode)) ?? .node
        moving = try c.decodeIfPresent(Bool.self, forKey: .moving)
        unsettled = try c.decodeIfPresent(Bool.self, forKey: .unsettled)
        isCopy = try c.decodeIfPresent(Bool.self, forKey: .isCopy)
        step = try? c.decodeIfPresent(Step.self, forKey: .step)
        stepBegan = try c.decodeIfPresent(Date.self, forKey: .stepBegan)
        progress = try c.decodeIfPresent(Double.self, forKey: .progress)
        installed = try c.decodeIfPresent(Bool.self, forKey: .installed) ?? false
        panelPort = try c.decodeIfPresent(Int.self, forKey: .panelPort)
        appsPort = try c.decodeIfPresent(Int.self, forKey: .appsPort)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
    }
}
