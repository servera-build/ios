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
    /// Only worth doing: it is in the list of the whole installation, not among what the service needs.
    var idea: Bool?
    /// A deleted service whose return mends it.
    var deleted: Gone?

    struct Gone: Decodable, Sendable, Hashable {
        let id: UUID
        let name: String
    }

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
            let statusDetail: String?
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

extension APIClient {
    /// The project's environments as they are now, previews included.
    func projDetail(_ projectID: UUID) async throws -> ProjDetail {
        try await get("/projects/\(projectID.uuidString)")
    }

    func projCanvas(_ context: ProjectContext) async throws -> ProjCanvas {
        try await get("/projects/\(context.project.id.uuidString)/canvas", query: context.query)
    }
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
        "deploy.pageCheck": "Check pages before going live",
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
        // On when it is not set (ADR 0105).
        if path == "deploy.pageCheck" { return value == .bool(false) ? "off" : "on" }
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

/// A deployment's state as a word and a tone.
func projDeploymentStatus(_ status: String) -> (label: String, tone: ProjTone, busy: Bool) {
    let word = Words.deployment(status)
    let tone: ProjTone = switch word.tone {
    case .success: .success
    case .warning: .warning
    case .danger: .danger
    case .change: .info
    case .neutral: .neutral
    }
    return (word.label, tone, word.busy)
}
