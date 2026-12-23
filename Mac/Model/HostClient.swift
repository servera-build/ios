import Foundation
import ServiceManagement

/// The app's side of Servera Host (ADR 0088): registers its launch agent and talks to it over XPC.
/// The helper keeps the VM that makes this Mac a server; this only asks and shows.
@MainActor @Observable
final class HostClient {
    static let shared = HostClient()

    /// The helper's last answer; nil until it has answered (or while it is not registered).
    private(set) var status: HostStatus?
    private(set) var agent: SMAppService.Status = .notRegistered
    @ObservationIgnored private var connection: NSXPCConnection?

    private var service: SMAppService { .agent(plistName: HostLink.agentPlist) }

    private init() { agent = service.status }

    /// Registers the helper. False when macOS wants the person's approval in Login Items first.
    func register() throws -> Bool {
        // Read again also when macOS refuses: the status then says that it wants the person's OK.
        defer { agent = service.status }
        if service.status != .enabled { try service.register() }
        return service.status == .enabled
    }

    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }

    func unregister() async {
        renewing = false
        connection?.invalidate()
        connection = nil
        do { try await service.unregister() } catch { NSLog("Servera Host was not unregistered: \(error)") }
        agent = service.status
        status = nil
    }

    /// The helper of an earlier version was ended, and this one's is not registered yet. Kept: a Mac whose app
    /// quit in between, or that refused, would have none, and everything it serves would be down after a restart.
    private(set) var renewing: Bool {
        get { UserDefaults.standard.bool(forKey: "hostRenewing") }
        set { UserDefaults.standard.set(newValue, forKey: "hostRenewing") }
    }
    @ObservationIgnored private var replacing = false

    /// Ends the helper of an earlier version and starts this one's; what it said last stands meanwhile.
    func replace() async {
        (renewing, replacing) = (true, true)
        defer { replacing = false }
        connection?.invalidate()
        connection = nil
        do { try await service.unregister() } catch { NSLog("Servera Host was not unregistered: \(error)") }
        try? await Task.sleep(for: .seconds(1))
        renew()
    }

    private func renew() {
        do { _ = try register() } catch { NSLog("Servera Host was not registered: \(error)") }
        if [.enabled, .requiresApproval].contains(agent) { renewing = false }
    }

    /// Asks the helper where it stands (a registered helper only: asking starts it).
    func refresh() async {
        #if DEBUG
        // `-macSecond`: this Mac as a server, without the helper.
        if UserDefaults.standard.string(forKey: "macSecond") != nil {
            var made = HostStatus()
            (made.phase, made.nodeName, made.joined) = (.running, "this-mac", true)
            (agent, status) = (.enabled, made)
            return
        }
        #endif
        agent = service.status
        if renewing, !replacing { renew() }
        guard agent == .enabled else {
            status = nil
            return
        }
        let data: Data? = await call { proxy, done in proxy.status { done($0) } }
        status = data.flatMap { try? JSONDecoder().decode(HostStatus.self, from: $0) } ?? status
    }

    func setUp(_ setup: HostSetup) async -> String? {
        guard let data = try? JSONEncoder().encode(setup) else { return "The setup could not be written" }
        return await reply { proxy, done in proxy.setUp(data) { done($0) } }
    }

    func install(_ setup: HostInstall) async -> String? {
        guard let data = try? JSONEncoder().encode(setup) else { return "The setup could not be written" }
        return await reply { proxy, done in proxy.install(data) { done($0) } }
    }

    /// Has the helper look into the VM now; `refresh` then reads what it found. Why it could not, or nil.
    func look() async -> String? { await reply { proxy, done in proxy.look { done($0) } } }

    func removeInstallation() async -> String? { await reply { proxy, done in proxy.removeInstallation { done($0) } } }
    func removeUnread() async -> String? { await reply { proxy, done in proxy.removeUnread { done($0) } } }

    /// The one-time token this Mac's own installation makes its owner with.
    func setupToken() async throws -> String {
        let answer: HostAnswer<String>? = await call { proxy, done in proxy.setupToken { done(HostAnswer(value: $0, error: $1)) } }
        guard let token = answer?.value else { throw APIError(status: 0, message: answer?.error ?? "Servera Host did not answer") }
        return token
    }

    func recoveryFile() async -> Data? {
        let answer: HostAnswer<Data>? = await call { proxy, done in proxy.recoveryFile { done(HostAnswer(value: $0, error: $1)) } }
        return answer?.value
    }

    func setRunning(_ on: Bool) async -> String? { await reply { proxy, done in proxy.setRunning(on) { done($0) } } }
    func resize(_ size: HostSize) async -> String? {
        guard let data = try? JSONEncoder().encode(size) else { return "The size could not be written" }
        return await reply { proxy, done in proxy.resize(data) { done($0) } }
    }
    func setKeepAwake(_ on: Bool) async -> String? { await reply { proxy, done in proxy.setKeepAwake(on) { done($0) } } }
    func setReachesHome(_ on: Bool) async -> String? { await reply { proxy, done in proxy.setReachesHome(on) { done($0) } } }
    /// `anyway`: the person knows that this app may lose its way to the installation with it.
    func remove(anyway: Bool = false) async -> String? {
        // The way this app itself takes to an installation that moved may lead through this VM.
        if !anyway { do { try await MacHome.shared.letGo() } catch { return error.localizedDescription } }
        return await reply { proxy, done in proxy.remove { done($0) } }
    }

    // MARK: - XPC

    private func reply(_ body: @escaping (HostProtocol, @escaping (String?) -> Void) -> Void) async -> String? {
        let answer: String?? = await call(body)
        switch answer {
        case .none: return "Servera Host did not answer"
        case .some(let error): return error
        }
    }

    /// One call to the helper; nil when it could not be reached.
    private func call<T: Sendable>(_ body: @escaping (HostProtocol, @escaping (T) -> Void) -> Void) async -> T? {
        let connection = connect()
        return await withCheckedContinuation { (cont: CheckedContinuation<T?, Never>) in
            let once = Once()
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
                if once.take() { cont.resume(returning: nil) }
            }
            guard let host = proxy as? HostProtocol else {
                if once.take() { cont.resume(returning: nil) }
                return
            }
            body(host) { value in
                if once.take() { cont.resume(returning: value) }
            }
        }
    }

    private func connect() -> NSXPCConnection {
        if let connection { return connection }
        let c = NSXPCConnection(machServiceName: HostLink.machService)
        c.remoteObjectInterface = NSXPCInterface(with: HostProtocol.self)
        c.invalidationHandler = { [weak self] in Task { @MainActor in self?.connection = nil } }
        c.interruptionHandler = { [weak self] in Task { @MainActor in self?.connection = nil } }
        c.resume()
        connection = c
        return c
    }
}

private struct HostAnswer<T: Sendable>: Sendable {
    let value: T?
    let error: String?
}

/// Resumes a continuation once, whichever of the reply and the error handler comes first.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func take() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

extension HostClient {
    /// This Mac's name as a server: "Tayfun's Mac Studio" → "tayfuns-mac-studio".
    static var defaultNodeName: String {
        let raw = Host.current().localizedName ?? "mac"
        let folded = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
            .replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
        var out = ""
        for ch in folded {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { out.append(ch) } else if !out.hasSuffix("-") { out.append("-") }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String((trimmed.isEmpty ? "mac" : trimmed).prefix(63))
    }

    /// What a server on this Mac may use unless it is said otherwise: half its cores and a quarter of
    /// its memory, so the Mac stays pleasant to work on.
    static var share: HostSize { HostSize(cpus: max(2, cores / 2), memoryGB: min(16, max(4, memoryGB / 4)), diskGB: 100) }
    static var cores: Int { ProcessInfo.processInfo.activeProcessorCount }
    static var memoryGB: Int { Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) }
}

/// Why the helper did not do what it was asked.
struct HostError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
