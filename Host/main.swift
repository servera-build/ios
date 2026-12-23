import Foundation

/// Servera Host (ADR 0088): the launch agent that makes this Mac a server. launchd starts it at login
/// and when the app connects to its Mach service; it answers the app over XPC and keeps the VM up.

final class HostXPC: NSObject, HostProtocol {
    func status(reply: @escaping (Data) -> Void) {
        reply((try? JSONEncoder().encode(HostService.shared.currentStatus())) ?? Data())
    }

    func setUp(_ setup: Data, reply: @escaping (String?) -> Void) {
        guard let s = try? JSONDecoder().decode(HostSetup.self, from: setup) else { return reply("The setup could not be read") }
        reply(HostService.shared.setUp(s))
    }

    func install(_ setup: Data, reply: @escaping (String?) -> Void) {
        guard let s = try? JSONDecoder().decode(HostInstall.self, from: setup) else { return reply("The setup could not be read") }
        reply(HostService.shared.install(s))
    }

    func setupToken(reply: @escaping (String?, String?) -> Void) { HostService.shared.setupToken(reply) }
    func recoveryFile(reply: @escaping (Data?, String?) -> Void) { HostService.shared.recoveryFile(reply) }
    func removeInstallation(reply: @escaping (String?) -> Void) {
        HostService.shared.unlessRefused(.remove(.installation), reply) { HostService.shared.remove(.installation) }
    }

    func removeUnread(reply: @escaping (String?) -> Void) {
        HostService.shared.unlessRefused(.removeUnread, reply) { HostService.shared.remove(.installation, unread: true) }
    }

    func look(reply: @escaping (String?) -> Void) { HostService.shared.look(reply) }
    func setRunning(_ running: Bool, reply: @escaping (String?) -> Void) {
        if running { return reply(HostService.shared.setRunning(true)) }
        HostService.shared.unlessRefused(.stop, reply) { HostService.shared.setRunning(false) }
    }

    func resize(_ size: Data, reply: @escaping (String?) -> Void) {
        guard let s = try? JSONDecoder().decode(HostSize.self, from: size) else { return reply("The size could not be read") }
        HostService.shared.unlessRefused(.resize, reply) { HostService.shared.resize(s) }
    }

    func setKeepAwake(_ on: Bool, reply: @escaping (String?) -> Void) { reply(HostService.shared.setKeepAwake(on)) }
    func setReachesHome(_ on: Bool, reply: @escaping (String?) -> Void) { HostService.shared.setReachesHome(on, reply) }
    func remove(reply: @escaping (String?) -> Void) {
        HostService.shared.unlessRefused(.remove(.node), reply) { HostService.shared.remove(.node) }
    }
}

final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // Only Servera for Mac, signed by Servera's team: the helper runs commands in its VM.
        connection.setCodeSigningRequirement(HostLink.clientRequirement)
        connection.exportedInterface = NSXPCInterface(with: HostProtocol.self)
        connection.exportedObject = HostXPC()
        connection.resume()
        return true
    }
}

let delegate = Listener()
let listener = NSXPCListener(machServiceName: HostLink.machService)
listener.delegate = delegate
listener.resume()

// At login: a Mac that serves starts its VM; then every minute, one that should run, runs.
HostService.shared.keepUp()
let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now() + 60, repeating: 60)
timer.setEventHandler { HostService.shared.keepUp() }
timer.resume()

RunLoop.main.run()
