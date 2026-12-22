import Foundation
import Observation
import UserNotifications

/// What the Mac knows of each installation between screens, asked every 20 seconds: what needs
/// someone (GET /needs) and the projects, for the menu bar and for notifications. Where the
/// installation does not send its notifications here (ADR 0082), the Mac watches for itself and says
/// it: a deploy that went live, failed or was held back, a service that is down.
@MainActor
@Observable
final class LiveNotifier {
    static let shared = LiveNotifier()

    /// Each installation's projects and its list of what needs someone, as last asked.
    private(set) var projects: [UUID: [ProjectSummary]] = [:]
    private(set) var needs: [UUID: NeedsList] = [:]
    /// The installations that gave no answer last time.
    private(set) var unanswered: Set<UUID> = []

    private(set) var authorization: UNAuthorizationStatus = .notDetermined

    @ObservationIgnored private var statuses: [UUID: String] = [:]
    /// Services with a deploy that was started here.
    @ObservationIgnored private var followed: Set<UUID> = []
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
        for installation in installations() {
            // This Mac's own answers only while its VM runs; what is at its port otherwise is not it.
            guard installation.local == nil || MacHome.shared.running else {
                projects[installation.id] = nil
                needs[installation.id] = nil
                unanswered.remove(installation.id)
                continue
            }
            let client = installation.client()
            guard let list: [ProjectSummary] = try? await client.get("/projects") else {
                unanswered.insert(installation.id)
                continue
            }
            do {
                needs[installation.id] = try await client.get("/needs") as NeedsList
                unanswered.remove(installation.id)
            } catch let error as APIError where error.status == 404 {
                // An installation from before it kept the list: what its projects say of themselves.
                needs[installation.id] = NeedsList(projects: list)
                unanswered.remove(installation.id)
            } catch {
                unanswered.insert(installation.id)
            }
            let first = projects[installation.id] == nil
            projects[installation.id] = list
            for project in list {
                for service in project.preview ?? [] {
                    let now = service.status ?? ""
                    let before = statuses[service.id]
                    statuses[service.id] = now
                    guard !first, let before, before != now, !installation.isDemo else { continue }
                    changed(service, in: project, installation: installation, from: before, to: now)
                }
            }
        }
    }

    private static let moving: Set<String> = ["waiting", "moving", "queued", "building", "deploying"]

    private func changed(_ service: ServicePreview, in project: ProjectSummary, installation: Installation, from before: String, to now: String) {
        // With notifications through the relay on (ADR 0082), the installation says it itself,
        // with every kind of event chosen in Settings: this guess would say it twice.
        if PushBox.grant(for: installation.id) != nil { return }
        let ended = Self.moving.contains(before) && !Self.moving.contains(now)
        let asked = ended && followed.remove(service.id) != nil
        guard asked || !Self.isQuiet(installation.id) else { return }
        let destination = Destination(installationID: installation.id, projectID: project.id, serviceID: service.id, tab: .deployments)
        guard let title = Self.said(of: service, ended: ended, now: now) else { return }
        // The list of what needs someone says why, once it has it.
        let why = title == "\(service.name) is live" ? nil : needs[installation.id]?.rows.first {
            ($0.rank == "broken" || $0.id.hasPrefix("deploy-failed:")) && $0.action.url.localizedCaseInsensitiveContains(service.id.uuidString)
        }?.detail
        post(title: title, body: [why.map(Words.brief), project.name].compactMap { $0 }.joined(separator: " · "), destination: destination)
    }

    /// What became of a service. One whose new version failed or was held back is online all the same, with
    /// the version before it.
    private static func said(of service: ServicePreview, ended: Bool, now: String) -> String? {
        let name = service.name
        if ended, service.state?.lastFailed == true { return service.state?.lastHeld == true ? "\(name) was held back" : "\(name) failed" }
        if ended, now == "active" { return "\(name) is live" }
        return now == "crashed" ? "\(name) is down" : now == "failed" ? "\(name) failed" : nil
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
        if unanswered.contains(installation) { return Words.needs("unknown", count: 0, broken: false) }
        return needs[installation]?.word
    }

    /// Something needs someone, in any of them.
    var needsSomeone: Bool { needs.contains { !unanswered.contains($0.key) && $0.value.state == "needs" } }
}
