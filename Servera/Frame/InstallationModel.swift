import SwiftUI

/// What every page of an installation shares: its projects, what needs someone, and the release it
/// runs. Kept current while a window shows it.
@MainActor
@Observable
final class InstallationModel {
    let installation: Installation
    /// Every project the person can see, in every workspace.
    private(set) var projects: [ProjectSummary]?
    /// Why the projects could not be read, while there are none to show.
    private(set) var failure: String?
    private(set) var needs: NeedsList?
    /// The last question about what needs someone got no answer.
    private(set) var needsUnanswered = false
    /// What was deleted and can still be put back; nil until it is known, or from before it was kept.
    private(set) var deleted: DeletedList?
    private(set) var deletedFailure: String?
    private(set) var version: HomeVersionInfo?
    /// Called when the installation no longer knows this device.
    @ObservationIgnored var signedOut: () -> Void = {}
    /// The projects that were opened here: coming back to one shows it at once, as it was.
    @ObservationIgnored private var opened: [UUID: ProjectModel] = [:]

    init(_ installation: Installation) { self.installation = installation }

    private var client: APIClient { installation.client() }

    /// How everything is, as the bar says it.
    var state: Word {
        if needsUnanswered { return Words.needs("unknown", count: 0, broken: false) }
        return needs?.word ?? Words.needs("unknown", count: 0, broken: false)
    }

    func projects(in workspace: UUID?) -> [ProjectSummary]? {
        guard let projects, let workspace else { return projects }
        return projects.filter { $0.workspaceId == nil || $0.workspaceId == workspace }
    }

    func project(_ id: UUID?) -> ProjectSummary? { projects?.first { $0.id == id } }

    /// A service as the list of projects knows it, before its project has answered.
    func preview(_ service: UUID?, in project: UUID) -> ServicePreview? {
        service.flatMap { id in self.project(project)?.preview?.first { $0.id == id } }
    }

    func open(_ id: UUID) -> ProjectModel {
        if let found = opened[id] { return found }
        let project = ProjectModel(installation, id: id)
        opened[id] = project
        return project
    }

    // MARK: Reading

    /// Reads again whenever something changes, for as long as a window shows the installation.
    func run(_ live: LiveChanges?) async {
        while !Task.isCancelled {
            async let projects: Void = load()
            async let needs: Void = loadNeeds()
            async let deleted: Void = loadDeleted()
            _ = await (projects, needs, deleted)
            await LiveChanges.wait(live, seconds: 15)
        }
    }

    func load() async {
        do {
            let fresh: [ProjectSummary] = try await client.get("/projects")
            if fresh != projects { projects = fresh }
            failure = nil
        } catch let error as APIError where error.signedOut {
            signedOut()
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if projects == nil { failure = error.localizedDescription }
        }
    }

    func loadNeeds() async {
        do {
            let fresh: NeedsList = try await client.get("/needs")
            needs = fresh
            needsUnanswered = false
        } catch let error as APIError where error.status == 404 {
            // An installation from before it kept the list: what its projects say of themselves.
            if projects == nil { await load() }
            needs = projects.map(NeedsList.init(projects:))
            needsUnanswered = projects == nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            needsUnanswered = true
        }
    }

    func loadDeleted() async {
        do {
            let fresh: DeletedList = try await client.get("/deleted")
            deletedFailure = nil
            if fresh != deleted { withAnimation(deleted == nil ? nil : .surface) { deleted = fresh } }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            deletedFailure = error.localizedDescription
        }
    }

    func loadVersion() async { version = (try? await client.get("/system/version")) ?? version }

    // MARK: Changing

    /// Puts a project among the favorites, or takes it out; at once, and back again if the server
    /// refuses.
    func star(_ id: UUID) async throws {
        guard let index = projects?.firstIndex(where: { $0.id == id }) else { return }
        let on = projects?[index].favorite != true
        withAnimation(.panel) { projects?[index].favorite = on }
        do {
            let path = "/projects/\(id.uuidString)/favorite"
            if on { try await client.put(path) } else { try await client.delete(path) }
        } catch {
            if let index = projects?.firstIndex(where: { $0.id == id }) { withAnimation(.panel) { projects?[index].favorite = !on } }
            throw error
        }
    }

    /// Hides something from the list for a month.
    func snooze(_ need: NeedsList.Need) async throws {
        struct Body: Encodable, Sendable { let id: String }
        needs = try await client.call("POST", "/needs/snooze", body: Body(id: need.id)) as NeedsList
    }
}

extension NeedsList {
    /// For an installation that has no list of its own yet: a row for each project that is down.
    init(projects: [ProjectSummary]) {
        let rows = projects.filter { $0.failing > 0 }.map { p in
            Need(id: "project-\(p.id.uuidString)", rank: "broken", title: ProjectNote(p).text ?? "\(p.name) is down", detail: nil, where: p.name,
                 since: p.updatedAt, projectId: p.id, action: .init(label: "Open", url: "/projects/\(p.id.uuidString.lowercased())"), snoozable: false)
        }
        let services = projects.reduce(0) { $0 + $1.services }
        self.init(state: rows.isEmpty ? "fine" : "needs", count: rows.count, rows: rows,
                  facts: rows.isEmpty ? [Fact(id: "services", text: "\(Format.plural(services, "service")) in \(Format.plural(projects.count, "project"))", fresh: true, at: .now)] : [],
                  checkedAt: .now)
    }
}

/// How a project is, in as few words as possible: nothing when it is well, else what is wrong or under
/// way and where. The environment is named when there is more than one to mix up.
struct ProjectNote: Equatable {
    let tone: Tone
    /// Words, only when there is something to say.
    var text: String?
    /// What the dot alone means.
    let label: String
    var busy = false

    init(_ project: ProjectSummary) {
        let environments = project.environments ?? []
        let worst = environments.max { ($0.failing, $0.deploying) < ($1.failing, $1.deploying) }
        let at = worst.flatMap { $0.failing + $0.deploying > 0 ? $0 : nil } ?? environments.first
        let services = at?.services ?? project.services, running = at?.running ?? project.running
        let failing = at?.failing ?? project.failing, deploying = at?.deploying ?? project.deploying
        func named(_ states: [DeploymentStatus]) -> String? {
            let hit = (project.preview ?? []).filter { states.map(\.rawValue).contains($0.status ?? "") }
            return hit.count == 1 ? hit[0].name : nil
        }
        let elsewhere = environments.count > 1 && at != nil && at?.id != environments.first?.id ? " in \(at!.name)" : ""
        if services == 0 {
            (tone, label) = (.neutral, "Empty")
        } else if failing > 0 {
            (tone, label) = (.danger, "Down")
            text = (failing == 1 ? "\(named([.failed, .crashed]) ?? "1 service") is down" : "\(failing) are down") + elsewhere
        } else if deploying > 0 {
            (tone, label, busy) = (.warning, "Deploying", true)
            text = (deploying == 1 ? "\(named([.queued, .building, .deploying, .waiting, .moving]) ?? "1 service") is deploying" : "\(deploying) are deploying") + elsewhere
        } else if running == 0 {
            (tone, label) = (.neutral, "Stopped")
        } else {
            (tone, label) = (.success, running < services ? "\(running) of \(services) online" : "Online")
        }
    }
}
