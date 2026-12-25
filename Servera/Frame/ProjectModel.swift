import SwiftUI

/// What every page of a project shares: its environments, and the services of the one in view with the
/// lines between them. Kept current while a window shows the project.
@MainActor
@Observable
final class ProjectModel {
    let installation: Installation
    let id: UUID
    /// The project and its environments, once read.
    private(set) var project: ProjProject? { didSet { if project != oldValue { withMutation(keyPath: \.project) {} } } }
    private(set) var environments: [ProjEnvironment] = [] { didSet { if environments != oldValue { withMutation(keyPath: \.environments) {} } } }
    /// Whether an extension adds build servers for it.
    private(set) var addsBuildServers = false
    /// The environment asked for; without one, the one a project opens with.
    var wanted: UUID? { didSet { if wanted != oldValue { switched() } } }
    private(set) var services: [CanvasService]? { didSet { withMutation(keyPath: \.services) {} } }
    private(set) var connections: [Connection] = [] { didSet { if connections != oldValue { withMutation(keyPath: \.connections) {} } } }
    private(set) var failure: String? { didSet { if failure != oldValue { withMutation(keyPath: \.failure) {} } } }
    /// The project is not there any more, or not for this person.
    private(set) var gone = false { didSet { if gone != oldValue { withMutation(keyPath: \.gone) {} } } }
    /// The cron jobs that run at this moment, as far as a list of runs has seen.
    private(set) var jobs: Set<UUID> = []
    /// Tables that disappeared from its databases.
    let losses = Losses()
    /// Counts the runs that were started or stopped here: a list of them looks again.
    private(set) var runsAsked = 0
    /// The environment `services` belongs to.
    private var read: UUID?
    /// Counts what was laid over the services: a reading from before that would take it back.
    @ObservationIgnored private var laid = 0

    init(_ installation: Installation, id: UUID, environment: UUID? = nil) {
        self.installation = installation
        self.id = id
        wanted = environment
    }

    var client: APIClient { installation.client() }

    var environment: ProjEnvironment? {
        environments.first { $0.id == wanted } ?? opening
    }

    /// The one it opens with.
    var opening: ProjEnvironment? { environments.first { $0.slug == "production" } ?? environments.first }

    var environmentID: UUID? { environment?.id ?? wanted }
    var query: [String: String] { environmentID.map { ["environment": $0.uuidString] } ?? [:] }

    func item(_ service: UUID?) -> CanvasService? { services?.first { $0.id == service } }
    func item(volume: UUID?) -> CanvasService? { volume == nil ? nil : services?.first { ($0.volumes ?? []).contains { $0.id == volume } } }

    /// Services with settings or variables that wait for a deploy.
    var changed: [CanvasService] { (services ?? []).filter { $0.pending > 0 && !$0.condition.word.busy } }

    /// Services that were changed from here: one that was never deployed has nothing to tell what is different.
    var edited: Set<UUID> = []
    /// Of those, the ones that wait for their first deploy.
    var undeployed: [CanvasService] {
        (services ?? []).filter { edited.contains($0.id) && $0.deployment == nil && $0.next == nil && $0.hasSource }
    }

    // MARK: Reading

    /// Reads again whenever something in the project changes, for as long as a window shows it.
    func run(_ live: LiveChanges?) async {
        while !Task.isCancelled {
            await load()
            // Where nothing tells of changes, a quiet project is read every 9 seconds, and work that starts
            // meanwhile is followed right away.
            let quiet = !moving && live?.connected != true
            for _ in 0..<(quiet ? 3 : 1) {
                await LiveChanges.wait(live, seconds: 3, project: id, busy: moving)
                if moving { break }
            }
        }
    }

    /// Work is under way, or a certificate or DNS check that sends no change: look more often.
    private var moving: Bool {
        (services ?? []).contains { $0.condition.word.busy || ($0.domains ?? []).contains { ["checking", "issuing", "pending"].contains($0.dns?.state ?? "") } }
    }

    func load() async {
        do {
            let detail = try await client.projDetail(id)
            project = detail.project
            environments = detail.environments
            if addsBuildServers != (detail.addsBuildServers == true) { addsBuildServers.toggle() }
            await loadServices()
        } catch let error as APIError where error.status == 404 || error.status == 403 {
            gone = true
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if services == nil { failure = Unread.why(error) }
        }
    }

    func loadServices() async {
        guard let environment = environmentID else { return }
        losses.begin(self)
        let before = laid
        do {
            let canvas: Canvas = try await client.get("/projects/\(id.uuidString)/canvas", query: ["environment": environment.uuidString])
            guard environment == environmentID, before == laid else { return }
            read = environment
            services = canvas.services
            connections = canvas.connections ?? []
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if services == nil { failure = Unread.why(error) }
        }
    }

    private func switched() {
        guard read != nil, read != environmentID else { return }
        services = nil
        connections = []
        jobs = []
        Task { await loadServices() }
    }

    // MARK: Changing

    func runs(_ item: CanvasService) -> Bool { jobs.contains(item.id) }
    func saw(runs: Bool, of item: CanvasService) { if runs != jobs.contains(item.id) { if runs { jobs.insert(item.id) } else { jobs.remove(item.id) } } }
    func asksForRuns() { runsAsked += 1 }

    /// Shows a deployment the moment the server has answered with it, not after the next reading.
    func show(started deployment: Deployment, of service: UUID) {
        guard let at = services?.firstIndex(where: { $0.id == service }), let item = services?[at] else { return }
        laid += 1
        services?[at] = item.with(started: deployment)
    }

    /// A card let go somewhere new: its place is the service's, in every environment and every window.
    func move(_ service: UUID, to point: CGPoint) async throws {
        try await client.patch("/services/\(service.uuidString)", body: ["canvasX": Double(point.x), "canvasY": Double(point.y)])
        await loadServices()
    }
}
