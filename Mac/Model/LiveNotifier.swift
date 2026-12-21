import Foundation
import Observation
import UserNotifications

/// What the Mac knows of each installation between screens: its projects as GET /projects gives
/// them, asked every 20 seconds, for the menu bar's status and for notifications. The iPhone hears
/// of a failed deploy through Apple's push service; the Mac watches for itself and says so with a
/// local notification: a deploy that went live or failed, a service that crashed.
@MainActor
@Observable
final class LiveNotifier {
    static let shared = LiveNotifier()

    /// Each installation's projects, as last asked.
    private(set) var projects: [UUID: [ProjectSummary]] = [:]
    private(set) var checkedAt: [UUID: Date] = [:]

    /// Notifications on this Mac: deploys that finish, and services that fail.
    var notifyDeploys: Bool {
        didSet { UserDefaults.standard.set(notifyDeploys, forKey: "notify.deploys") }
    }
    var notifyFailures: Bool {
        didSet { UserDefaults.standard.set(notifyFailures, forKey: "notify.failures") }
    }
    private(set) var authorization: UNAuthorizationStatus = .notDetermined

    @ObservationIgnored private var statuses: [UUID: String] = [:]
    @ObservationIgnored private var followed: Set<UUID> = []
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var installations: () -> [Installation] = { [] }
    @ObservationIgnored private var wake = AsyncStream<Void>.makeStream()

    private init() {
        notifyDeploys = UserDefaults.standard.object(forKey: "notify.deploys") as? Bool ?? true
        notifyFailures = UserDefaults.standard.object(forKey: "notify.failures") as? Bool ?? true
    }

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
        Task {
            await refreshAuthorization()
            // Ask once, when there is something to tell: an installation is paired.
            if authorization == .notDetermined, !installations().isEmpty { await ask() }
        }
    }

    /// Looks again at once: a deploy was just started, or an installation was added.
    func poke() { wake.continuation.yield() }

    /// A deploy started on this Mac: say when it ends, even if notifications for deploys are off.
    func follow(_ deploymentID: UUID, service: String, installation: Installation) {
        followed.insert(deploymentID)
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
        let wake = self.wake.stream
        await withTaskGroup(of: Void.self) { group in
            group.addTask { try? await Task.sleep(for: .seconds(20)) }
            group.addTask { for await _ in wake { break } }
            _ = await group.next()
            group.cancelAll()
        }
        try? await Task.sleep(for: .milliseconds(500))
    }

    private func check() async {
        for installation in installations() {
            // This Mac's own answers only while its VM runs; what is at its port otherwise is not it.
            guard installation.local == nil || MacHome.shared.running else {
                projects[installation.id] = nil
                checkedAt[installation.id] = nil
                continue
            }
            guard let rows: [HomeProjectRow] = try? await installation.client().get("/projects") else { continue }
            let list = rows.map(\.summary)
            let first = projects[installation.id] == nil
            projects[installation.id] = list
            checkedAt[installation.id] = .now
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
        let destination = Destination(installationID: installation.id, projectID: project.id, serviceID: service.id, tab: .deployments)
        if Self.moving.contains(before), now == "active", notifyDeploys {
            post(title: "\(service.name) is live", body: "Deployed in \(project.name).", destination: destination)
        } else if ["failed", "crashed"].contains(now), notifyFailures || Self.moving.contains(before) {
            let what = now == "crashed" ? "crashed" : "failed to deploy"
            post(title: "\(service.name) \(what)", body: project.name, destination: destination, failure: true)
        }
    }

    private func post(title: String, body: String, destination: Destination, failure: Bool = false) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = failure ? .defaultCritical : .default
        content.userInfo = ["link": destination.url.absoluteString]
        content.threadIdentifier = destination.projectID?.uuidString ?? ""
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// For the menu bar: how many projects have a failing service, and how many are deploying.
    func summary(for installation: UUID) -> (failing: Int, deploying: Int, total: Int)? {
        guard let list = projects[installation] else { return nil }
        return (list.filter { $0.failing > 0 }.count, list.filter { $0.deploying > 0 }.count, list.count)
    }
}
