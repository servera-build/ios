import Foundation
import Observation
import UserNotifications

/// What the Mac knows of each installation between screens, asked every 20 seconds: what needs
/// someone (GET /needs) and the projects, for the menu bar and for notifications. Where the
/// installation does not send its notifications here (ADR 0082), the Mac watches for itself and says
/// it: a deploy that went live, failed or was held back, a service that is down, tables that disappeared,
/// an agent that waits for a yes.
@MainActor
@Observable
final class LiveNotifier {
    static let shared = LiveNotifier()

    /// Each installation's projects and its list of what needs someone, as last asked.
    private(set) var projects: [UUID: [ProjectSummary]] = [:]
    private(set) var needs: [UUID: NeedsList] = [:]
    /// The installations whose state is not known since the last look, and why.
    private(set) var silent: [UUID: Silence] = [:]

    enum Silence {
        case noAnswer
        /// It answered, and does not know this Mac any more.
        case signedOut

        init(_ error: any Error) { self = (error as? APIError)?.signedOut == true ? .signedOut : .noAnswer }
    }

    private(set) var authorization: UNAuthorizationStatus = .notDetermined

    /// How each service was at the last look.
    @ObservationIgnored private var seen: [UUID: ServicePreview] = [:]
    /// Lost tables that are known already, by the id of their row.
    @ObservationIgnored private var losses: Set<String> = []
    /// Services with a deploy that was started here.
    @ObservationIgnored private var followed: Set<UUID> = []
    /// Of each installation, the questions of agents that were told of and wait still.
    @ObservationIgnored private var told: [UUID: Set<UUID>] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var installations: () -> [Installation] = { [] }
    /// The wait for the next look, and whether something asked for one meanwhile.
    @ObservationIgnored private var nap: Task<Void, Never>?
    @ObservationIgnored private var poked = false

    private init() {}

    /// Whether it says nothing of an installation: its notifications were turned off in Settings.
    static func isQuiet(_ installation: UUID) -> Bool { UserDefaults.standard.bool(forKey: "notify.off.\(installation.uuidString)") }
    static func setQuiet(_ quiet: Bool, for installation: UUID) { UserDefaults.standard.set(quiet ? true : nil, forKey: "notify.off.\(installation.uuidString)") }

    /// Starts watching the installations the closure names, now and whenever they change.
    func start(installations: @escaping () -> [Installation]) {
        self.installations = installations
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                await self?.pause()
            }
        }
        #if DEBUG
        // A run for pictures or tests asks nobody at this Mac anything.
        if MacDebug.quiet { return }
        #endif
        Task {
            await refreshAuthorization()
            // Ask once, when there is something to tell: an installation is paired.
            if authorization == .notDetermined, !installations().isEmpty { await ask() }
        }
    }

    /// Looks again at once: a deploy was just started, or an installation was added.
    func poke() {
        poked = true
        nap?.cancel()
    }

    /// A deploy started on this Mac: say when it ends, even if notifications are off.
    func follow(service: UUID) {
        followed.insert(service)
        Task { await ask(); poke() }
    }

    func ask() async {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await refreshAuthorization()
    }

    func refreshAuthorization() async {
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func pause() async {
        // Every 20 seconds, or sooner when poked; at most twice a second.
        if !poked {
            let nap = Task { () -> Void in try? await Task.sleep(for: .seconds(20)) }
            self.nap = nap
            await nap.value
            self.nap = nil
        }
        poked = false
        try? await Task.sleep(for: .milliseconds(500))
    }

    private func check() async {
        // What was known of one that is gone needs nobody.
        let known = Set(installations().map(\.id))
        for id in Set(needs.keys).union(projects.keys).union(silent.keys).subtracting(known) { forget(id) }
        for installation in installations() {
            // This Mac's own answers only while its VM runs; what is at its port otherwise is not it.
            guard installation.local == nil || MacHome.shared.running else {
                forget(installation.id)
                continue
            }
            let client = installation.client(), list: [ProjectSummary]
            do { list = try await client.get("/projects") } catch {
                silent[installation.id] = Silence(error)
                continue
            }
            do {
                let list: NeedsList = try await client.get("/needs")
                // One that was called no loss and is opened again stands there a second time.
                let news = list.lost.filter { losses.insert($0.id).inserted }
                if needs[installation.id] != nil, !installation.isDemo { lost(news, installation: installation) }
                needs[installation.id] = list
                silent[installation.id] = nil
            } catch let error as APIError where error.status == 404 {
                // An installation from before it kept the list: what its projects say of themselves.
                needs[installation.id] = NeedsList(projects: list)
                silent[installation.id] = nil
            } catch {
                silent[installation.id] = Silence(error)
            }
            await tellOfQuestion(installation)
            let first = projects[installation.id] == nil
            projects[installation.id] = list
            for project in list {
                for service in project.preview ?? [] {
                    guard let before = seen.updateValue(service, forKey: service.id), !first, before.status != service.status, !installation.isDemo else { continue }
                    changed(service, in: project, installation: installation, since: before)
                }
            }
        }
    }

    private func forget(_ installation: UUID) {
        projects[installation] = nil
        needs[installation] = nil
        silent[installation] = nil
    }

    /// An agent of this person waits for a yes: one notification at a time, as the installation sends them.
    private func tellOfQuestion(_ installation: Installation) async {
        guard !installation.isDemo, silent[installation.id] == nil, case let ids = ApprovalNotices.waiting(in: needs[installation.id]), !ids.isSubset(of: told[installation.id] ?? []),
              PushBox.grant(for: installation.id) == nil, !Self.isQuiet(installation.id) else { return }
        let client = installation.client()
        // The list has the questions of others too, for whoever may answer them.
        guard let questions = try? await client.approvals(), let own: [SetToken] = try? await client.get("/tokens") else { return }
        let names = Set(own.map(\.name)), mine = questions.filter { $0.state == .waiting && names.contains($0.token) }
        let before = (told[installation.id] ?? []).intersection(ids)
        let question = ApprovalNotices.due(mine, told: before)
        told[installation.id] = before.union(question.map { [$0.id] } ?? [])
        guard let question else { return }
        var destination = Destination(installationID: installation.id)
        destination.address = ApprovalNotices.address(question.id)
        let words = ApprovalNotices.words(question)
        post(title: words.title, body: words.body, destination: destination)
    }

    private func changed(_ service: ServicePreview, in project: ProjectSummary, installation: Installation, since before: ServicePreview) {
        // With notifications through the relay on (ADR 0082), the installation says it itself,
        // with every kind of event chosen in Settings: this guess would say it twice.
        if PushBox.grant(for: installation.id) != nil { return }
        let asked = before.moves && !service.moves && followed.remove(service.id) != nil
        guard asked || !Self.isQuiet(installation.id) else { return }
        let destination = Destination(installationID: installation.id, projectID: project.id, serviceID: service.id, tab: .deployments)
        guard let news = service.news(since: before) else { return }
        // The list of what needs someone says why, once it has it.
        let why = news == .live ? nil : needs[installation.id]?.rows.first {
            ($0.rank == "broken" || $0.id.hasPrefix("deploy-failed:")) && $0.action.url.localizedCaseInsensitiveContains(service.id.uuidString)
        }?.detail
        post(title: "\(service.name) \(news.rawValue)", body: [why.map(Words.brief), project.name].compactMap { $0 }.joined(separator: " · "), destination: destination)
    }

    /// Tables disappeared: said by the list of what needs someone alone, no service changed with it.
    private func lost(_ rows: [NeedsList.Need], installation: Installation) {
        guard PushBox.grant(for: installation.id) == nil, !Self.isQuiet(installation.id) else { return }
        for need in rows {
            var destination = Destination(installationID: installation.id, projectID: need.projectId)
            destination.address = need.action.url
            post(title: need.says, body: [need.detail.map(Words.brief), need.where].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), destination: destination)
        }
    }

    private func post(title: String, body: String, destination: Destination) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["link": destination.url.absoluteString]
        content.threadIdentifier = destination.projectID?.uuidString ?? ""
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// How an installation is, as the bar of its window says it; nil until it was asked.
    func word(_ installation: UUID) -> Word? {
        switch silent[installation] {
        case .noAnswer: Words.needs("unknown", count: 0, broken: false)
        case .signedOut: Word("Not connected", .neutral)
        case nil: needs[installation]?.word
        }
    }

    /// Something needs someone, in any of them.
    var needsSomeone: Bool { needs.contains { silent[$0.key] == nil && $0.value.state == "needs" } }
}
