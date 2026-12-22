import SwiftUI

/// What is backed up: a database, or the volume of an app.
struct BackupSubject {
    let project: ProjectModel
    let item: CanvasService
    /// What a sentence calls it: "postgres", "uploads".
    let name: String
    /// Which volume of its service it is; nil for a database.
    let volume: VolumeSummary?
    /// Its server does not answer.
    var away: ServerAway?

    init(_ project: ProjectModel, _ item: CanvasService, volume: VolumeSummary? = nil) {
        self.project = project
        self.item = item
        name = volume?.name ?? item.service.name
        self.volume = volume
    }

    var isVolume: Bool { volume != nil }

    var service: Service { item.service }
    var rules: ServiceConfig.Backup { item.config?.backup ?? .init() }
    /// Backups are only made of what runs.
    var running: Bool { item.condition.serves && item.condition.is != "asleep" }
    /// Why nothing can be done with it now: its server does not answer, or it does not run.
    var whyNot: String? { away.map { "\($0.server) does not answer" } ?? (running ? nil : "\(name) does not run") }
    /// It can go back to any second, into a new database.
    var goesToMoments: Bool { !isVolume && service.database?.pointInTimeRecovery == true }
    /// A PostgreSQL restored to a moment replays its log as it starts, after the server has answered.
    var startsLast: Bool { service.database?.engine == "postgres" }
    /// A backup can be put back over what is there.
    var restoresInPlace: Bool { isVolume || (service.database.map { $0.restore ?? ($0.engine != "redis") } ?? true) }
}

/// Everything a page of backups knows, and what can be done from it. It lives on while something is
/// being brought back, so that the end of it is told wherever its person has gone.
@MainActor
@Observable
final class BackupKeeper {
    let project: ProjectModel
    let service: UUID
    let isVolume: Bool
    private let volume: UUID?
    /// An older installation does not say which volume a backup is of: it only makes them of the first.
    private let isFirst: Bool
    private(set) var list: [KeptBackup]?
    private(set) var failure: String?
    private(set) var recovery: RecoveryState?
    private(set) var recoveryFailure: String?
    private(set) var tests: [RestoreTest]?
    private(set) var deployed: DeployedAround?
    private var server: VolumeServer?
    /// When it was last read: what is said of times holds from then.
    private(set) var now = Date.now
    /// The page is in view.
    @ObservationIgnored var here = false

    private struct Asked { let at: Date; let base: Bool; let before: Set<String> }
    /// A backup asked for that the server does not list yet.
    private var asked: Asked?
    /// Data being brought back, until the server says so itself; and when the one before it began.
    private var bringing: (state: RecoveryState.Restore, before: Date?)?
    /// One whose answer was cut off: the server's word of it is followed instead.
    private var followed: Date?
    /// The one whose end was said already.
    @ObservationIgnored private var told: Date?
    /// A test restore that was asked for and is not listed yet, which takes as long as those of other
    /// databases do. An older installation does not say which it is.
    private var testAsked: (at: Date, id: String?)?

    init(_ subject: BackupSubject) {
        project = subject.project
        service = subject.item.id
        isVolume = subject.isVolume
        volume = subject.volume?.id
        isFirst = volume == subject.item.volumes?.first?.id
    }

    private var path: String { "/services/\(service.uuidString)" }

    // MARK: What is known

    /// When one was asked for that the server does not list yet.
    var early: Date? { asked.flatMap { $0.base ? nil : $0.at } }
    var backingUp: Bool { asked != nil || (list ?? []).contains { $0.own && $0.running } }
    var testing: Bool { testAsked != nil || tests?.first?.running == true }

    /// What is being brought back now, by this person or another one.
    var doing: RecoveryState.Restore? {
        if let server = recovery?.restore, server.finishedAt == nil { return server }
        if let bringing, recovery?.restore?.startedAt == bringing.before { return bringing.state }
        return nil
    }

    /// Enough is known to say how it is.
    var known: Bool { list != nil && (recovery != nil || recoveryFailure != nil) }

    /// What is backed up, with the name of its server while that does not answer.
    func seen(_ subject: BackupSubject) -> BackupSubject {
        guard subject.item.condition.is == "unknown" else { return subject }
        var subject = subject
        subject.away = server.map { ServerAway(server: $0.name, since: $0.lastSeenAt) } ?? ServerAway()
        return subject
    }

    func protection(_ subject: BackupSubject) -> Protection {
        var r = recovery
        if let doing {
            if r == nil { r = RecoveryState() }
            r?.restore = doing
        }
        return Protection(list: list ?? [], recovery: r, tests: isVolume ? nil : tests, rules: subject.rules, running: subject.running, away: subject.away, asked: early != nil)
    }

    // MARK: Reading

    /// How often to look again, in seconds: a change of it looks at once.
    var pace: Double {
        if backingUp || testing || doing != nil { return 2 }
        return (list ?? []).contains { $0.offsiteStatus == "pending" } ? 5 : 15
    }

    func run(_ live: LiveChanges?, _ subject: BackupSubject, toasts: Toasts) async {
        while !Task.isCancelled {
            await load()
            follow(subject, toasts)
            if pace < 15 { try? await Task.sleep(for: .seconds(pace)) } else { await LiveChanges.wait(live, seconds: 15, project: project.id) }
        }
    }

    func load() async {
        async let backups: [KeptBackup] = project.client.get("\(path)/backups", query: project.query)
        async let state: RecoveryState = project.client.get("\(path)/recovery", query: project.query)
        async let drills: [RestoreTest]? = isVolume ? nil : try? project.client.get("\(path)/backups/drills", query: project.query)
        do {
            let all = try await backups
            let fresh = volume == nil ? all : all.filter { $0.volumeId == volume || $0.volumeId == nil && isFirst }
            withAnimation(list == nil ? nil : .surface) {
                list = fresh
                if let asked, Date.now.timeIntervalSince(asked.at) > 20 || fresh.contains(where: { !asked.before.contains($0.id) && !$0.own == asked.base }) { self.asked = nil }
            }
            failure = nil
        } catch { if !Self.cancelled(error), list == nil { failure = error.localizedDescription } }
        do {
            recovery = try await state
            recoveryFailure = nil
            // One that nobody here waits for (its answer was cut off, the page was opened anew, or somebody
            // else began it): the server's word of it is followed instead.
            if bringing == nil, let theirs = recovery?.restore, theirs.finishedAt == nil { followed = theirs.startedAt }
        } catch { if !Self.cancelled(error), recovery == nil { recoveryFailure = BackupTime.sentence(error.localizedDescription) } }
        if let fresh = await drills {
            if let testAsked, testAsked.id.map({ id in fresh.contains { $0.id == id } }) ?? (fresh.first?.startedAt ?? .distantPast >= testAsked.at.addingTimeInterval(-5))
                || Date.now.timeIntervalSince(testAsked.at) > (testAsked.id == nil ? 20 : 600) { self.testAsked = nil }
            tests = fresh
        }
        now = .now
    }

    private static func cancelled(_ error: Error) -> Bool { error is CancellationError || (error as? URLError)?.code == .cancelled }

    // MARK: Making

    /// It is in the list from the moment it is asked for, though the server lists it a little later;
    /// how it ends is said by the list and by the top of the page.
    func take(base: Bool = false, toasts: Toasts) async {
        // A second press while the button is on its way out asks for nothing more.
        guard base ? asked == nil : !backingUp else { return }
        withAnimation(.surface) { asked = Asked(at: .now, base: base, before: Set((list ?? []).map(\.id))) }
        var query = project.query
        if let volume { query["volume"] = volume.uuidString.lowercased() }
        do {
            try await project.client.send("POST", "\(path)/\(base ? "base-backups" : "backups")", query: query)
        } catch {
            withAnimation(.surface) { asked = nil }
            toasts.fail(error)
        }
        await load()
    }

    func test(toasts: Toasts) async {
        guard !testing else { return }
        struct Begun: Decodable, Sendable { let id: String? }
        testAsked = (.now, nil)
        do {
            let begun: Begun = try await project.client.call("POST", "\(path)/backups/drills", query: project.query)
            if let id = begun.id { testAsked = (.now, id) }
        } catch let error as APIError where error.status == 409 {
            // Somebody else's runs already.
            testAsked = nil
            toasts.show(error.localizedDescription, tone: .neutral)
        } catch {
            testAsked = nil
            toasts.fail(error)
        }
    }

    func delete(_ backup: KeptBackup) async throws {
        do { try await project.client.delete("/backups/\(backup.id)") } catch let error as APIError where [404, 405].contains(error.status) {
            await load()
            guard (list ?? []).contains(where: { $0.id == backup.id }) else { return }
            throw APIError(status: error.status, message: "This installation cannot delete a single backup yet. Update Servera first.")
        }
        withAnimation(.surface) { list?.removeAll { $0.id == backup.id } }
        await load()
    }

    // MARK: Bringing back

    private struct Moment: Encodable, Sendable { let targetTime: String; let name: String }
    private struct Source: Encodable, Sendable { let sourceUrl: String }
    /// A server that is not waited for says that it runs; an older one answers when it is done, with
    /// what it made.
    private struct Begun: Decodable, Sendable { let status: String?; let id: UUID? }
    private struct BegunImport: Decodable, Sendable { let status: String?; let counts: [ImportResult.Count]?; let warnings: [String]? }
    private static let unwaited = ["wait": "false"]

    func restore(_ backup: KeptBackup, of subject: BackupSubject, toasts: Toasts) {
        bring("backup", to: backup.createdAt, subject, toasts) { [project] in
            let begun: Begun = try await project.client.call("POST", "/backups/\(backup.id)/restore", query: Self.unwaited)
            return Work(runs: begun.status == "pending") { _ in toasts.show("\(subject.name) is back to \(BackupTime.inSentence(backup.createdAt))") }
        }
    }

    /// A new database beside this one, as it was then.
    func restore(to moment: Date, of subject: BackupSubject, route: Route, toasts: Toasts) {
        let iso = ISO8601DateFormatter().string(from: moment)
        bring("moment", to: moment, subject, toasts) { [project, path] in
            let name = Clocks.restoredName(subject.service.name, at: moment)
            let begun: Begun = try await project.client.call("POST", "\(path)/pitr", query: project.query.merging(Self.unwaited) { _, b in b },
                                                             body: Moment(targetTime: iso, name: name))
            return Work(runs: begun.status == "pending") { [weak self] ended in
                await project.loadServices()
                guard let made = begun.id ?? ended?.serviceId else { return }
                if self?.here == true { route.open(service: made) } else {
                    toasts.show("\(name) is \(subject.startsLast ? "starting" : "ready")", action: "Open") { route.open(service: made) }
                }
            }
        }
    }

    func load(from address: String, into subject: BackupSubject, toasts: Toasts) {
        bring("import", to: nil, subject, toasts) { [project, path] in
            let begun: BegunImport = try await project.client.call("POST", "\(path)/import-data", query: project.query.merging(Self.unwaited) { _, b in b },
                                                                   body: Source(sourceUrl: address))
            return Work(runs: begun.status == "pending") { ended in
                let result = ended?.imported ?? ImportResult(counts: begun.counts, warnings: begun.warnings)
                let (held, doubt) = result.words(engine: subject.service.database?.engine)
                if let doubt { toasts.show("The data is in \(subject.name), but not all as it was. \(doubt)", tone: .warning, stays: true, action: "Close") {} } else {
                    toasts.show("The data is in \(subject.name)" + (held.map { ": \($0)" } ?? ""))
                }
            }
        }
    }

    /// What was asked for: it is done, or the server goes on with it.
    private struct Work {
        var runs = false
        /// Says that the data is there; of one that was followed, how the server says it ended.
        let done: @MainActor (RecoveryState.Restore?) async -> Void
    }

    private func bring(_ kind: String, to: Date?, _ subject: BackupSubject, _ toasts: Toasts, ask: @escaping @MainActor () async throws -> Work) {
        guard doing == nil else { return }
        let before = recovery?.restore?.startedAt
        withAnimation(.surface) { bringing = (RecoveryState.Restore(kind: kind, to: to, startedAt: .now), before) }
        Task {
            do {
                let work = try await ask()
                let ended = work.runs ? try await end(after: before) : nil
                // What the page still knows of it may be from while it ran.
                told = ended?.startedAt ?? recovery?.restore?.startedAt
                withAnimation(.surface) { bringing = nil }
                await work.done(ended)
            } catch {
                await failed(error, before: before, subject, toasts)
            }
            await load()
        }
    }

    /// Asks after what runs until it has ended, wherever its person has gone: a question that is not
    /// answered (no network, an app in the background) is asked again.
    private func end(after before: Date?) async throws -> RecoveryState.Restore {
        while true {
            do {
                let now: RecoveryState = try await project.client.get("\(path)/recovery", query: project.query)
                withAnimation(.surface) { recovery = now }
                guard let own = now.restore, own.startedAt != before else {
                    throw APIError(status: 409, message: "Servera restarted while the data was being restored. Restore it again.")
                }
                if own.finishedAt != nil {
                    if let error = own.error, !error.isEmpty { throw APIError(status: 409, message: error) }
                    return own
                }
            } catch let error as APIError where (400..<500).contains(error.status) { throw error } catch {}
            try await Task.sleep(for: .seconds(2))
        }
    }

    private static func what(_ kind: String, _ subject: BackupSubject) -> String {
        kind == "import" ? "The import into \(subject.name)" : "The restore of \(subject.name)"
    }

    /// What did not reach the server at all.
    private static let unsent: Set<URLError.Code> = [.notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed]

    /// Whether what was asked for may go on all the same: only its answer did not come through.
    static func isCut(_ error: Error) -> Bool {
        if let error = error as? URLError { return !unsent.contains(error.code) }
        let status = (error as? APIError)?.status
        return status == 0 || (status ?? 0) >= 502
    }

    private func failed(_ error: Error, before: Date?, _ subject: BackupSubject, _ toasts: Toasts) async {
        let kind = bringing?.state.kind ?? "backup", what = Self.what(kind, subject), cut = Self.isCut(error)
        var theirs: RecoveryState? = try? await project.client.get("\(path)/recovery", query: project.query)
        // Until somebody answers, nobody knows whether it runs.
        while cut, theirs == nil {
            try? await Task.sleep(for: .seconds(2))
            do { theirs = try await project.client.get("\(path)/recovery", query: project.query) } catch { if !Self.isCut(error), !(error is URLError) { break } }
        }
        let state = theirs?.restore.flatMap { $0.startedAt == before ? nil : $0 }
        if let theirs { recovery = theirs }
        withAnimation(.surface) { bringing = nil }
        if let state, cut {
            followed = state.startedAt
            if state.finishedAt == nil {
                do { _ = try await end(after: before) } catch where recovery?.restore?.startedAt != state.startedAt {
                    // A restart of Servera ended it and forgot it.
                    followed = nil
                    toasts.fail("\(what) failed: \((error as? APIError)?.message ?? error.localizedDescription)")
                } catch {}
            }
            follow(subject, toasts)
        } else if theirs == nil, cut {
            // An older installation cannot say.
            toasts.show("The server did not answer. \(what) may still be running.", tone: .warning, action: "Close") {}
        } else if !here || state?.error == nil {
            // On its page, the top says that it failed and why.
            toasts.fail("\(what) failed: \(BackupReason.restore(kind, (error as? APIError)?.message ?? error.localizedDescription).reason)")
        }
    }

    /// Says how the one that is followed ended. That it failed, and why, the top of its page says.
    private func follow(_ subject: BackupSubject, _ toasts: Toasts) {
        guard let since = followed, let end = recovery?.restore, end.startedAt == since, end.finishedAt != nil else { return }
        followed = nil
        guard told != since else { return }
        told = since
        Task { await project.loadServices() }
        if let error = end.error, !error.isEmpty {
            if !here { toasts.fail("\(Self.what(end.kind, subject)) failed: \(BackupReason.restore(end.kind, error).reason)") }
            return
        }
        switch (end.kind, end.to) {
        case ("import", _): toasts.show("The data is in \(subject.name)")
        case ("backup", let to?): toasts.show("\(subject.name) is back to \(BackupTime.inSentence(to))")
        default: toasts.show("The new database is \(subject.startsLast ? "starting" : "ready")")
        }
    }

    /// What its server is called, and when it was last heard, once it does not answer.
    func loadServer(_ subject: BackupSubject) async {
        guard subject.item.condition.is == "unknown", let id = subject.item.deployment?.nodeId else { return server = nil }
        if let all: [VolumeServer] = try? await project.client.get("/nodes") { server = all.first { $0.id == id } }
    }

    // MARK: Around it

    private static let past = 100

    /// What was deployed around the database: the services that use it, or, where no variable says so,
    /// the project's apps.
    func loadDeployed() async {
        let apps = (project.services ?? []).filter { !["database", "bucket"].contains($0.service.kind) && $0.id != service }
        let users = Set(project.connections.filter { $0.to == service }.map(\.from))
        let around = (users.isEmpty ? apps : apps.filter { users.contains($0.id) }).prefix(12)
        let client = project.client, query = project.query.merging(["limit": String(Self.past)]) { $1 }
        let lists = await withTaskGroup(of: (UUID, [PastDeployment]).self) { group in
            for app in around {
                group.addTask { (app.id, (try? await client.get("/services/\(app.id.uuidString)/deployments", query: query)) ?? []) }
            }
            var found: [UUID: [PastDeployment]] = [:]
            for await (id, list) in group { found[id] = list }
            return found
        }
        let full = lists.values.filter { $0.count >= Self.past }.compactMap { $0.last?.createdAt }
        deployed = DeployedAround(services: around.map { ($0.service.name, lists[$0.id] ?? []) }, since: full.max())
    }
}

/// Changes how something is backed up. It applies at once, and its row says so.
@MainActor
@Observable
final class BackupSaving {
    enum Field: Hashable { case schedule, keep, pause, pitr, test }
    /// What was chosen, until the project has heard of it.
    private var draft: ServiceConfig.Backup?
    private(set) var saved: Field?
    @ObservationIgnored private var turn = 0

    func rules(_ subject: BackupSubject) -> ServiceConfig.Backup { draft ?? subject.rules }

    @discardableResult
    func save(_ field: Field, _ subject: BackupSubject, toasts: Toasts, change: @escaping @MainActor (inout ServiceConfig.Backup) -> Void) async -> Bool {
        var next = rules(subject)
        change(&next)
        draft = next
        turn += 1
        let mine = turn
        do {
            // The one change goes into what is saved at that moment: somebody else may have set another.
            try await subject.project.client.changeConfig(of: subject.item.id, query: subject.project.query) { config in
                var backup = ServiceConfig.Backup(config["backup"])
                change(&backup)
                backup.write(to: &config)
            }
            await subject.project.loadServices()
            guard mine == turn else { return true }
            draft = nil
            withAnimation(.surface) { saved = field }
            Task {
                try? await Task.sleep(for: .seconds(1.8))
                if turn == mine { withAnimation(.surface) { saved = nil } }
            }
            return true
        } catch {
            if mine == turn { withAnimation(.surface) { draft = nil } }
            toasts.fail(error)
            return false
        }
    }
}

extension ServiceConfig.Backup {
    init(_ json: JSONValue) {
        self.init(schedule: json["schedule"].string, retentionDays: json["retentionDays"].int, pause: json["pause"].bool, pitr: json["pitr"].bool,
                  pitrDays: json["pitrDays"].int, drillIntervalDays: json["drillIntervalDays"].int)
    }

    func write(to config: inout JSONValue) {
        config["backup.schedule"] = .text(schedule ?? "")
        config["backup.retentionDays"] = .number(retentionDays.map(Double.init))
        config["backup.pause"] = pause == true ? .bool(true) : .null
        config["backup.pitr"] = pitr == false ? .bool(false) : .null
        config["backup.pitrDays"] = .number(pitrDays.map(Double.init))
        config["backup.drillIntervalDays"] = .number(drillIntervalDays.map(Double.init))
    }
}
