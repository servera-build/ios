import Foundation
import IOKit.pwr_mgt

/// Servera Host's work (ADR 0088): a Linux VM, run with the Lima bundled in the app, joined to an
/// installation as a server behind a router, started at login and kept from idle sleep while it serves.
/// One VM, `vm`, in the helper's container. Steps run one at a time on `queue`; the status is read and
/// written under `lock`, so the app can ask for it while a step runs for minutes.
final class HostService: @unchecked Sendable {
    static let shared = HostService()

    private let queue = DispatchQueue(label: "build.servera.vm.work")
    private let lock = NSLock()
    /// Lima's home, in the helper's container: inside the sandbox it may bind Unix sockets only
    /// there. A socket path may not pass 104 bytes, ssh's control socket with its 17-byte suffix the
    /// longest (<home>/vm/ssh.sock.XXXXXXXXXXXXXXXX): the container itself when lima/ would pass it.
    private let home: URL = {
        let data = FileManager.default.homeDirectoryForCurrentUser
        let lima = data.appendingPathComponent("lima")
        return lima.path.utf8.count + "/vm/ssh.sock.1234567890123456".utf8.count < 104 ? lima : data
    }()
    private var statePath: URL { home.appendingPathComponent("state.json") }
    private let vm = "vm"
    private var status = HostStatus()
    /// Whether the person wants the VM running (Start / Stop); kept with the setup.
    private var wanted = false
    private var assertion: IOPMAssertionID = 0
    private var busy = false

    /// limactl, in the app bundle next to this helper: Contents/MacOS/ServeraHost → Contents/Resources/lima,
    /// with Lima's templates and guest agents in its share/lima (data, which Contents/Helpers may not hold).
    private var limactl: URL {
        Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/lima/bin/limactl")
    }

    private struct Saved: Codable {
        var status: HostStatus
        var wanted: Bool
    }

    private init() {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: statePath), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            status = saved.status
            wanted = saved.wanted
        }
        status.version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        status.log = []
        // A step the helper did not finish (it quit, or the Mac restarted): setting up is asked for
        // again; starting and stopping are settled by keepUp, from what the VM is doing.
        switch status.phase {
        case .creating, .joining:
            status.phase = .failed
            status.detail = "Setting up was interrupted"
        case .removing:
            status.phase = .failed
            status.detail = "Removing was interrupted"
        case .starting, .stopping:
            status.phase = .stopped
        default:
            break
        }
    }

    // MARK: - Requests (from XPC)

    func currentStatus() -> HostStatus { locked { status } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    func setUp(_ setup: HostSetup) -> String? {
        locked {
            if busy { return "Servera Host is busy with another step" }
            if status.phase != .none && status.phase != .failed { return "This Mac is already a server of \(status.installationURL ?? "an installation")" }
            status.installationURL = setup.installationURL
            status.nodeID = setup.nodeID
            status.nodeName = setup.nodeName
            status.cpus = setup.cpus
            status.memoryGB = setup.memoryGB
            status.diskGB = setup.diskGB
            status.keepAwake = setup.keepAwake
            wanted = true
            busy = true
            // A first setup starts from a new VM, made with the resources asked for; trying again after
            // a failure keeps the one it made.
            let fresh = status.phase == .none
            beginLocked(.starting, "Setting up")
            queue.async { self.runSetUp(joinCommand: setup.joinCommand, fresh: fresh) }
            return nil
        }
    }

    func setRunning(_ running: Bool) -> String? {
        locked {
            if busy { return "Servera Host is busy with another step" }
            guard status.nodeID != nil, status.phase != .none else { return "This Mac is not a server" }
            wanted = running
            busy = true
            beginLocked(running ? .starting : .stopping, running ? "Starting the VM" : "Stopping the VM")
            queue.async {
                defer { self.locked { self.busy = false } }
                if running { self.start() } else { self.stop() }
            }
            return nil
        }
    }

    func setKeepAwake(_ on: Bool) -> String? {
        locked {
            status.keepAwake = on
            saveLocked()
        }
        queue.async { self.applyAssertion() }
        return nil
    }

    func remove() -> String? {
        locked {
            if busy { return "Servera Host is busy with another step" }
            busy = true
            // Already removing when the call returns: the app waits for it to be done.
            beginLocked(.removing, "Removing the VM")
            queue.async {
                defer { self.locked { self.busy = false } }
                guard self.powerOff() else { return self.fail("The VM did not stop") }
                _ = self.lima(["delete", "--force", self.vm])
                // And the Ubuntu image it was made from: nothing of the server is left.
                _ = self.lima(["prune"])
                self.locked {
                    self.wanted = false
                    self.status = HostStatus(version: self.status.version)
                    self.saveLocked()
                }
                self.applyAssertion()
            }
            return nil
        }
    }

    // MARK: - Login and watching

    /// At login, and every minute: a VM that should run, runs, and one that should not, does not.
    func keepUp() {
        queue.async {
            let go = self.locked { () -> Bool in
                guard !self.busy, [.running, .stopped].contains(self.status.phase), self.status.nodeID != nil else { return false }
                self.busy = true
                return true
            }
            guard go else {
                self.applyAssertion()
                return
            }
            defer { self.locked { self.busy = false } }
            let (wanted, phase) = self.locked { (self.wanted, self.status.phase) }
            switch (wanted, self.vmRunning()) {
            case (true, true):
                if phase != .running { self.set(.running, "Serving") }
            case (true, false):
                self.start()
            case (false, true):
                self.stop()
            case (false, false):
                if phase != .stopped { self.set(.stopped, "Stopped: its services are down until it starts again") }
            }
            self.applyAssertion()
        }
    }

    // MARK: - Steps (on the queue)

    private func runSetUp(joinCommand: String, fresh: Bool) {
        defer { locked { busy = false } }
        if fresh && vmExists() {
            set(.removing, "Removing an earlier VM")
            guard powerOff() else { return fail("An earlier VM did not stop") }
            _ = lima(["delete", "--force", vm])
        }
        if !vmExists() {
            set(.creating, "Creating the VM (the first time, Ubuntu is downloaded)")
            let st = currentStatus()
            let spec = """
            base: template:ubuntu-24.04
            cpus: \(st.cpus ?? 4)
            memory: "\(st.memoryGB ?? 8)GiB"
            disk: "\(st.diskGB ?? 100)GiB"
            vmType: vz
            # Nothing of the Mac is shared with the VM, and nothing reaches it from outside (ADR 0085).
            mounts: []
            containerd:
              system: false
              user: false
            portForwards:
              - guestPortRange: [1, 65535]
                ignore: true
            """ + (Self.devHost(joinCommand).map {
                // A development installation at *.localhost is the Mac itself: Lima's resolver
                // answers its name for the VM and its containers.
                "\nhostResolver:\n  hosts:\n    \($0): host.lima.internal\n"
            } ?? "")
            let specURL = home.appendingPathComponent("servera.yaml")
            try? spec.write(to: specURL, atomically: true, encoding: .utf8)
            guard lima(["create", "--name", vm, "--tty=false", specURL.path]) == 0 else {
                return fail("The VM could not be created")
            }
        }
        set(.starting, "Starting the VM")
        guard vmRunning() || lima(["start", vm, "--tty=false"]) == 0 else { return fail("The VM did not start") }
        set(.joining, "Installing Servera in the VM and joining \(currentStatus().installationURL ?? "the installation")")
        guard lima(["shell", vm, "--", "bash", "-c", Self.inVM(joinCommand)]) == 0 else {
            return fail("Joining the installation failed")
        }
        locked { status.joined = true }
        set(.running, "Serving")
        applyAssertion()
    }

    private func start() {
        set(.starting, "Starting the VM")
        guard vmRunning() || lima(["start", vm, "--tty=false"]) == 0 else { return fail("The VM did not start") }
        set(.running, "Serving")
        applyAssertion()
    }

    private func stop() {
        set(.stopping, "Stopping the VM")
        guard powerOff() else { return fail("The VM did not stop") }
        set(.stopped, "Stopped: its services are down until it starts again")
        applyAssertion()
    }

    /// Shuts the VM down from inside. A sandboxed helper may not signal what an earlier run of
    /// itself started (after a crash, an update, a restart of the helper), and limactl stops a VM
    /// by signalling its host agent; a VM powered off from inside stops its host agent itself.
    /// Docker goes first: the daemon stops its containers within its own timeouts and, unlike
    /// `docker stop`, leaves them to start again with it.
    private func powerOff() -> Bool {
        guard vmRunning() else { return true }
        _ = lima(["shell", vm, "--", "sudo", "bash", "-c",
                  "timeout 60 systemctl stop docker.socket docker.service; systemctl poweroff"])
        for _ in 0..<90 {
            if !vmRunning() { return true }
            Thread.sleep(forTimeInterval: 2)
        }
        // Still up: limactl's own way, which works when this run of the helper started it.
        _ = lima(["stop", "--force", vm])
        return !vmRunning()
    }

    /// A development installation at *.localhost is the Mac itself: the VM reaches it at
    /// host.lima.internal.
    static func devHost(_ joinCommand: String) -> String? {
        joinCommand.firstMatch(of: /https?:\/\/([a-z0-9.-]+\.localhost)/).map { String($0.1) }
    }

    static func inVM(_ joinCommand: String) -> String {
        // limactl shell keeps the helper's working directory (/), where the join command's
        // install.sh cannot be written.
        var script = "set -e\ncd \"$HOME\"\n"
        if let host = devHost(joinCommand) {
            script += "ip=$(getent hosts host.lima.internal | awk '{print $1}'); grep -q ' \(host)$' /etc/hosts || echo \"$ip \(host)\" | sudo tee -a /etc/hosts >/dev/null\n"
            // curl answers *.localhost with the loopback address itself, whatever /etc/hosts says.
            return script + joinCommand.replacingOccurrences(of: "curl -fsSL ", with: "curl -fsSL --resolve \(host):80:$ip ")
        }
        return script + joinCommand
    }

    private func vmExists() -> Bool { limaOutput(["list", "--quiet"]).split(separator: "\n").contains { $0 == vm } }

    private func vmRunning() -> Bool {
        limaOutput(["list", "--format", "{{.Status}}", vm]).trimmingCharacters(in: .whitespacesAndNewlines) == "Running"
    }

    private func fail(_ what: String) {
        let last = currentStatus().log.last(where: { !$0.isEmpty }) ?? ""
        set(.failed, last.isEmpty ? what : "\(what): \(last)")
        applyAssertion()
    }

    private func set(_ phase: HostStatus.Phase, _ detail: String) {
        locked {
            status.phase = phase
            status.detail = detail
            if phase != .failed { status.log = [] }
            saveLocked()
        }
    }

    /// A step's phase, set before the call that asks for it returns; the caller holds `lock`.
    private func beginLocked(_ phase: HostStatus.Phase, _ detail: String) {
        status.phase = phase
        status.detail = detail
        status.log = []
        saveLocked()
    }

    /// Writes the setup to disk; the caller holds `lock`.
    private func saveLocked() {
        let saved = Saved(status: HostStatus(phase: status.phase, detail: status.detail, log: [], installationURL: status.installationURL,
                                             nodeID: status.nodeID, nodeName: status.nodeName, cpus: status.cpus, memoryGB: status.memoryGB,
                                             diskGB: status.diskGB, keepAwake: status.keepAwake, joined: status.joined, version: status.version),
                          wanted: wanted)
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: statePath, options: .atomic) }
    }

    /// Holds a power assertion against idle sleep while the VM serves and the person wants it (ADR 0088).
    private func applyAssertion() {
        let st = currentStatus()
        let want = st.phase == .running && st.keepAwake
        if want && assertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "This Mac is a Servera server" as CFString, &assertion)
        } else if !want && assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }

    // MARK: - limactl

    @discardableResult
    private func lima(_ args: [String], quiet: Bool = false, output: ((String) -> Void)? = nil) -> Int32 {
        let p = Process()
        p.executableURL = limactl
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["LIMA_HOME"] = home.path
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
        } catch {
            appendLog("could not run limactl: \(error.localizedDescription)")
            return -1
        }
        // Read on this thread until limactl closes its output: its lines as they come.
        let handle = pipe.fileHandleForReading
        var buffer = Data()
        let emit = { (line: String) in
            if let output { output(line) } else if !quiet { self.appendLog(line) }
        }
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: 0x0A) {
                emit(String(decoding: buffer[..<nl], as: UTF8.self))
                buffer.removeSubrange(...nl)
            }
        }
        if !buffer.isEmpty { emit(String(decoding: buffer, as: UTF8.self)) }
        p.waitUntilExit()
        return p.terminationStatus
    }

    private func limaOutput(_ args: [String]) -> String {
        var lines: [String] = []
        lima(args, quiet: true) { lines.append($0) }
        return lines.joined(separator: "\n")
    }

    /// Keeps the last lines a step printed, without Lima's log prefixes.
    private func appendLog(_ raw: String) {
        var line = raw
        if let m = raw.firstMatch(of: /msg="((?:[^"\\]|\\.)*)"/) { line = String(m.1).replacingOccurrences(of: "\\\"", with: "\"") }
        line = line.replacing(/\u{1B}\[[0-9;]*[A-Za-z]/, with: "").trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        locked {
            status.log.append(String(line.prefix(300)))
            if status.log.count > 30 { status.log.removeFirst(status.log.count - 30) }
        }
    }
}
