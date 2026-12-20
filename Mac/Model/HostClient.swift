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
        if service.status != .enabled { try service.register() }
        agent = service.status
        return agent == .enabled
    }

    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }

    func unregister() async {
        connection?.invalidate()
        connection = nil
        try? await service.unregister()
        agent = service.status
        status = nil
    }

    /// Asks the helper where it stands (a registered helper only: asking starts it).
    func refresh() async {
        agent = service.status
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

    func setRunning(_ on: Bool) async -> String? { await reply { proxy, done in proxy.setRunning(on) { done($0) } } }
    func setKeepAwake(_ on: Bool) async -> String? { await reply { proxy, done in proxy.setKeepAwake(on) { done($0) } } }
    func remove() async -> String? { await reply { proxy, done in proxy.remove { done($0) } } }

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

    static var cores: Int { ProcessInfo.processInfo.activeProcessorCount }
    static var memoryGB: Int { Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) }
}
