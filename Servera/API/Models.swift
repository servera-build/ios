import Foundation

// The parts of Servera's API types the app shows, named as the OpenAPI document names them.

struct PairRequest: Encodable, Sendable {
    let code: String
    let name: String
    let model: String
}

struct PairResponse: Decodable, Sendable {
    let token: String
    let deviceId: UUID
    let installationId: UUID
    let version: String
}

struct Me: Decodable, Sendable {
    struct User: Decodable, Sendable {
        let name: String
        let email: String
    }
    let user: User
    /// How it is open to everyone; "none" while it is not.
    var door: String?
}

extension Installation {
    /// It answers on this Mac only (ADR 0099): another device would not find it.
    var isPrivate: Bool { local != nil }
}

struct EnvironmentSummary: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let services: Int
    let running: Int
    let failing: Int
    let deploying: Int
    /// A pull request's, which comes and goes with it.
    var preview: Bool?
}

struct ProjectSummary: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let workspaceId: UUID?
    let name: String
    let description: String?
    /// The address of the project's logo on its installation (/api/v1/projects/…/logo?v=…).
    let logo: String?
    var favorite: Bool?
    let updatedAt: Date?
    let createdAt: Date?
    let services: Int
    let running: Int
    let failing: Int
    let deploying: Int
    let environments: [EnvironmentSummary]?
    let preview: [ServicePreview]?
    /// Which service uses which, in the environment the project opens with.
    let connections: [Connection]?

    /// The services its card draws: those of the environment it opens with, as its map has them.
    var drawn: [ServicePreview] { (preview ?? []).filter { $0.elsewhere != true } }

    /// When something last happened in the project: its newest deployment, or its own last change.
    var lastActivity: Date {
        let deployed = (preview ?? []).compactMap(\.at).max() ?? .distantPast
        return max(deployed, updatedAt ?? .distantPast)
    }
}

/// A service as a project card shows it: what it is and its latest deployment's state.
struct ServicePreview: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let kind: String
    let template: String
    let icon: String
    let sourceType: String
    let repo: String?
    var image: String?
    let status: String?
    let at: Date?
    let canvasX: Double?
    let canvasY: Double?
    /// It keeps a volume, which hangs under its card.
    let volume: Bool?
    let state: ServiceState?
    /// Its volumes in every environment.
    var volumes: [Volume]?
    /// It is not in the environment the project opens with.
    var elsewhere: Bool?

    struct Volume: Decodable, Sendable, Identifiable, Hashable {
        let id: UUID
        let name: String
        let environmentId: UUID?
    }
}

/// A service as the server says it is (ADR 0101): no screen works this out for itself.
struct ServiceState: Decodable, Sendable, Hashable {
    /// none, online, scheduled, idle, asleep, down, stopped or unknown.
    let `is`: String
    /// What a newer deployment is doing, if one is on its way.
    var doing: String?
    var lastFailed: Bool?
    /// Beside `lastFailed`: it did not fail by itself, it was held back (ADR 0105).
    var lastHeld: Bool?

    /// In one word: what a newer deployment is doing, else what the service is.
    var word: Word { doing.map(Words.deployment) ?? Words.service(self.is) }
    /// Beside the word, when the newest deployment failed and an older one still serves.
    var note: Word? { lastFailed == true && doing == nil ? lastHeld == true ? Words.lastHeld : Words.lastFailed : nil }
    /// Visitors, or whoever uses it, get an answer.
    var serves: Bool { ["online", "scheduled", "idle", "asleep"].contains(self.is) }
}

struct Canvas: Decodable, Sendable {
    let services: [CanvasService]
    let connections: [Connection]?
}

/// A service's use of another, from the canvas answer: `from` reads a variable `to` provides.
struct Connection: Decodable, Sendable, Hashable {
    let from: UUID
    let to: UUID
    /// The variables that lead there. An older installation does not name them.
    var keys: [String]?
}

/// The first account of an app made from a template, while its variables still hold it.
struct FirstSignIn: Decodable, Sendable, Hashable {
    let passwordVariable: String
    var path: String?
    var user: String?
    var userVariable: String?
}

struct CanvasService: Decodable, Sendable, Identifiable {
    let service: Service
    let config: ServiceConfig?
    private(set) var deployment: Deployment?
    /// A newer deployment on its way, while one runs.
    private(set) var next: Deployment?
    let domains: [DomainSummary]?
    let volumes: [VolumeSummary]?
    let replicas: [Replica]?
    let cpuPercent: Double?
    let memoryMB: Double?
    let idle: Bool?
    let asleep: Bool?
    /// What waits for a deploy: settings or variables edited since the live deployment.
    private(set) var settingsChanged: Bool?
    private(set) var variablesChanged: Bool?
    private(set) var changes: Int?
    /// The newest deployment failed with just what waits: as it is, it would fail again.
    private(set) var justFailed: Bool?
    /// What works but needs a person (a domain not pointing here, a reference that resolves to nothing).
    let attention: [ProjAttention]?
    /// Who to sign in as the first time, where the template made an account.
    var signIn: FirstSignIn?
    /// The deployment that failed while an older one still serves.
    let failed: Deployment?
    private var state: ServiceState?
    var id: UUID { service.id }

    /// How it is. An installation from before the server said so (1.12) leaves it to its deployments.
    var condition: ServiceState {
        if let state { return state }
        if let next { return ServiceState(is: deployment?.status == .active ? "online" : "none", doing: next.phase) }
        guard let deployment else { return ServiceState(is: "none") }
        if deployment.inProgress { return ServiceState(is: "none", doing: deployment.phase) }
        switch deployment.status {
        case .active:
            if asleep == true { return ServiceState(is: "asleep") }
            if idle == true { return ServiceState(is: "idle") }
            return ServiceState(is: (config?.deploy?.cronSchedule ?? "").isEmpty ? "online" : "scheduled")
        case .failed, .crashed: return ServiceState(is: "down")
        case .removed: return ServiceState(is: "stopped")
        default: return ServiceState(is: "none")
        }
    }

    /// What changed since its deployment and waits for the next one (lib/pending.ts).
    var pending: Int {
        guard let deployment, deployment.status != .removed, service.kind != "bucket" else { return 0 }
        let settings = settingsChanged == true, variables = variablesChanged == true
        return settings || variables ? max(changes ?? 0, (settings ? 1 : 0) + (variables ? 1 : 0)) : 0
    }

    /// With a deployment that just started, as the server will tell of it: at work, and what was changed
    /// goes along. The one that runs stays its deployment until the new one is live.
    func with(started d: Deployment) -> CanvasService {
        var item = self
        if let deployment, deployment.status != .removed { item.next = d } else { item.deployment = d }
        item.state?.doing = d.phase
        // An older one deployed again takes only some of the changes; which, the server says. One that is put back takes all of them away.
        if d.trigger != "redeploy" { (item.settingsChanged, item.variablesChanged, item.changes, item.justFailed) = (false, false, 0, false) }
        return item
    }
}

/// The one list of what needs a person (GET /needs, ADR 0101).
struct NeedsList: Decodable, Sendable, Equatable {
    struct Need: Decodable, Sendable, Identifiable, Equatable {
        struct Action: Decodable, Sendable, Equatable {
            let label: String
            /// The same place in the dashboard.
            let url: String
            /// The page of an extension it leads to, where the place is one (ADR 0129).
            var extensionId: UUID?
            var page: String?

            /// Where the app goes for it.
            var leads: Place? {
                guard let extensionId else { return URL(string: url).flatMap(Place.init(address:)) }
                return Place(extensionID: extensionId, page: page)
            }
        }
        let id: String
        /// broken, waiting or idea.
        let rank: String
        let title: String
        let detail: String?
        let `where`: String?
        let since: Date?
        /// What happened at one moment, when; `atAbout`: not known to the second.
        var at: Date?
        var atAbout: Bool?
        let projectId: UUID?
        let action: Action
        let snoozable: Bool

        /// The sentence, and for one event its time: "14 tables disappeared from postgres at 14:02".
        var says: String { at.map { "\(title) \(Format.at($0, about: atAbout == true))" } ?? title }
    }
    struct Fact: Decodable, Sendable, Identifiable, Equatable {
        let id: String
        let text: String
        let fresh: Bool
        let at: Date?
    }
    /// fine, needs or unknown.
    let state: String
    let count: Int
    let rows: [Need]
    let facts: [Fact]
    let checkedAt: Date?

    /// What the bar says of it.
    var word: Word { Words.needs(state, count: count, broken: rows.contains { $0.rank == "broken" }) }

    /// Tables that disappeared.
    var lost: [Need] { rows.filter { $0.id.hasPrefix("tables:") } }

    /// The panes of Settings where an update can be taken. Put aside in the list (Not Now), it is not marked either.
    var updates: Set<SettingsPane> {
        func has(_ kinds: String...) -> Bool { rows.contains { row in kinds.contains { row.id.hasPrefix($0 + ":") } } }
        return Set([has("update", "upgrade-failed") ? .updates : nil, has("extension-update") ? .extensions : nil].compactMap(\.self))
    }
}

extension NeedsList {
    private enum Keys: CodingKey { case state, count, rows, facts, checkedAt }

    /// One row it cannot read is left out: the trouble in the others is still said.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(state: try c.decode(String.self, forKey: .state), count: try c.decode(Int.self, forKey: .count),
                  rows: try c.decode(Each<Need>.self, forKey: .rows).items, facts: c.each(.facts), checkedAt: c.maybe(.checkedAt))
    }
}

extension NeedsList.Need.Action {
    private enum Keys: CodingKey { case label, url, place, extensionId, page }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(label: try c.decode(String.self, forKey: .label), url: try c.decode(String.self, forKey: .url))
        guard c.maybe(.place) == "extension" else { return }
        (extensionId, page) = (c.maybe(.extensionId), c.maybe(.page))
    }
}

extension NeedsList.Need {
    private enum Keys: String, CodingKey { case id, rank, title, detail, `where`, since, at, atAbout, projectId, action, snoozable }

    /// A project it cannot read only leaves the row without one: a list of trouble is never lost for it.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(id: try c.decode(String.self, forKey: .id), rank: try c.decode(String.self, forKey: .rank),
                  title: try c.decode(String.self, forKey: .title), detail: try c.decodeIfPresent(String.self, forKey: .detail),
                  where: try c.decodeIfPresent(String.self, forKey: .where), since: try c.decodeIfPresent(Date.self, forKey: .since),
                  at: try? c.decodeIfPresent(Date.self, forKey: .at), atAbout: try? c.decodeIfPresent(Bool.self, forKey: .atAbout),
                  projectId: try? c.decodeIfPresent(UUID.self, forKey: .projectId), action: try c.decode(Action.self, forKey: .action),
                  snoozable: try c.decode(Bool.self, forKey: .snoozable))
    }
}

struct Service: Decodable, Sendable, Hashable {
    let id: UUID
    let name: String
    let slug: String?
    let kind: String
    let template: String?
    let icon: String?
    /// The database this one follows as a standby, when it is one.
    let standbyOf: UUID?
    /// The database a backup of which this one was made from, beside it.
    var restoredFrom: UUID?
    /// The moment its data is still being brought back to: until that is over it holds nothing yet.
    var restoringTo: Date?
    /// What it can do as a database; only databases have it.
    let database: DatabaseAbilities?
    let canvasX: Double?
    let canvasY: Double?

    /// Servera notices when tables of this database disappear (MariaDB's engine is mysql too).
    var losesTables: Bool { database?.engine == "postgres" || database?.engine == "mysql" }
}

struct DatabaseAbilities: Decodable, Sendable, Hashable {
    /// What it speaks: postgres, mysql (MariaDB too), redis (Valkey too) or mongo.
    let engine: String
    let importFromUrl: Bool?
    let pointInTimeRecovery: Bool?
    /// Whether a backup can be put back in place. An installation from before it said so can, but for Redis.
    let restore: Bool?
}

struct ServiceConfig: Decodable, Sendable {
    struct Source: Decodable, Sendable {
        let type: String?
        let repo: String?
        let image: String?
        let branch: String?
        let runtime: String?
        /// "worker" for a function that keeps running, asked or not.
        var mode: String?
        /// A push deploys it.
        var autoDeploy: Bool?
    }
    struct Deploy: Decodable, Sendable {
        struct Resources: Decodable, Sendable {
            let memoryMB: Double?
            let cpus: Double?
        }
        let cronSchedule: String?
        let resources: Resources?
        let startCommand: String?
        /// Set when a function scales with its requests (serverless): its instances come and go.
        let scale: JSONValue?
    }
    struct Bucket: Decodable, Sendable {
        /// Whether pages in a browser may use it.
        var cors: Bool?
    }
    struct Build: Decodable, Sendable {
        /// It is built on a build server (ADR 0120).
        let buildServer: Bool?
    }
    struct Networking: Decodable, Sendable {
        let port: Int?
        let aliases: [String]?
    }
    /// How it is backed up: everything left out is as Servera does it by itself.
    struct Backup: Decodable, Sendable, Equatable {
        /// Cron, in UTC; without one it is not backed up by itself.
        var schedule: String?
        var retentionDays: Int?
        /// A volume: its service pauses while it is copied.
        var pause: Bool?
        /// Postgres: false turns point-in-time recovery off.
        var pitr: Bool?
        var pitrDays: Int?
        /// How often a restore is tested; below zero, never.
        var drillIntervalDays: Int?
    }
    struct Database: Decodable, Sendable {
        /// Extensions that need more than the database itself to load.
        let extensions: [String]?
    }
    let source: Source?
    let build: Build?
    let deploy: Deploy?
    let networking: Networking?
    var bucket: Bucket?
    let backup: Backup?
    let database: Database?
}

struct DomainSummary: Decodable, Sendable, Identifiable {
    struct DNS: Decodable, Sendable {
        let state: String?
        /// Where the name points when it is not here ("elsewhere").
        let provider: String?
    }
    let id: UUID?
    let hostname: String
    /// generated or custom.
    let kind: String?
    let dns: DNS?
    /// Its name on the computer a private installation runs on (ADR 0099), until it is published.
    let localHostname: String?
    /// The port its requests go to, where it has one of its own.
    var targetPort: Int?
    var identity: String { hostname }
    var openable: Bool { !hostname.hasPrefix("*.") }
    /// The name it opens under now.
    var shown: String { localHostname ?? hostname }
    func url(_ installation: Installation) -> URL? { installation.url(hostname, localHostname: localHostname) }
    func address(_ installation: Installation) -> String { installation.address(hostname, localHostname: localHostname) }
    /// Whether requests to it reach the service: its DNS points here, or it is a local address.
    var serves: Bool { ["live", "local", "proxied"].contains(dns?.state ?? "") }
}

extension [DomainSummary] {
    /// In the order to show them, as the dashboard does: custom domains that work, then generated
    /// ones that work, then custom domains still waiting for their DNS, then the rest; the order
    /// they were added otherwise.
    var ordered: [DomainSummary] {
        func rank(_ d: DomainSummary) -> Int { (d.kind == "custom" ? 0 : 1) + (d.serves ? 0 : 2) }
        return enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// The service's address on its card and in its panel: the first in show order that is not a wildcard.
    var primary: DomainSummary? { ordered.first(where: \.openable) }
}

/// A service's volume as the canvas has it: shown in a strip under its card, opened in its own sheet.
struct VolumeSummary: Decodable, Sendable {
    let id: UUID?
    let name: String?
    let mountPath: String?
    let nodeId: UUID?
    let usedBytes: Int64?
    let createdAt: Date?

    /// The whole volume, for its sheet, once the canvas gave all of it.
    var volume: SvcVolume? {
        guard let id, let name, let mountPath, let createdAt else { return nil }
        return SvcVolume(id: id, name: name, mountPath: mountPath, nodeId: nodeId, usedBytes: usedBytes, createdAt: createdAt)
    }
}

struct Replica: Decodable, Sendable {
    let name: String?
    let state: String?
    let restarts: Int?
    let oomKilled: Bool?
    let node: String?
    // What the Mac's Replicas section shows (OverviewTab.tsx). The start time stays text, so a
    // format the date parser does not know cannot fail the canvas.
    let detail: String?
    let cpuPercent: Double?
    let memoryBytes: Double?
    let startedAt: String?
}

struct Deployment: Decodable, Sendable, Hashable, Identifiable {
    struct Source: Decodable, Sendable, Hashable {
        let repo: String?
        let branch: String?
        let commit: String?
        let message: String?
        let authorName: String?
        let authorLogin: String?
        let image: String?
        /// The exact image it runs, and the files it was made of when they came from a computer.
        let digest: String?
        let upload: String?
        /// The older deployment this one puts back.
        var putBack: UUID?
        /// The release: line of its Procfile, which runs before it starts.
        var release: String?
    }
    let id: UUID
    let status: DeploymentStatus
    let statusDetail: String?
    let trigger: String?
    /// Who asked for it; nobody did when a push or Servera itself began it.
    var triggeredBy: UUID?
    let source: Source?
    let image: String?
    let nodeId: UUID?
    /// The server of each replica, by index, when they are spread (ADR 0031); else `nodeId`.
    let replicaNodes: [UUID]?
    let changeMessage: String?
    /// What it changed against the one before it; not for the first one, and not from older installations.
    var changes: DeploymentChanges?
    /// What was seen when its pages were opened beside those of the version before; not where nothing was compared.
    let check: DeploymentCheck?
    /// The configuration it was deployed with: the deployment sheet's Configuration.
    let config: JSONValue?
    let createdAt: Date
    let updatedAt: Date?
    let buildStartedAt: Date?
    let buildFinishedAt: Date?
    let startedAt: Date?
    let finishedAt: Date?
    let liveAt: Date?

    var inProgress: Bool { [.waiting, .moving, .queued, .building, .deploying].contains(status) }

    /// What it deployed, as its title: the commit's first line, the commit, or the image.
    var title: String {
        if let line = source?.message?.split(separator: "\n").first, !line.isEmpty { return String(line) }
        if let sha = shortSHA { return "Commit \(sha)" }
        return source?.image ?? image ?? source?.repo ?? "Deployment"
    }

    var shortSHA: String? { source?.commit.map { String($0.prefix(7)) } }
}

struct DeploymentChanges: Decodable, Sendable, Hashable {
    struct Setting: Decodable, Sendable, Hashable {
        let path: String
        let to: JSONValue?
    }
    struct Variable: Decodable, Sendable, Hashable {
        let key: String
        /// added, changed or removed.
        let change: String
    }
    /// Another commit, upload, function code or build of the image.
    let code: Bool
    let settings: [Setting]
    /// Only for those who may read variables.
    let variables: [Variable]?
}

/// The first visit to a version, before it goes live (ADR 0105).
struct DeploymentCheck: Decodable, Sendable, Hashable {
    struct Page: Decodable, Sendable, Hashable {
        let path: String
        var broken: Bool?
        /// What the app printed while the page was opened.
        var lines: [String]?
    }
    /// A secret that everybody can read; the source code is ".git".
    struct Leak: Decodable, Sendable, Hashable {
        let name, path: String
        /// The version before shows it too.
        var before: Bool?
    }
    var pages: [Page]?
    var leaks: [Leak]?
}

enum DeploymentStatus: String, Decodable, Sendable {
    case waiting, moving, queued, building, deploying, active, failed, crashed, removed, cancelled, skipped
    case unknown

    init(from decoder: Decoder) throws {
        self = DeploymentStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// A line a function printed, for its test and its requests.
struct PrintedLine: Decodable, Sendable, Equatable, Identifiable {
    let id: Int64
    let message: String
    let level: String?
    let replica: String
}

struct PrintedPage: Decodable, Sendable {
    private let entries: [PrintedLine]?
    /// Where to read on from.
    let newest: String?
    let hasMore: Bool?
    var lines: [PrintedLine] { entries ?? [] }
}
