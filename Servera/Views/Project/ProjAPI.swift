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

/// Something in a service that works but needs a person (experience.md, "Attention").
struct ProjAttention: Decodable, Sendable, Hashable {
    let kind: String
    let title: String
    let detail: String?
    let tab: String
    let section: String?
    /// The row of that section it is about.
    var target: String?
    /// Only worth doing: it is in the list of the whole installation, not among what the service needs.
    var idea: Bool?
    /// Harm is done already, though the service runs: its tables are gone, or everybody can read a secret.
    var broken: Bool?
    /// A deleted service whose return mends it.
    var deleted: Gone?
    /// The ports it listens on, where nothing answers on the one it is asked at.
    var ports: [Int]?

    struct Gone: Decodable, Sendable, Hashable {
        let id: UUID
        let name: String
    }

    /// Where it is fixed, in words: the button that takes you there.
    var place: String {
        if tab == "variables" { return "Variables" }
        if kind == "port" { return "Port" }
        if kind == "secret" { return "Deployment" }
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
