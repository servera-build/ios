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
    /// Why the last question about what needs someone got no answer.
    private(set) var needsFailure: Unanswered?
    var needsUnanswered: Bool { needsFailure != nil }
    /// Nobody answers, neither this question nor another.
    var away: Bool { needsFailure?.silence == true }
    /// When Servera last said something.
    private(set) var answeredAt = Date.now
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
            if away { await loadNeeds() }
            if !away {
                async let projects: Void = load()
                async let needs: Void = loadNeeds()
                async let deleted: Void = loadDeleted()
                _ = await (projects, needs, deleted)
            }
            // While nobody answers it is asked again and again, so that the page says so no longer than it is true.
            if away { try? await Task.sleep(for: .seconds(3)) } else { await LiveChanges.wait(live, seconds: 15) }
        }
    }

    func load() async {
        do {
            let fresh: [ProjectSummary] = try await client.get("/projects")
            if fresh != projects { projects = fresh }
            failure = nil
            answeredAt = .now
        } catch let error as APIError where error.signedOut {
            signedOut()
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if projects == nil { failure = Unread.why(error) }
        }
    }

    /// A single lost answer is not worth a word: before it says that nobody answers, it asks once more.
    func loadNeeds(doubt: Bool = true) async {
        let asked = Date.now
        do {
            needs = try await Self.patiently { [client] in try await client.get("/needs") }
            needsFailure = nil
            answeredAt = .now
        } catch let error as APIError where error.status == 404 {
            // An installation from before it kept the list: what its projects say of themselves.
            if projects == nil { await load() }
            needs = projects.map(NeedsList.init(projects:))
            needsFailure = projects == nil ? .init(APIError(status: 0, message: failure), on: installation) : nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            // Slow with this one, but it answers others.
            if (error as? URLError)?.code == .timedOut, answeredAt > asked { return }
            let failure = Unanswered(error, on: installation)
            if failure.silence, doubt, !away {
                try? await Task.sleep(for: .seconds(0.7))
                return await loadNeeds(doubt: false)
            }
            if !failure.silence { answeredAt = .now }
            needsFailure = failure
        }
    }

    /// A question that waits this long has no answer; the system itself waits a minute.
    private static func patiently<T: Sendable>(_ ask: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: ask)
            group.addTask { try await Task.sleep(for: .seconds(10)); throw URLError(.timedOut) }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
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

/// Why something could not be read, in one line.
struct Unanswered: Equatable {
    let text: String
    /// The device itself has no network: asking again would not help.
    let offline: Bool
    /// Nobody spoke, as against Servera saying that it cannot.
    let silence: Bool

    init(_ error: Error, on installation: Installation) {
        let code = (error as? URLError)?.code, status = (error as? APIError)?.status
        offline = !installation.isPrivate && [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(code)
        silence = offline || code != nil || [0, 502, 503, 504].contains(status)
        if offline {
            text = "This device is offline"
        } else if silence {
            text = "Servera did not answer"
        } else {
            text = error.localizedDescription
        }
    }
}

extension NeedsList {
    /// For an installation that has no list of its own yet: a row for each project that is down.
    init(projects: [ProjectSummary]) {
        let rows = projects.filter { $0.failing > 0 }.map { p in
            Need(id: "project-\(p.id.uuidString)", rank: "broken", title: ProjectNote(p).whole, detail: nil, where: p.name,
                 since: p.updatedAt, projectId: p.id, action: .init(label: "Open", url: "/projects/\(p.id.uuidString.lowercased())"), snoozable: false)
        }
        let services = projects.reduce(0) { $0 + $1.services }
        self.init(state: rows.isEmpty ? "fine" : "needs", count: rows.count, rows: rows,
                  facts: rows.isEmpty ? [Fact(id: "services", text: "\(Format.plural(services, "service")) in \(Format.plural(projects.count, "project"))", fresh: true, at: .now)] : [],
                  checkedAt: .now)
    }
}
