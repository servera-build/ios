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
    /// The installation made here has moved to another server (ADR 0115). This Mac is a server of it, and still
    /// passes on what asks for it at this Mac's own address.
    var passesOn: Bool { status?.passesOn == true }
    /// The installation made here answers at this Mac's own address: from here, or passed on.
    var running: Bool { (passesOn || (exists && status?.installed == true)) && status?.phase == .running }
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
        guard exists || passesOn, let host = address.host(percentEncoded: false)?.lowercased(), let port = address.port else { return false }
        return (["127.0.0.1", "::1", "[::1]", "localhost"].contains(host) || host.hasSuffix(".localhost"))
            && (port == status?.panelPort || port == status?.appsPort)
    }
    func appsPort(at address: URL) -> Int? { (exists || passesOn) && address == server ? status?.appsPort : nil }

    /// Where it stands, in a word or two.
    var stateLine: String {
        guard exists || passesOn, let status else { return "Not running" }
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
        // What is open belongs to the installation where it runs now.
        guard status?.isCopy != true else { return false }
        guard let paired else { return made && Installation.leftOpen }
        return paired.publishedURL != nil || paired.closingSince != nil
    }
    /// Taking away what is at Cloudflare, before anything is deleted.
    @ObservationIgnored private let closing = Stoppable()

    /// Deletes the installation with everything in it, and forgets it. Published, it is made private first:
    /// only the installation knows what it made at Cloudflare. `leaving` leaves that there.
    func remove(leaving: Bool = false) async throws {
        // A move may have ended since the last look, or be under way: then what is open, and the keys, are
        // the home's elsewhere.
        let seen = await host.look() == nil
        await host.refresh()
        var home: SystemHome?
        if !seen, let paired { home = await ask(paired).home }
        switch MacRemoval.of(host.status, seen: seen, home: home) {
        case .no(let why): throw HostError(message: why)
        case .server: return try await leaveMoved()
        case .installation: break
        }
        let livesOn = MacRemoval.mayLiveOn(host.status, seen: seen)
        // What runs here may pass the call on to the home there is now.
        if !leaving, !(livesOn && running) { try await closing.run { try await self.unpublish() } }
        try await takeAway(keepingKeys: livesOn) { await self.host.removeInstallation() }
    }

    /// The helper refused to remove a VM that does not say how a move ended. Kept over the dialog, whose page
    /// changes while the helper tries.
    private(set) var unread = false

    /// After `UnreadVM` or `LastWay`, and the person's word: the VM goes and the app forgets the installation,
    /// which may live on elsewhere. Its recovery keys stay for that.
    func removeAnyway() async throws {
        await host.refresh()
        let moved = passesOn
        // It may answer again: then it is removed as what it is.
        if !moved, await host.look() == nil {
            unread = false
            return try await remove()
        }
        try await takeAway(keepingKeys: true) { moved ? await self.host.remove(anyway: true) : await self.host.removeUnread() }
    }

    /// Has the helper delete the VM, waits for that, and forgets the installation.
    private func takeAway(keepingKeys: Bool, _ ask: () async -> String?) async throws {
        keepsKeys = keepingKeys
        if let why = await ask() { throw refused(why) }
        removing = true
        for _ in 0..<600 {
            await host.refresh()
            guard host.status?.phase == .removing else { break }
            try? await Task.sleep(for: .seconds(1))
        }
        guard host.status?.phase == HostStatus.Phase.none else {
            removing = false
            throw refused(host.status?.detail ?? "Servera Host did not answer")
        }
        removing = true // an answer read before the helper began may have cleared it
        await removed()
    }

    /// What the helper said against it, as an error that a second question can be asked about.
    func refused(_ why: String) -> any Error {
        guard why == HostAsk.unread else { return HostError(message: why) }
        unread = true
        return UnreadVM()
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

    /// This Mac leaves the installation that was made on it and has moved: as every server does, by the
    /// installation's list, which keeps one that still runs or holds something.
    private func leaveMoved() async throws {
        defer { poke() }
        guard let paired else { throw HostError(message: HostAsk.elsewhere) }
        let installation = try await letGo(of: paired)
        guard host.status?.nodeID != nil else { throw HostError(message: HostAsk.elsewhere) }
        try await host.leave(ServersModel.of(installation))
    }

    /// `letGo`, and the installation as it is reached from then on: its list is asked there, not through this Mac.
    func letGo(of installation: Installation) async throws -> Installation {
        try await letGo()
        guard let model, !installation.isDebug else { return installation }
        guard let now = model.installations.first(where: { $0.id == installation.id }) else { throw HostError(message: HostAsk.elsewhere) }
        return now
    }

    /// Before the VM goes: this app must not need it any more to reach the installation. Where that cannot be
    /// told, the person decides (`LastWay`): an installation that is gone does not hold this Mac.
    func letGo() async throws {
        guard passesOn, let paired else { return }
        switch await follow(paired) {
        case .itself: return
        case .thisMac: throw HostError(message: "This Mac is still the way to Servera: its own address does not lead to its new server yet. Try again later.")
        case .unknown: throw LastWay()
        }
    }

    /// Ends serving another installation, whatever that one still thinks: its VM goes, and this Mac is free.
    func leaveElsewhere() async throws {
        if passesOn, paired != nil { return try await leaveMoved() }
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

    /// The recovery keys outlive what is being removed. Kept like `removing`, for the same reason.
    @ObservationIgnored private var keepsKeys: Bool {
        get { UserDefaults.standard.bool(forKey: "thisMacKeepsKeys") }
        set { UserDefaults.standard.set(newValue, forKey: "thisMacKeepsKeys") }
    }

    /// Nothing is left of the installation: the app forgets it, and the helper has nothing to do at login.
    private func removed() async {
        guard removing else { return }
        removing = false
        account = nil
        needsOwner = nil
        failure = nil
        asked = false
        unread = false
        if let paired {
            if !keepsKeys { Keychain.deleteRecovery(for: paired.id) }
            model?.forget(paired.id)
        }
        keepsKeys = false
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
        if unread, host.status?.unsettled != true { unread = false }
        if removing, !asked, let phase = host.status?.phase, phase != .removing {
            if phase == .none { await removed() } else { removing = false }
        }
        if asked, host.agent == .enabled { await begin() }
        if passesOn, let paired, Date.now >= nextFollow, !inHand {
            nextFollow = .now + 30
            if await follow(paired) == .itself { return }
        }
        guard running, let server, let appsPort = status?.appsPort else { return }
        if let paired {
            needsOwner = false
            account = nil
            model?.moveLocal(paired.id, server: server, appsPort: appsPort)
            if exists, !Keychain.hasRecovery(for: paired.id), let file = await host.recoveryFile() { Keychain.saveRecovery(file, for: paired.id) }
            return
        }
        guard exists else { return }
        if needsOwner == nil || account != nil { needsOwner = try? await MacSignIn.needsOwner(server) }
        if let account, failure == nil, !connecting { await connect(server: server, appsPort: appsPort, account: account) }
    }

    // MARK: - After a move of the home (ADR 0115)

    @ObservationIgnored private var nextFollow = Date.distantPast

    /// Something is typed or open that a page made anew would lose: the app goes to the new address after it.
    private var inHand: Bool {
        guard DataDesk.waiting == 0 else { return true }
        guard let route = MacWindows.shared.front?.route else { return false }
        return route.isBusy || MacWindows.shared.hasSheet(route)
    }

    /// Where the installation says its home is. Not asked at a port that may be another program's by now.
    private func ask(_ paired: Installation) async -> HomeWord {
        running && paired.server == server ? await paired.askHome() : .silent
    }

    /// Goes on at the installation's address on its new server, once that answers there and knows this app.
    /// Until then the app stays at this Mac's own address, which passes everything on. Says which it is.
    private func follow(_ paired: Installation) async -> HomeWay {
        let word = await ask(paired)
        guard let url = HomeFollowing.next(paired, helper: status, word: word), await HomeFollowing.answers(url, as: paired) else { return .left(by: word) }
        // Forgotten, or gone there, while that was asked.
        guard let model, model.installations.contains(where: { $0.id == paired.id && $0.local != nil }) else { return .thisMac }
        let front = MacWindows.shared.front
        var place = front?.session?.installation.id == paired.id ? front?.route?.place : nil
        model.leaveHome(paired.id, for: url)
        // The window is made anew, and shows what it did. This Mac has its place among the servers now.
        if place?.pane == .thisMac { place = Place(home: .servers) }
        if model.currentID == paired.id, let place, place.question == nil { model.open(place, on: paired.id) }
        LiveNotifier.shared.poke()
        return .itself
    }

    /// The app was updated, and the helper of before still serves this Mac.
    private var outdated: Bool {
        guard let status = host.status, !renewed else { return false }
        return !status.version.isEmpty && status.version != Self.version && status.phase != .none
    }

    /// It is replaced by this version's as soon as it has settled. What it serves goes on: the VM is a
    /// process of its own, and the new helper finds it.
    private func renewHelper() async {
        // Not in the middle of a move: the helper keeps the Mac awake for it.
        guard outdated, host.status?.moving != true, let phase = host.status?.phase, [.running, .stopped].contains(phase) else { return }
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
