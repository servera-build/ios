import AppKit
import Observation
import ServiceManagement

/// Servera on this Mac (ADR 0099): makes the whole installation Servera Host runs here, its owner
/// account and this app's pairing with it, and keeps the pairing at the ports it is at. The helper
/// does the long part and outlives the app; this picks up wherever that stands.
@MainActor @Observable
final class MacHome: MacStanding {
    static let shared = MacHome()

    /// Use This Mac was asked for, and the helper has not begun yet.
    private(set) var asked = false
    /// The owner account is being made.
    private(set) var connecting = false
    /// What went wrong on the app's side: registering the helper, or the account.
    private(set) var failure: String?
    /// Whether the installation waits for its owner; nil while not known.
    private(set) var needsOwner: Bool?
    /// The person left the failure, or the unfinished setup, for the first screen.
    var dismissed = false

    /// The account's email as typed, to fill the form again after a refusal.
    private(set) var email = ""
    /// The account typed before setting up began, kept in memory only, until it is made.
    @ObservationIgnored private var account: (email: String, password: String)?
    @ObservationIgnored private var model: AppModel?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var renewed = false
    @ObservationIgnored private var silent = 0
    @ObservationIgnored private var wake: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var poked = false

    private let host = HostClient.shared
    private init() {}

    var status: HostStatus? { host.status }
    /// The helper holds, or is making, a whole installation.
    var exists: Bool { status?.mode == .installation && status?.phase != HostStatus.Phase.none }
    var running: Bool { exists && status?.installed == true && status?.phase == .running }
    var made: Bool { exists && status?.installed == true }
    var paired: Installation? { model?.installations.first { $0.local != nil } }
    var connected: Bool { paired != nil }
    /// The installation elsewhere this Mac is a server of, by its address. The helper keeps that until
    /// it is removed here: a dashboard takes the server off its list and cannot reach this Mac.
    var elsewhere: String? { status?.elsewhere }

    /// Setting up needs the person's OK in Login Items first.
    var needsApproval: Bool { asked && host.agent == .requiresApproval }
    /// The helper is deleting it.
    var isRemoving: Bool { status?.phase == .removing }
    var settingUp: Bool {
        guard failure == nil else { return false }
        if asked || connecting { return true }
        guard exists, let status else { return false }
        return status.phase == .installing || (status.installed && account != nil && paired == nil && status.phase != .failed)
    }
    /// Setting up stopped: the helper's step, or the app's own.
    var stopped: Bool { failure != nil || (exists && status?.installed == false && status?.phase == .failed && !asked) }

    /// Where the dashboard and the API answer on this Mac.
    var server: URL? { status?.panelPort.flatMap { URL(string: "http://127.0.0.1:\($0)") } }
    /// Whether an address someone typed is this Mac's own installation, by whatever name of this Mac:
    /// signed in to as if it were elsewhere, the app would not guard its ports.
    func isOwn(_ address: URL) -> Bool {
        guard exists, let host = address.host(percentEncoded: false)?.lowercased(), let port = address.port else { return false }
        return (["127.0.0.1", "::1", "[::1]", "localhost"].contains(host) || host.hasSuffix(".localhost"))
            && (port == status?.panelPort || port == status?.appsPort)
    }
    func appsPort(at address: URL) -> Int? { exists && address == server ? status?.appsPort : nil }

    /// Where it stands, in a word or two.
    var stateLine: String {
        guard exists, let status else { return "Not running" }
        return switch status.phase {
        case .running: "Online"
        case .starting, .installing, .creating, .joining: "Starting"
        case .stopping: "Stopping"
        case .removing: "Removing"
        case .stopped, .failed, .none: "Stopped"
        }
    }

    // MARK: - Asking

    func start(model: AppModel) {
        guard loop == nil else { return }
        self.model = model
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                await self.pause()
            }
        }
    }

    /// Set Up This Mac, with the account to make once it runs.
    func setUp(email: String, password: String) {
        account = (email, password)
        self.email = email
        go()
    }

    func tryAgain() { go() }

    private func go() {
        failure = nil
        dismissed = false
        renewed = false
        silent = 0
        if status?.installed != true || !exists {
            asked = true
            removing = false
            register()
        }
        poke()
    }

    /// Back to the first screen from a failure; what the helper made stays for the next try.
    func leave() {
        failure = nil
        asked = false
        dismissed = true
    }

    /// Registers the helper; macOS may want the person's OK first, which `needsApproval` then says.
    func register() {
        do {
            _ = try host.register()
        } catch {
            // Refused or not yet allowed both throw: the status says which.
            guard host.agent != .requiresApproval else { return }
            asked = false
            failure = "Servera could not register its helper: \(error.localizedDescription)."
        }
    }

    func setRunning(_ on: Bool) async -> String? {
        let error = await host.setRunning(on)
        await host.refresh()
        poke()
        return error
    }

    /// It may be open to the internet, or have something at Cloudflare still: removing it closes that first.
    /// Nobody signed in here, it is what the last one saw.
    var isPublished: Bool {
        guard let paired else { return made && Installation.leftOpen }
        return paired.publishedURL != nil || paired.closingSince != nil
    }
    /// Taking away what is at Cloudflare, before anything is deleted.
    @ObservationIgnored private let closing = Stoppable()

    /// Deletes the installation with everything in it, and forgets it. Published, it is made private first:
    /// only the installation knows what it made at Cloudflare. `leaving` leaves that there.
    func remove(leaving: Bool = false) async throws {
        if !leaving { try await closing.run { try await self.unpublish() } }
        if let error = await host.removeInstallation() { throw HostError(message: error) }
        removing = true
        for _ in 0..<600 {
            await host.refresh()
            guard host.status?.phase == .removing else { break }
            try? await Task.sleep(for: .seconds(1))
        }
        guard host.status?.phase == HostStatus.Phase.none else {
            removing = false
            throw HostError(message: host.status?.detail ?? "Servera Host did not answer")
        }
        removing = true // an answer read before the helper began may have cleared it
        await removed()
    }

    /// Not removed after all, while nothing is deleted yet. What was closed until then stays closed.
    func keep() { closing.stop() }

    private func unpublish() async throws {
        #if DEBUG
        // `-macLeftover "why"`: what Remove says when something would stay at Cloudflare.
        if let why = UserDefaults.standard.string(forKey: "macLeftover") { throw StillPublished(why: why) }
        #endif
        guard let paired else {
            if isPublished { throw StillPublished(why: "Nobody is signed in to it here. Sign in first, and it takes everything away itself.") }
            return
        }
        guard running else {
            if isPublished { throw StillPublished(why: "Servera is not running. Start it, and it takes everything away itself.") }
            return
        }
        let client = paired.client()
        try await Unpublishing(state: { try await client.get("/settings/publish") }, stop: {
            try await client.post("/settings/publish/stop")
            // Private from here on, whatever becomes of the removal.
            (paired.publishedURL, paired.closingSince) = (nil, .now)
        }).run(known: isPublished)
        (paired.publishedURL, paired.closingSince) = (nil, nil)
    }

    /// Ends serving another installation, whatever that one still thinks: its VM goes, and this Mac is free.
    func leaveElsewhere() async throws {
        defer { poke() }
        // One the app is signed in to is asked first: it keeps a server that still runs or holds
        // something. One that does not answer, or lets this app do nothing, does not hold this Mac.
        if let status = host.status, status.installationURL != nil, let id = status.nodeID,
           let installation = model?.installations.first(where: { !$0.isDemo && $0.local == nil && status.serves($0) }) {
            let servers = ServersModel.of(installation)
            do { try await servers.client.delete("/nodes/\(id.uuidString)") } catch let error as APIError where error.status == 409 { throw error } catch {}
            Task { await servers.load() }
        }
        try await host.leave(nil)
    }

    /// Remove was asked for and the helper is still registered. Kept, for an app that is closed while
    /// the helper deletes: the next start finishes what is left.
    @ObservationIgnored private var removing: Bool {
        get { UserDefaults.standard.bool(forKey: "thisMacRemoving") }
        set { UserDefaults.standard.set(newValue, forKey: "thisMacRemoving") }
    }

    /// Nothing is left of the installation: the app forgets it, and the helper has nothing to do at login.
    private func removed() async {
        guard removing else { return }
        removing = false
        account = nil
        needsOwner = nil
        failure = nil
        asked = false
        if let paired {
            Keychain.deleteRecovery(for: paired.id)
            model?.forget(paired.id)
        }
        Installation.forgetOpen()
        await host.unregister()
    }

    // MARK: - Following

    private func poke() {
        if wake == nil { poked = true }
        wake?.resume()
        wake = nil
    }

    private func pause() async {
        let quick = settingUp || needsApproval || isRemoving || (exists && [.starting, .stopping].contains(status?.phase ?? .none))
        // A Mac that runs none has nothing to follow until it is asked to.
        let idle = !quick && !exists && paired == nil && !asked && !host.renewing && !outdated
        if poked {
            poked = false
            return
        }
        await withCheckedContinuation { cont in
            wake = cont
            guard !idle else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(quick ? 1 : 5))
                self?.wake?.resume()
                self?.wake = nil
            }
        }
    }

    private func tick() async {
        await host.refresh()
        await renewHelper()
        if removing, !asked, let phase = host.status?.phase, phase != .removing {
            if phase == .none { await removed() } else { removing = false }
        }
        if asked, host.agent == .enabled { await begin() }
        guard running, let server, let appsPort = status?.appsPort else { return }
        if let paired {
            needsOwner = false
            account = nil
            model?.moveLocal(paired.id, server: server, appsPort: appsPort)
            if !Keychain.hasRecovery(for: paired.id), let file = await host.recoveryFile() { Keychain.saveRecovery(file, for: paired.id) }
            return
        }
        if needsOwner == nil || account != nil { needsOwner = try? await MacSignIn.needsOwner(server) }
        if let account, failure == nil, !connecting { await connect(server: server, appsPort: appsPort, account: account) }
    }

    /// The app was updated, and the helper of before still serves this Mac.
    private var outdated: Bool {
        guard let status = host.status, !renewed else { return false }
        return !status.version.isEmpty && status.version != Self.version && status.phase != .none
    }

    /// It is replaced by this version's as soon as it has settled. What it serves goes on: the VM is a
    /// process of its own, and the new helper finds it.
    private func renewHelper() async {
        guard outdated, let phase = host.status?.phase, [.running, .stopped].contains(phase) else { return }
        renewed = true
        await host.replace()
        await host.refresh()
    }

    private func begin() async {
        guard let status = host.status else {
            silent += 1
            if silent > 20 { stop("Servera’s helper did not answer.") }
            return
        }
        // A helper from before an update still runs: one that serves nothing is replaced.
        if status.version != Self.version, status.phase == .none, !renewed {
            renewed = true
            await host.unregister()
            try? await Task.sleep(for: .seconds(1))
            return register()
        }
        // The entrance says so, with the way out of it.
        if status.elsewhere != nil {
            asked = false
            account = nil
            return
        }
        if status.mode == .installation, status.installed || status.phase == .installing {
            asked = false
            return
        }
        let share = HostClient.share
        var setup = HostInstall(nodeName: HostClient.defaultNodeName, cpus: share.cpus, memoryGB: share.memoryGB, diskGB: share.diskGB, keepAwake: true)
        #if DEBUG
        setup.dev = MacDebug.install
        #endif
        if let error = await host.install(setup) { return stop(error) }
        await host.refresh()
        asked = false
    }

    private func stop(_ why: String) {
        asked = false
        failure = why.hasSuffix(".") ? why : why + "."
    }

    /// The owner account, then this app's pairing. An account made by a try that was cut off is
    /// signed in to instead.
    private func connect(server: URL, appsPort: Int, account: (email: String, password: String)) async {
        connecting = true
        defer { connecting = false }
        do {
            let link: PairingLink
            if needsOwner == false {
                link = try await signIn(server, account)
            } else {
                do {
                    link = try await MacSignIn.createOwner(server: server, token: host.setupToken(), email: account.email, password: account.password)
                } catch let error as APIError where error.status == 409 {
                    link = try await signIn(server, account)
                }
            }
            // Someone at work in another installation meanwhile stays there.
            try await model?.pair(link, appsPort: appsPort, select: model?.current == nil)
            self.account = nil
            needsOwner = false
        } catch {
            // Refused as typed: trying again starts from the form.
            if let error = error as? APIError, (400..<500).contains(error.status) { self.account = nil }
            failure = error.localizedDescription
        }
    }

    private func signIn(_ server: URL, _ account: (email: String, password: String)) async throws -> PairingLink {
        guard case .paired(let link) = try await MacSignIn.start(server: server, email: account.email, password: account.password) else {
            self.account = nil // it has a second step: the sign-in form asks for the code
            throw APIError(status: 0, message: "Servera on this Mac has an account already. Sign in to it.")
        }
        return link
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
}
