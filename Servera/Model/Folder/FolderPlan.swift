import Foundation

/// What a folder would become, as the server plans it (ADR 0106). Nothing is made until it is applied.
struct PlannedFolder: Decodable, Sendable, Identifiable {
    struct Database: Decodable, Sendable { let kind: String; let serviceId: UUID; let name: String }

    /// The apps are in this project already: a new version of them.
    struct Update: Decodable, Sendable {
        let project, environment: String
        /// The services by the names of the plan's apps.
        let services: [String: UUID]
        /// The variables nobody has answered yet.
        let ask: [String]
        let address: String?
    }

    let id: UUID
    let plan: FolderPlan
    let update: Update?
    /// The databases of the project it is added to.
    let databases: [Database]
    /// Whether what answers requests gets an address.
    let address: Bool

    enum CodingKeys: CodingKey { case id, plan, update, databases, address }
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        plan = try c.decode(FolderPlan.self, forKey: .plan)
        update = try c.decodeIfPresent(Update.self, forKey: .update)
        databases = try c.decodeIfPresent([Database].self, forKey: .databases) ?? []
        address = try c.decodeIfPresent(Bool.self, forKey: .address) ?? true
    }
}

struct FolderPlan: Decodable, Sendable {
    struct App: Decodable, Sendable { let name, dir: String; let answers: Bool; let askStart: Bool? }
    /// `elsewhere`: the folder's .env already names one on another server.
    struct Database: Decodable, Sendable { let kind, name: String; let elsewhere: Bool? }
    struct Left: Decodable, Sendable { let path: String?; let why: String }

    struct Variable: Decodable, Sendable, Equatable {
        let name: String
        /// The apps that read it.
        let apps: [String]
        /// Where its value comes from: "person" is the only one that is asked for.
        let from: String
        /// The database it is of, or the one a secret was written with.
        var of: String?
        /// The folder's .env has a value for it, which stayed on this device.
        var own: Bool?
        /// The app starts without it.
        var optional: Bool?
        var secret: Bool?
        /// What the folder says about it.
        var hint: String?
        var value: String?
    }

    let kind, name, summary: String
    let apps: [App]
    let databases: [Database]
    let variables: [Variable]
    let notes: [String]
    let left: [Left]
    /// Why nothing can be made of it.
    let problem: String?

    enum CodingKeys: CodingKey { case kind, name, summary, apps, databases, variables, notes, left, problem }
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        apps = try c.decodeIfPresent([App].self, forKey: .apps) ?? []
        databases = try c.decodeIfPresent([Database].self, forKey: .databases) ?? []
        variables = try c.decodeIfPresent([Variable].self, forKey: .variables) ?? []
        notes = try c.decodeIfPresent([String].self, forKey: .notes) ?? []
        left = try c.decodeIfPresent([Left].self, forKey: .left) ?? []
        problem = try c.decodeIfPresent(String.self, forKey: .problem)
    }
}

/// What was made of a folder.
struct AppliedFolder: Decodable, Sendable {
    struct Project: Decodable, Sendable { let id: UUID; let name: String }
    struct Environment: Decodable, Sendable { let id: UUID }
    struct Service: Decodable, Sendable { let id: UUID; let kind: String }
    struct Started: Decodable, Sendable { let id, serviceId: UUID }
    let project: Project
    let environment: Environment
    let services: [Service]
    let deployments: [Started]
    /// Services that were there got a new version.
    let updated: Bool
}

/// Where a folder goes: into a project's environment, or into a new project of a workspace.
struct FolderPlace: Equatable, Sendable {
    var project: UUID?
    var environment: UUID?
    var workspace: UUID?
}

extension APIClient {
    /// Whether this installation plans folders; nil when it did not say.
    func plansFolders() async -> Bool? { await knows("/plans") }

    /// Whether something can be sent to an address: an installation from before it knows no such address, and a
    /// newer one says that it is not asked this way.
    func knows(_ path: String) async -> Bool? {
        do {
            let _: Data = try await get(path)
            return true
        } catch let error as APIError {
            switch error.status {
            case 405: return true
            case 404: return false
            default: return nil
            }
        } catch { return nil }
    }

    /// Sends a packed folder; `sent` hears how much of it is there, from 0 to 1.
    func plan(_ folder: PackedFolder, for place: FolderPlace, sent: @escaping @Sendable (Double) -> Void) async throws -> PlannedFolder {
        var query = ["name": folder.name]
        query["project"] = place.project?.uuidString.lowercased()
        if place.project != nil { query["environment"] = place.environment?.uuidString.lowercased() }
        query["workspace"] = place.workspace?.uuidString.lowercased()
        return try await upload("/plans", query: query, file: folder.file, type: folder.type, sent: sent)
    }

    /// Makes everything the plan says, or nothing.
    func apply(_ plan: UUID, _ answers: FolderAnswers, to place: FolderPlace) async throws -> AppliedFolder {
        struct Body: Encodable, Sendable {
            let answers, databases, start: [String: String]
            let without: [String]
            let update: Bool
            let projectId, environmentId, workspaceId: UUID?
        }
        // A new version goes where the one before it is.
        let to = answers.update ? FolderPlace() : place.project == nil ? FolderPlace(workspace: place.workspace) : FolderPlace(project: place.project, environment: place.environment)
        return try await post("/plans/\(plan.uuidString.lowercased())/apply",
                              body: Body(answers: answers.values, databases: answers.databases, start: answers.start, without: answers.without, update: answers.update,
                                         projectId: to.project, environmentId: to.environment, workspaceId: to.workspace))
    }
}
