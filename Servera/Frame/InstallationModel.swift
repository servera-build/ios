import SwiftUI

/// What every page of an installation shares: its projects, what needs someone, and the release it
/// runs. Kept current while a window shows it.
@MainActor
@Observable
final class InstallationModel {
    let installation: Installation
    /// Every project the person can see, in every workspace.
    private(set) var projects: [ProjectSummary]? { didSet { if projects != oldValue { withMutation(keyPath: \.projects) {} } } }
    /// Why the projects could not be read, while there are none to show.
    private(set) var failure: String? { didSet { if failure != oldValue { withMutation(keyPath: \.failure) {} } } }
    private(set) var needs: NeedsList? { didSet { if needs != oldValue { withMutation(keyPath: \.needs) {} } } }
    /// Why the last question about what needs someone got no answer.
    private(set) var needsFailure: Unanswered? { didSet { if needsFailure != oldValue { withMutation(keyPath: \.needsFailure) {} } } }
    var needsUnanswered: Bool { needsFailure != nil }
    /// Nobody answers, neither this question nor another.
    var away: Bool { needsFailure?.silence == true }
    /// When Servera last said something.
    private(set) var answeredAt = Date.now
    /// What was deleted and can still be put back; nil until it is known, or from before it was kept.
    private(set) var deleted: DeletedList?
    private(set) var deletedFailure: String?
    /// What was deleted here, which has said so already.
    @ObservationIgnored var own: Set<UUID> = []
    private(set) var version: HomeVersionInfo? { didSet { if version != oldValue { withMutation(keyPath: \.version) {} } } }
    /// Whether it plans a folder that is sent to it (ADR 0106); nil until it has said so.
    private(set) var plansFolders: Bool? { didSet { if plansFolders != oldValue { withMutation(keyPath: \.plansFolders) {} } } }
    /// Whether it can move a project from Dokploy (ADR 0121 in the main repository).
    private(set) var movesDokploy: Bool? { didSet { if movesDokploy != oldValue { withMutation(keyPath: \.movesDokploy) {} } } }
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
        async let list: Void = again(live, loadLists)
        async let needs: Void = again(live) { await self.loadNeeds() }
        async let silence: Void = listen()
        async let folders: Void = askFolders()
        _ = await (list, needs, silence, folders)
    }

    private func loadLists() async {
        guard !away else { return }
        async let projects: Void = load()
        async let deleted: Void = loadDeleted()
        _ = await (projects, deleted)
    }

    /// While nobody answers it is asked again and again, so that the page says so no longer than it is true.
    private func again(_ live: LiveChanges?, _ ask: @MainActor () async -> Void) async {
        while !Task.isCancelled {
            await ask()
            if away { try? await Task.sleep(for: .seconds(3)) } else { await LiveChanges.wait(live, seconds: 15) }
        }
    }

    /// Whatever a page asks and gets no answer to is asked about at once, not at the next look at the list.
    private func listen() async {
        for await time in Silence.times(of: installation.server) where time > answeredAt && !away {
            await loadNeeds(patience: 5)
            while away, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await loadNeeds()
            }
        }
    }

    func load() async {
        let client = client
        do {
            let fresh: [ProjectSummary] = try await client.get("/projects")
            if fresh != projects { projects = fresh }
            failure = nil
            answeredAt = .now
        // Asked without a token, as the Keychain gave none at that moment, the answer says nothing about this phone.
        } catch let error as APIError where error.signedOut && client.token != nil {
            signedOut()
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if projects == nil { failure = Unread.why(error) }
        }
    }

    /// A single lost answer is not worth a word: before it says that nobody answers, it asks once more.
    func loadNeeds(patience: Double = 10, doubt: Bool = true) async {
        let asked = Date.now
        do {
            needs = try await Self.patiently(patience) { [client] in try await client.get("/needs") }
            needsFailure = nil
            answeredAt = .now
            if needs?.state != "unknown" { ApprovalNotices.keep(ApprovalNotices.waiting(in: needs), of: installation.id, client) }
        } catch let error as APIError where error.status == 404 {
            // An installation from before it kept the list: what its projects say of themselves.
            answeredAt = .now
            if projects == nil { await load() }
            needs = projects.map(NeedsList.init(projects:))
            needsFailure = projects == nil ? .init(APIError(status: 500, message: failure), on: installation) : nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            // Slow with this one, but it answers others.
            let late = (error as? URLError)?.code == .timedOut
            if late, answeredAt > asked { return }
            let failure = Unanswered(error, on: installation)
            if failure.silence, doubt, !late, !away {
                try? await Task.sleep(for: .seconds(0.7))
                return await loadNeeds(patience: patience, doubt: false)
            }
            if !failure.silence { answeredAt = .now }
            needsFailure = failure
        }
    }

    /// A question that waits this long has no answer; the system itself waits a minute.
    static func patiently<T: Sendable>(_ seconds: Double, _ ask: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: ask)
            group.addTask { try await Task.sleep(for: .seconds(seconds)); throw URLError(.timedOut) }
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

    /// One from before that may have been updated since.
    func askFolders() async { if plansFolders != true { plansFolders = await client.plansFolders() ?? plansFolders } }
    /// The demo has no dashboard to open for it.
    func askDokploy() async { if !installation.isDemo, movesDokploy != true { movesDokploy = await client.knows("/import/dokploy") ?? movesDokploy } }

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
        silence = offline || code != nil || status == 0 || status.map(Silence.statuses.contains) == true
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
