import Foundation

/// Where a dropped folder goes: a new project in a workspace, or a project's environment.
struct DropTarget: Sendable, Equatable {
    var projectID: UUID?
    var environmentID: UUID?
    var projectName: String?
    var workspaceID: UUID?

    var isNewProject: Bool { projectID == nil }
}

/// Carries out a confirmed plan (ADR 0083): the project, the services, each one's pack and upload.
/// What is created stays when a later step fails, and Retry carries on from that step.
@MainActor
@Observable
final class DropRun {
    enum State: Equatable { case idle, running, failed, done }

    struct Line: Identifiable, Equatable {
        enum Phase: Equatable { case waiting, working, done, failed }
        let id: String
        var title: String
        var phase: Phase = .waiting
        var detail: String?
        /// 0...1 while bytes move.
        var progress: Double?
    }

    private(set) var state: State = .idle
    private(set) var lines: [Line] = []
    private(set) var failure: String?
    /// Where it all went, once it did.
    private(set) var projectID: UUID?
    private(set) var environmentID: UUID?

    private let client: APIClient
    private let tree: any DropTree
    private let plan: DropPlan
    private let target: DropTarget
    private let projectName: String
    /// The variables each service gets, by service id: its .env's, the values asked for, and the
    /// references to the databases added.
    private let variables: [String: [DropPlan.Variable]]
    /// The databases to add first, and the Compose file's values.
    private let databases: [DropPlan.Database]
    private let composeValues: [String: String]
    private var databasesMade: Set<String> = []
    /// Built from this repository instead of the files on the Mac: its source.repo and branch.
    private let repo: (source: String, name: String, branch: String?)?
    private var deployed: Set<String> = []
    /// Created so far, by plan service id: a retry does not make them twice.
    private var created: [String: UUID] = [:]
    private var begun: [UUID: UUID] = [:]
    private var uploaded: Set<String> = []
    private var composeDone = false

    init(client: APIClient, tree: any DropTree, plan: DropPlan, target: DropTarget, projectName: String,
         variables: [String: [DropPlan.Variable]], databases: [DropPlan.Database] = [], composeValues: [String: String] = [:],
         repo: (source: String, name: String, branch: String?)? = nil) {
        self.repo = repo
        self.databases = databases
        self.composeValues = composeValues
        self.client = client
        self.tree = tree
        self.plan = plan
        self.target = target
        self.projectName = projectName
        self.variables = variables
        projectID = target.projectID
        environmentID = target.environmentID
        var lines: [Line] = []
        if target.isNewProject { lines.append(Line(id: "project", title: "Create \(projectName)")) }
        if plan.kind == .compose { lines.append(Line(id: "compose", title: "Import the Compose file")) }
        for d in databases { lines.append(Line(id: "db:\(d.template)", title: "Create \(d.name)")) }
        for s in plan.services {
            if plan.kind != .compose { lines.append(Line(id: "create:\(s.id)", title: "Create \(s.name)")) }
            if let repo {
                lines.append(Line(id: "deploy:\(s.id)", title: "Deploy \(s.name) from \(repo.name)"))
            } else {
                lines.append(Line(id: "upload:\(s.id)", title: "Upload \(s.name)", detail: DropFormat.bytes(s.bytes)))
            }
        }
        self.lines = lines
    }

    /// How far a service or a database ("db:postgres") is, over all that is done for it; before its
    /// first step the project it goes into is being made.
    func phase(of id: String) -> Line.Phase {
        let own = lines.filter { $0.id == id || $0.id.hasSuffix(":\(id)") }
        if own.contains(where: { $0.phase == .failed }) { return .failed }
        if own.allSatisfy({ $0.phase == .done }) { return .done }
        return own.contains { $0.phase != .waiting } || state == .running && lines.first { $0.phase != .done }?.id == "project" ? .working : .waiting
    }

    /// How much of a service's files is there.
    func progress(of id: String) -> Double? { lines.first { $0.id == "upload:\(id)" && $0.phase == .working }?.progress }

    /// The one service it made, and the deployment that has begun for it.
    var single: (service: UUID, deployment: UUID?)? {
        guard plan.kind != .compose, databases.isEmpty, created.count == 1, let service = created.values.first else { return nil }
        return (service, begun[service])
    }

    func start() {
        guard state != .running else { return }
        state = .running
        failure = nil
        Task { await run() }
    }

    private func run() async {
        do {
            if projectID == nil { try await step("project") { try await self.createProject() } }
            guard let projectID, let environmentID else { throw DropRunError("The project has no environment to deploy to.") }
            if plan.kind == .compose, !composeDone {
                try await step("compose") { try await self.importCompose(projectID, environmentID) }
                composeDone = true
            }
            // Databases first: the apps' variables refer to them.
            for d in databases where !databasesMade.contains(d.template) {
                try await step("db:\(d.template)") { try await self.createDatabase(d, projectID) }
                databasesMade.insert(d.template)
            }
            for s in plan.services {
                if plan.kind != .compose, created[s.id] == nil {
                    try await step("create:\(s.id)") { try await self.createService(s, projectID, environmentID) }
                }
                if repo != nil {
                    if !deployed.contains(s.id) {
                        try await step("deploy:\(s.id)") { try await self.deployFromRepo(s, environmentID) }
                        deployed.insert(s.id)
                    }
                } else if !uploaded.contains(s.id) {
                    try await step("upload:\(s.id)") { try await self.upload(s, environmentID) }
                    uploaded.insert(s.id)
                }
            }
            state = .done
        } catch {
            failure = error.localizedDescription
            state = .failed
        }
    }

    private func step(_ id: String, _ work: () async throws -> Void) async throws {
        set(id) { $0.phase = .working }
        do {
            try await work()
            set(id) { $0.phase = .done; $0.progress = nil }
        } catch {
            set(id) { $0.phase = .failed; $0.progress = nil; $0.detail = error.localizedDescription }
            throw error
        }
    }

    private func set(_ id: String, _ change: (inout Line) -> Void) {
        guard let i = lines.firstIndex(where: { $0.id == id }) else { return }
        change(&lines[i])
    }

    // MARK: Steps

    private func createProject() async throws {
        struct Body: Encodable, Sendable { let name: String; let workspaceId: UUID? }
        let made: HomeCreatedProject = try await client.post("/projects", body: Body(name: projectName, workspaceId: target.workspaceID))
        projectID = made.project.id
        environmentID = made.environment.id
    }

    private struct ComposeBody: Encodable, Sendable { let content: String; let values: [String: String]? }

    private struct DatabaseBody: Encodable, Sendable { let name: String; let template: String }

    private func createDatabase(_ d: DropPlan.Database, _ projectID: UUID) async throws {
        let _: Made = try await client.call("POST", "/projects/\(projectID.uuidString)/services",
                                            body: DatabaseBody(name: d.name, template: d.template))
    }
    private struct Begun: Decodable, Sendable { let id: UUID }
    private struct Made: Decodable, Sendable { let id: UUID; let name: String }

    private func importCompose(_ projectID: UUID, _ environmentID: UUID) async throws {
        let made: [Made] = try await client.call("POST", "/projects/\(projectID.uuidString)/compose",
                                                 body: ComposeBody(content: plan.compose ?? "", values: composeValues.isEmpty ? nil : composeValues))
        for s in plan.services {
            guard let match = made.first(where: { $0.name == s.name || $0.name == DropPlanner.slug(s.name) }) else {
                throw DropRunError("The import made no service named \(s.name).")
            }
            created[s.id] = match.id
            if let dockerfile = s.dockerfile {
                try await configure(match.id, environmentID) { $0["build.builder"] = .string("dockerfile"); $0["build.dockerfilePath"] = .string(dockerfile) }
            }
        }
    }

    private struct ServiceBody: Encodable, Sendable {
        struct Source: Encodable, Sendable {
            var type: String?
            var repo: String?
            var branch: String?
            var rootDir: String?
            var autoDeploy: Bool?
        }
        let name: String
        let source: Source?
        let variables: [String: String]?
        let deploy: Bool
    }

    private func createService(_ s: DropPlan.Service, _ projectID: UUID, _ environmentID: UUID) async throws {
        let kept = variables[s.id] ?? []
        // From the repository: the app's directory in it, redeployed on every push. From the files:
        // a workspace's app keeps its directory as its root.
        let source: ServiceBody.Source? = if let repo {
            .init(type: "repo", repo: repo.source, branch: repo.branch, rootDir: s.dir.isEmpty ? nil : s.dir, autoDeploy: true)
        } else {
            s.rootDir.map { .init(rootDir: $0) }
        }
        let body = ServiceBody(name: s.name, source: source,
                               variables: kept.isEmpty ? nil : Dictionary(kept.map { ($0.key, $0.value) }, uniquingKeysWith: { _, b in b }),
                               deploy: false)
        let made: Made = try await client.call("POST", "/projects/\(projectID.uuidString)/services", body: body)
        created[s.id] = made.id
        if s.builder != nil || s.dockerfile != nil {
            try await configure(made.id, environmentID) { config in
                if let builder = s.builder { config["build.builder"] = .string(builder) }
                if let dir = s.staticDir { config["build.staticDir"] = .string(dir) }
                if let dockerfile = s.dockerfile { config["build.dockerfilePath"] = .string(dockerfile) }
            }
        }
    }

    /// The repository's build: a Compose service gets the repository as its source first.
    private func deployFromRepo(_ s: DropPlan.Service, _ environmentID: UUID) async throws {
        guard let serviceID = created[s.id], let repo else { throw DropRunError("\(s.name) was not created.") }
        if plan.kind == .compose {
            try await configure(serviceID, environmentID) { config in
                config["source.type"] = .string("repo")
                config["source.repo"] = .string(repo.source)
                if let branch = repo.branch { config["source.branch"] = .string(branch) }
                if !s.dir.isEmpty { config["source.rootDir"] = .string(s.dir) }
                config["source.autoDeploy"] = .bool(true)
            }
        }
        let deployment: Begun = try await client.call("POST", "/services/\(serviceID.uuidString)/deployments", query: ["environment": environmentID.uuidString])
        begun[serviceID] = deployment.id
    }

    private func configure(_ serviceID: UUID, _ environmentID: UUID, _ change: (inout JSONValue) -> Void) async throws {
        let path = "/services/\(serviceID.uuidString)/config"
        let query = ["environment": environmentID.uuidString]
        var config: JSONValue = try await client.get(path, query: query)
        change(&config)
        try await client.send("PUT", path, query: query, body: config)
    }

    /// Packs the service's files off the main thread, then sends them; the upload starts its deploy.
    private func upload(_ s: DropPlan.Service, _ environmentID: UUID) async throws {
        guard let serviceID = created[s.id] else { throw DropRunError("\(s.name) was not created.") }
        let file = FileManager.default.temporaryDirectory.appending(path: "servera-drop-\(UUID().uuidString).tar.gz")
        defer { try? FileManager.default.removeItem(at: file) }
        set("upload:\(s.id)") { $0.detail = "Packing…"; $0.progress = 0 }
        let tree = self.tree
        let id = "upload:\(s.id)"
        // Progress comes from other threads; the line is moved on the main actor.
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in self?.set(id) { $0.progress = value } }
        }
        let packed = try await Task.detached(priority: .userInitiated) { () throws -> (bytes: Int64, sha256: String) in
            try DropArchive.pack(tree, files: s.files, stripPrefix: s.stripPrefix, to: file) { report($0 * 0.3) }
        }.value
        if packed.bytes > DropArchive.maxBytes { throw DropRunError("\(s.name) packs to \(DropFormat.bytes(packed.bytes)), over the 1 GB limit.") }
        set(id) { $0.detail = DropFormat.bytes(packed.bytes) }
        let answer = try await DropUpload.send(client: client, file: file, serviceID: serviceID, environmentID: environmentID, sha256: packed.sha256) {
            report(0.3 + 0.7 * $0)
        }
        begun[serviceID] = (try? JSONDecoder().decode(Begun.self, from: answer))?.id
    }
}

struct DropRunError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// A packed folder up to `POST /services/{id}/uploads`, streamed from its file, with progress.
enum DropUpload {
    static func send(client: APIClient, file: URL, serviceID: UUID, environmentID: UUID, sha256: String,
                     progress: @escaping @Sendable (Double) -> Void) async throws -> Data {
        var components = URLComponents(url: client.server.appending(path: "/api/v1/services/\(serviceID.uuidString)/uploads"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "environment", value: environmentID.uuidString)]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("application/gzip", forHTTPHeaderField: "Content-Type")
        request.setValue(sha256, forHTTPHeaderField: "X-Content-SHA256")
        request.setValue("Dropped on the Mac app", forHTTPHeaderField: "X-Servera-Message")
        if let token = client.token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (body, response) = try await URLSession.shared.upload(for: request, fromFile: file, delegate: Progress(report: progress))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct Failure: Decodable { let error: String }
            throw APIError(status: status, message: (try? JSONDecoder().decode(Failure.self, from: body))?.error)
        }
        return body
    }

    private final class Progress: NSObject, URLSessionTaskDelegate, Sendable {
        let report: @Sendable (Double) -> Void
        init(report: @escaping @Sendable (Double) -> Void) { self.report = report }
        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                        totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            guard totalBytesExpectedToSend > 0 else { return }
            report(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
        }
    }
}

enum DropFormat {
    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
}
