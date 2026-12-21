import Foundation

// What the project's own screens read from the API, named as the OpenAPI document names it. The
// app's shared models carry only what the canvas shows; these carry what the bar, Logs,
// Observability and Settings need besides.

/// GET /projects/{id}: the project and its environments, previews included.
struct ProjDetail: Decodable, Sendable {
    let project: ProjProject
    let environments: [ProjEnvironment]
}

struct ProjProject: Decodable, Sendable, Hashable {
    let id: UUID
    let workspaceId: UUID
    let name: String
    let slug: String
    let description: String
    let githubBuildLogs: Bool
    let logo: String?
}

struct ProjEnvironment: Decodable, Sendable, Identifiable, Hashable {
    struct Preview: Decodable, Sendable, Hashable {
        let repo: String
        let number: Int
        let title: String
        let url: String
        let headRef: String
    }
    let id: UUID
    let name: String
    let slug: String
    let createdAt: Date
    let preview: Preview?

    /// How a picker names it: a pull request's preview by its number and title.
    var label: String { preview.map { "#\($0.number) \($0.title)" } ?? name }
}

/// The parts of the canvas the bar reads: each service with its deployment and what needs a person.
struct ProjCanvas: Decodable, Sendable {
    struct Item: Decodable, Sendable, Identifiable {
        struct Service: Decodable, Sendable {
            let id: UUID
            let name: String
            let kind: String
            let template: String?
            let icon: String?
            let canvasX: Double?
            let canvasY: Double?
        }
        struct Source: Decodable, Sendable {
            let type: String?
            let repo: String?
            let image: String?
        }
        struct Config: Decodable, Sendable { let source: Source? }
        struct Deployment: Decodable, Sendable {
            let id: UUID
            let status: String
            let trigger: String?
            let createdAt: Date
            let changeSetId: UUID?
        }
        struct Domain: Decodable, Sendable {
            struct DNS: Decodable, Sendable {
                let state: String?
                let provider: String?
            }
            let id: UUID
            let hostname: String
            let kind: String?
            let dns: DNS?
        }
        struct Volume: Decodable, Sendable { let id: UUID }
        let service: Service
        let config: Config?
        let deployment: Deployment?
        let domains: [Domain]?
        let volumes: [Volume]?
        let attention: [ProjAttention]?
        let asleep: Bool?
        let idle: Bool?
        var id: UUID { service.id }

        var icon: ServiceIcon {
            ServiceIcon(kind: service.kind, template: service.template, icon: service.icon, sourceType: config?.source?.type,
                        repo: config?.source?.repo, image: config?.source?.image, size: 24)
        }
    }
    let services: [Item]
}

/// Something in a service that works but needs a person (experience.md, "Attention").
struct ProjAttention: Decodable, Sendable, Hashable {
    let kind: String
    let title: String
    let detail: String?
    let tab: String
    let section: String?

    /// Where it is fixed, in words: the button that takes you there.
    var place: String {
        if tab == "variables" { return "Variables" }
        if section == "networking" { return "Domains" }
        if section == "source" { return "Source" }
        return "Settings"
    }
}

/// GET /projects/{id}/change-sets: changes deployed together (ADR 0056).
struct ProjChangeSets: Decodable, Sendable {
    struct ChangeSet: Decodable, Sendable, Identifiable {
        struct Deploy: Decodable, Sendable {
            let id: UUID
            let serviceId: UUID
            let status: String
        }
        struct Service: Decodable, Sendable {
            struct Setting: Decodable, Sendable {
                let path: String
                let from: JSONValue?
                let to: JSONValue?
            }
            struct Variable: Decodable, Sendable {
                let key: String
                let change: String
            }
            let serviceId: UUID
            let name: String
            let settings: [Setting]
            let variables: [Variable]
            let shared: [Variable]
        }
        let id: UUID
        let message: String
        let author: String?
        let createdAt: Date
        let summary: [Service]
        let deployments: [Deploy]
    }
    let changeSets: [ChangeSet]
}

/// GET /projects/{id}/environments/compare: what differs between two environments (ADR 0057).
struct ProjComparison: Decodable, Sendable {
    struct Setting: Decodable, Sendable, Hashable {
        let path: String
        let from: JSONValue?
        let to: JSONValue?
        let suggested: Bool
    }
    struct Variable: Decodable, Sendable, Hashable {
        let key: String
        let change: String
        let sealed: Bool?
        let suggested: Bool
    }
    struct Service: Decodable, Sendable {
        let serviceId: UUID
        let name: String
        let settings: [Setting]
        let variables: [Variable]
    }
    let services: [Service]
    let shared: [Variable]
}

/// A database the installation offers (GET /templates).
struct ProjTemplate: Decodable, Sendable, Identifiable {
    let key: String
    let name: String
    let description: String
    let icon: String
    let license: String
    let versions: [String]?
    var id: String { key }
}

/// A template of several services (GET /stacks).
struct ProjStack: Decodable, Sendable, Identifiable {
    struct Service: Decodable, Sendable {
        let name: String
        let image: String?
        let database: String?
    }
    let key: String
    let name: String
    let description: String
    let icon: String
    let category: String
    let services: [Service]
    var id: String { key }
}

/// A runtime a function runs on, with its starters (GET /functions/runtimes, ADR 0067).
struct ProjRuntime: Decodable, Sendable, Identifiable {
    struct Starter: Decodable, Sendable, Hashable {
        let key: String
        let name: String
    }
    let key: String
    let name: String
    let version: String
    let starters: [Starter]
    var id: String { key }
}

/// A repository of the Git accounts the workspace may use (GET /git/repos).
struct ProjRepo: Decodable, Sendable, Identifiable {
    let fullName: String
    let `private`: Bool
    let defaultBranch: String
    let cloneUrl: String
    let pushedAt: Date
    let provider: String
    let connection: String?

    /// What it becomes in a service's source: GitHub's owner/name, or the address elsewhere.
    var source: String { provider != "github" && !cloneUrl.isEmpty ? cloneUrl : fullName }
    var id: String { source }
}

struct ProjBranches: Decodable, Sendable {
    let defaultBranch: String
    let branches: [String]
}

/// A service the API created (POST /projects/{id}/services, /stacks/{key}).
struct ProjCreated: Decodable, Sendable {
    let id: UUID
    let name: String
    let kind: String
}

/// POST /projects/{id}/services.
struct ProjCreateService: Encodable, Sendable {
    struct Source: Encodable, Sendable {
        var type: String
        var repo: String?
        var branch: String?
        var rootDir: String?
        var image: String?
        var runtime: String?
        var autoDeploy: Bool
    }
    var name: String?
    var template: String?
    var version: String?
    var source: Source?
    var starter: String?
    var canvasX: Double?
    var canvasY: Double?
}

/// A variable of the environment, shared with every service (GET /projects/{id}/shared-variables).
struct ProjVariable: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let key: String
    let value: String
    let sealed: Bool?
}

/// PATCH /projects/{id}/shared-variables.
struct ProjVariablesPatch: Encodable, Sendable {
    var set: [String: String]?
    var remove: [String]?
    var seal: [String]?
}

/// An API token of the signed-in person (GET /tokens).
struct ProjToken: Decodable, Sendable, Identifiable {
    let id: UUID
    let name: String
    let prefix: String
    let role: String?
    let projects: [UUID]?
    let lastUsedAt: Date?
    let expiresAt: Date?
}

/// GET /projects/{id}/webhooks.
struct ProjWebhooks: Decodable, Sendable {
    let webhooks: [ProjWebhook]
    let catalog: [ProjEventInfo]
}

struct ProjWebhook: Decodable, Sendable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let url: String
    let headerNames: [String]
    let environmentIds: [UUID]
    let events: [String]
    let enabled: Bool
    let lastError: String
    let lastDeliveryAt: Date?
    let format: String
}

struct ProjEventInfo: Decodable, Sendable, Hashable {
    let type: String
    let group: String
    let label: String
    let severity: String
    let description: String
}

struct ProjDelivery: Decodable, Sendable, Identifiable {
    let id: UUID
    let event: String
    let statusCode: Int
    let error: String
    let durationMs: Int
    let createdAt: Date
}

/// GET /projects/{id}/previews (ADR 0041).
struct ProjPreviews: Decodable, Sendable {
    struct Settings: Codable, Sendable, Equatable {
        var enabled: Bool
        var baseEnvironmentId: UUID?
        var limit: Int?
        var sleepMinutes: Int?
    }
    struct PullRequest: Decodable, Sendable, Identifiable {
        let id: UUID
        let number: Int
        let title: String
        let url: String
        let author: String
        let headRef: String
        let headSha: String
        let baseRef: String
        let state: String
        let updatedAt: Date
        let environmentId: UUID?
    }
    struct App: Decodable, Sendable, Identifiable {
        let id: UUID
        let name: String
        let source: String
    }
    struct GitHub: Decodable, Sendable {
        let app: Bool
        let webhooks: Bool
        let token: Bool
    }
    struct Base: Decodable, Sendable {
        let id: UUID
        let name: String
    }
    let settings: Settings
    let previews: [PullRequest]
    let repos: [String]
    let apps: [App]
    let github: GitHub
    let unread: [String]?
    let base: Base?
}

/// GET /github: whether a GitHub App is set up, and where it is installed.
struct ProjGitHubStatus: Decodable, Sendable {
    struct Installation: Decodable, Sendable { let account: String }
    let configured: Bool
    let staticToken: Bool?
    let installUrl: String?
    let installations: [Installation]?
}

/// GET /projects/{id}/migration: the move from Railway kept with an imported project (ADR 0025).
struct ProjMigration: Decodable, Sendable {
    struct Env: Decodable, Sendable {
        struct Service: Decodable, Sendable {
            let serviceId: UUID
            let name: String
            let kind: String
            let engine: String?
        }
        struct Copy: Decodable, Sendable {
            struct Count: Decodable, Sendable {
                let name: String
                let source: Int
                let target: Int
            }
            let serviceId: UUID
            let state: String
            let error: String?
            let finishedAt: Date?
            let counts: [Count]?
        }
        let environmentId: UUID
        let name: String
        let services: [Service]
        let copies: [Copy]
        let cutover: ProjCutover?
    }
    let railwayProjectId: String
    let railwayProjectName: String
    let hasToken: Bool
    let environments: [Env]
    let finishedAt: Date?
}

struct ProjCutover: Decodable, Sendable {
    struct Step: Decodable, Sendable {
        let id: String
        let title: String
        let state: String
        let detail: String?
    }
    struct Domain: Decodable, Sendable {
        let domainId: UUID
        let mode: String
        let switched: Bool
    }
    let state: String
    let pause: Bool
    let error: String?
    let finishedAt: Date?
    let steps: [Step]
    let domains: [Domain]
    let stopped: [String]
}

/// GET /projects/{id}/migration/cutover: what switching an environment will do.
struct ProjCutoverPlan: Decodable, Sendable {
    struct Domain: Decodable, Sendable, Identifiable {
        struct Record: Decodable, Sendable, Hashable {
            let type: String
            let name: String
            let value: String
        }
        struct Plan: Decodable, Sendable {
            struct Change: Decodable, Sendable {
                struct Rec: Decodable, Sendable {
                    let type: String
                    let content: String
                    let proxied: Bool
                }
                let action: String
                let before: Rec?
                let after: Rec?
            }
            let hash: String
            let changes: [Change]?
        }
        let domainId: UUID
        let hostname: String
        let service: String
        let state: String
        let mode: String
        let proxy: Bool
        let provider: String?
        let note: String?
        let records: [Record]?
        let plan: Plan?
        var id: UUID { domainId }
    }
    let hasToken: Bool
    let apps: [String]
    let databases: [String]
    let domains: [Domain]
    let blocker: String?
}

extension APIClient {
    /// The project's environments as they are now, previews included.
    func projDetail(_ projectID: UUID) async throws -> ProjDetail {
        try await get("/projects/\(projectID.uuidString)")
    }

    func projCanvas(_ context: ProjectContext) async throws -> ProjCanvas {
        try await get("/projects/\(context.project.id.uuidString)/canvas", query: context.query)
    }
}

/// When something happened, as the dashboard says it (lib/format.ts relativeTime): "just now",
/// "5 minutes ago", a date past a month.
func projRelative(_ date: Date?, now: Date = .now) -> String {
    guard let date else { return "—" }
    let diff = date.timeIntervalSince(now)
    if abs(diff) < 10 { return "just now" }
    if abs(diff) >= 86400 * 30 { return date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB"))) }
    let f = RelativeDateTimeFormatter()
    f.locale = Locale(identifier: "en_GB")
    f.unitsStyle = .full
    f.dateTimeStyle = .numeric
    return f.localizedString(fromTimeInterval: diff)
}

/// "1 item", "3 items".
func projPlural(_ n: Int, _ word: String, _ plural: String? = nil) -> String {
    "\(n) \(n == 1 ? word : plural ?? word + "s")"
}

/// A setting's name and its values in words (lib/changes.ts), for change sets and Sync.
enum ProjSetting {
    private static let labels = [
        "source.type": "Source", "source.repo": "Repository", "source.branch": "Branch", "source.rootDir": "Root directory",
        "source.watchPaths": "Watch paths", "source.autoDeploy": "Deploy on push", "source.waitForCI": "Wait for CI",
        "source.image": "Image", "build.builder": "Builder", "build.dockerfilePath": "Dockerfile path",
        "build.buildCommand": "Build command", "build.staticDir": "Static directory", "build.spaFallback": "Single-page app fallback",
        "deploy.startCommand": "Start command", "deploy.preDeployCommand": "Pre-deploy command",
        "deploy.healthcheckPath": "Healthcheck path", "deploy.healthcheckTimeout": "Healthcheck timeout",
        "deploy.healthcheckCommand": "Healthcheck command", "deploy.liveness": "Keep checking",
        "deploy.restartPolicy": "Restart policy", "deploy.maxRestarts": "Maximum restarts", "deploy.replicas": "Replicas",
        "deploy.cronSchedule": "Cron schedule", "deploy.resources.cpus": "CPU limit", "deploy.resources.memoryMB": "Memory limit",
        "deploy.drainSeconds": "Draining", "deploy.overlapSeconds": "Overlap", "networking.port": "Port",
        "networking.aliases": "Private names",
    ]
    private static let units = [
        "deploy.healthcheckTimeout": "s", "deploy.drainSeconds": "s", "deploy.overlapSeconds": "s",
        "deploy.resources.memoryMB": " MB", "deploy.resources.cpus": " vCPU",
    ]
    private static let switches: Set<String> = ["source.autoDeploy", "source.waitForCI", "build.spaFallback", "deploy.liveness"]

    static func label(_ path: String) -> String { labels[path] ?? path }

    /// A value in words; nil when it is not set.
    static func value(_ path: String, _ value: JSONValue?) -> String? {
        if switches.contains(path) { return value == .bool(true) ? "on" : "off" }
        switch value ?? .null {
        case .null: return nil
        case .string(let s): return s.isEmpty ? nil : s
        case .bool(let b): return b ? "on" : "off"
        case .number(let n):
            let text = n == n.rounded() ? String(Int(n)) : String(n)
            return text + (units[path] ?? "")
        case .array(let a): return a.map { $0.string ?? "\($0)" }.joined(separator: ", ")
        case .object:
            let data = (try? JSONEncoder().encode(value)) ?? Data()
            return String(decoding: data, as: UTF8.self)
        }
    }
}

/// A deployment's state as a word and a tone (lib/status.ts deploymentStatusInfo).
func projDeploymentStatus(_ status: String) -> (label: String, tone: ProjTone, busy: Bool) {
    switch status {
    case "active": ("Running", .success, false)
    case "waiting": ("Waiting", .info, true)
    case "moving": ("Moving", .info, true)
    case "queued": ("Queued", .warning, true)
    case "building": ("Building", .warning, true)
    case "deploying": ("Deploying", .warning, true)
    case "failed": ("Failed", .danger, false)
    case "crashed": ("Crashed", .danger, false)
    case "removed": ("Removed", .neutral, false)
    case "cancelled": ("Cancelled", .neutral, false)
    case "skipped": ("Skipped", .neutral, false)
    default: (status, .neutral, false)
    }
}
