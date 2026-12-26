import Foundation
import IOKit.pwr_mgt

/// Servera Host's work (ADR 0088): a Linux VM, run with the Lima bundled in the app, joined to an
/// installation as a server behind a router or holding a whole installation (ADR 0099), started at
/// login and kept from idle sleep while it serves.
/// One VM, `vm`, in the helper's container. Steps run one at a time on `queue`; the status is read and
/// written under `lock`, so the app can ask for it while a step runs for minutes.
final class HostService: @unchecked Sendable {
    static let shared = HostService()

    let queue = DispatchQueue(label: "build.servera.vm.work")
    private let lock = NSLock()
    /// Lima's home, in the helper's container: inside the sandbox it may bind Unix sockets only
    /// there. A socket path may not pass 104 bytes, ssh's control socket with its 17-byte suffix the
    /// longest (<home>/vm/ssh.sock.XXXXXXXXXXXXXXXX): the container itself when lima/ would pass it.
    let home: URL = {
        let data = FileManager.default.homeDirectoryForCurrentUser
        let lima = data.appendingPathComponent("lima")
        return lima.path.utf8.count + "/vm/ssh.sock.1234567890123456".utf8.count < 104 ? lima : data
    }()
    private var statePath: URL { home.appendingPathComponent("state.json") }
    let vm = "vm"
    var status = HostStatus()
    /// Whether the person wants the VM running (Start / Stop); kept with the setup.
    private var wanted = false
    private var assertion: IOPMAssertionID = 0
    var busy = false
    /// An installation that was interrupted goes on by itself, once per run of the helper.
    private var resume = false
    /// What a development build installs (HostInstall).
    var dev: HostInstall.Dev?
    /// A VM that did not start is tried again, each time after a longer pause.
    var startTries = 0
    private var nextTry = Date.distantPast
    /// What runs in the VM is kept from the Mac, or not, as the person said (HostHome); this run of the
    /// helper has seen to it.
    var homeKept = false
    /// The networks the wall was put up against, beside the private ones.
    var walledOff: [String] = []
    /// This helper made the VM for a server that joins: no need to look inside before deleting it.
    private var madeNode = false
    /// When the VM last said that Servera is on its way to another server; nil once it says it is not.
    /// Kept: a VM that was cut off in the middle has to be asked what became of it.
    var moveSeen: Date?
    /// One look into the VM at a time.
    let looks = DispatchQueue(label: "build.servera.vm.looks")

    /// limactl, in the app bundle next to this helper: Contents/MacOS/ServeraHost → Contents/Resources/lima,
    /// with Lima's templates and guest agents in its share/lima (data, which Contents/Helpers may not hold).
    var limactl: URL {
        Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/lima/bin/limactl")
    }

    private struct Saved: Codable {
        var status: HostStatus
        var wanted: Bool
        var dev: HostInstall.Dev?
        var madeNode: Bool?
        var moveSeen: Date?
    }

    private init() {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        #if DEBUG
        // A check that the VM is recognised without it (docs/mac.md).
        if ProcessInfo.processInfo.environment["SERVERA_FORGET_STATE"] != nil { try? FileManager.default.removeItem(at: statePath) }
        #endif
        let saved = (try? Data(contentsOf: statePath)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        if let saved {
            wanted = saved.wanted
            dev = saved.dev
            madeNode = saved.madeNode ?? false
            moveSeen = saved.moveSeen
        }
        // The state may be lost or of a version this one cannot read; the VM says itself that it holds
        // an installation, and is never taken for a leftover.
        let start = HostStatus.takenUp(saved?.status, mark: readMark())
        status = start.status
        if start.byMark { wanted = true }
        status.moving = nil // the first look says
        status.version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        status.log = []
        status.reachesHome = status.reachesHome ?? false
        // A step the helper did not finish (it quit, or the Mac restarted): setting up is asked for
        // again; starting and stopping are settled by keepUp, from what the VM is doing.
        switch status.phase {
        case .creating, .starting, .installing:
            if status.mode == .installation && !status.installed {
                resume = true
                status.phase = .installing
            } else if status.phase == .starting {
                status.phase = .stopped
            } else if status.phase == .creating {
                status.phase = .failed
                status.detail = "Setting up was interrupted"
            }
        case .joining:
            status.phase = .failed
            status.detail = "Setting up was interrupted"
        case .removing where !FileManager.default.fileExists(atPath: home.appendingPathComponent(vm).path):
            status = fresh() // it was gone, and only the last word is missing
            wanted = false
        case .removing:
            wanted = false
            status.phase = .failed
            status.detail = "Removing was interrupted"
        case .stopping:
            status.phase = .stopped
        default:
            break
        }
    }

    /// Not a server, as this helper says it.
    private func fresh() -> HostStatus {
        var none = HostStatus()
        (none.version, none.reachesHome) = (status.version, false)
        return none
    }

    // MARK: - Requests (from XPC)

    func currentStatus() -> HostStatus {
        locked {
            var now = status
            now.unsettled = moveSeen == nil ? nil : true
            return now
        }
    }

    func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    func setUp(_ setup: HostSetup) -> String? {
        locked {
            if busy { return "Servera Host is busy with another step" }
            if status.mode == .installation && status.phase != .none { return "This Mac runs a Servera of its own" }
            if status.phase != .none && status.phase != .failed || status.passesOn { return "This Mac is already a server of \(status.installationURL ?? "an installation")" }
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

    func install(_ setup: HostInstall) -> String? {
        locked {
            if busy { return "Servera Host is busy with another step" }
            switch (status.mode, status.phase) {
            case (_, .none):
                status = fresh()
                status.mode = .installation
                (status.nodeName, status.cpus, status.memoryGB, status.diskGB) = (setup.nodeName, setup.cpus, setup.memoryGB, setup.diskGB)
                status.keepAwake = setup.keepAwake
            case (.installation, .failed) where !status.installed:
                break // goes on where it stopped, in the VM it made
            case (.installation, _):
                return "Servera is already on this Mac"
            case (.node, _):
                return "This Mac is already a server of \(status.installationURL ?? "an installation")"
            }
            wanted = true
            busy = true
            resume = false
            beginLocked(.installing, "Setting up")
            dev = setup.dev
            queue.async { self.runInstall() }
            return nil
        }
    }

    /// Whether there is a server here to start and stop; the caller holds `lock`.
    private var madeLocked: Bool { status.mode == .installation ? status.installed : status.nodeID != nil || status.joined }

    func setRunning(_ running: Bool) -> String? {
        locked {
            if busy { return "Servera Host is busy with another step" }
            guard madeLocked, status.phase != .none else { return "This Mac is not a server" }
            wanted = running
            startTries = 0
            busy = true
            beginLocked(running ? .starting : .stopping, running ? "Starting the VM" : "Stopping the VM")
            queue.async {
                defer { self.locked { self.busy = false } }
                if running { self.start() } else { self.stop() }
            }
            return nil
        }
    }

    func resize(_ size: HostSize) -> String? {
        locked {
            if busy { return "Servera Host is busy with another step" }
            guard madeLocked, status.phase != .none, let now = status.size else { return "This Mac is not a server" }
            let mac = ProcessInfo.processInfo
            if let why = size.refusal(from: now, cores: mac.activeProcessorCount, memory: Int(mac.physicalMemory / 1_073_741_824)) { return why }
            status.sizeProblem = nil
            guard size != now else { return nil }
            busy = true
            startTries = 0
            beginLocked(.stopping, "Stopping the VM")
            queue.async {
                defer { self.locked { self.busy = false } }
                self.runResize(size)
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

    /// Deletes the VM. The caller names what it believes is in it: Remove This Mac on an installation
    /// elsewhere must never delete an installation that lives here. `unread`: the person knows that the VM does
    /// not say what became of a move.
    func remove(_ mode: HostStatus.Mode, unread: Bool = false) -> String? {
        locked {
            if busy { return "Servera Host is busy with another step" }
            guard status.mode == mode, mode == .node || status.phase != .none else {
                return mode == .node ? "This Mac runs a Servera of its own: remove that one from its own page" : "There is no Servera of its own on this Mac"
            }
            busy = true
            let before = wanted
            wanted = false
            // Already removing when the call returns: the app waits for it to be done.
            beginLocked(.removing, "Removing the VM")
            queue.async {
                defer { self.locked { self.busy = false } }
                if mode == .installation, !unread, let why = self.becameOfMove() {
                    self.locked { self.wanted = before }
                    self.set(self.vmRunning() ? .running : .stopped, why)
                    return self.applyAssertion()
                }
                guard self.powerOff() else { return self.fail("The VM did not stop") }
                if self.vmExists() {
                    // A server that joined, or that this helper made, is known without starting it,
                    // which it may not do any more. The mark counts whatever is known.
                    let known = self.locked { self.status.joined || self.madeNode }
                    if mode == .node, let why = known ? (self.readMark() == nil ? nil : HostAsk.holdsInstallation) : self.keepReason() { return self.fail(why) }
                    _ = self.lima(["unprotect", self.vm])
                    guard self.lima(["delete", "--force", self.vm]) == 0 else { return self.fail("The VM could not be deleted") }
                }
                // And the Ubuntu image it was made from: nothing of the server is left.
                _ = self.lima(["prune"])
                self.locked {
                    self.madeNode = false
                    self.moveSeen = nil
                    self.status = self.fresh()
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
            if self.locked({ self.resume && !self.busy }) {
                self.locked {
                    self.resume = false
                    self.busy = true
                }
                return self.runInstall()
            }
            let go = self.locked { () -> Bool in
                // One that did not start, at login say, is tried again: everything it serves is down.
                // A server whose setup failed has nothing to serve yet, and waits for the person.
                let again = self.status.phase == .failed && self.wanted && (self.status.mode == .installation || self.status.joined)
                    && Date.now >= self.nextTry
                guard !self.busy, [.running, .stopped].contains(self.status.phase) || again, self.madeLocked else { return false }
                self.busy = true
                return true
            }
            guard go else {
                self.applyAssertion()
                return
            }
            var held = true
            let free = {
                if held { self.locked { self.busy = false } }
                held = false
            }
            defer { free() }
            let (wanted, phase) = self.locked { (self.wanted, self.status.phase) }
            switch (wanted, self.vmRunning()) {
            case (true, true):
                // Up, but not known to serve: an installation says so only when it answers.
                if phase != .running { return self.start() }
                free() // what a person asks for meanwhile waits its turn, and is not refused
                // Servera may be on its way to another server, or there by now.
                self.settle()
                // The installation it is a server of may have another address by now.
                // The Mac may be on another network by now, or on a VPN.
                let networks = OwnNetworks.now()
                let (kept, moves) = self.locked {
                    (self.homeKept, self.status.reachesHome != true && (self.status.mode == .node || self.walledOff != networks))
                }
                if !kept || moves { self.keepHome(again: kept) }
            case (true, false):
                self.start()
            case (false, true):
                self.settle()
                if self.locked({ self.movingLocked }) { self.set(.running, HostAsk.moving) } else { self.stop() }
            case (false, false):
                if phase != .stopped { self.set(.stopped, "Stopped: its services are down until it starts again") }
            }
            self.applyAssertion()
        }
    }

    // MARK: - Steps (on the queue)

    private func runSetUp(joinCommand: String, fresh: Bool) {
        defer { locked { busy = false } }
        if readMark() != nil { return fail(HostAsk.holdsInstallation) }
        if fresh, let why = clearEarlier(as: .removing) { return fail(why) }
        if !vmExists() {
            set(.creating, "Creating the VM (the first time, Ubuntu is downloaded)")
            let st = currentStatus()
            let spec = """
            base: template:_images/ubuntu-24.04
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
            \(Self.ignoreOtherPorts)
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
            locked { madeNode = true }
        }
        set(.starting, "Starting the VM")
        guard startNode() else { return fail("The VM did not start") }
        keepHome(joining: joinCommand)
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
        let st = currentStatus()
        // One whose installation moved keeps its ports: this Mac's programs still ask for it there.
        if st.mode == .installation || st.passesOn {
            if let why = startInstallation() { return fail(why) }
        } else {
            guard startNode() else { return fail("The VM did not start") }
            keepHome()
        }
        locked { startTries = 0 }
        set(.running, "Serving")
        applyAssertion()
    }

    /// Earlier versions made the VM with Lima's default mount, this helper's own container, and with
    /// what listens on every address of the VM forwarded to this Mac: neither is meant (ADR 0085).
    private func startNode() -> Bool {
        if vmRunning() { return true }
        let closed = #".mounts = [] | .portForwards = [{"guestIP": "0.0.0.0", "guestIPMustBeZero": false, "proto": "any", "ignore": true}]"#
        return lima(["start", vm, "--tty=false", "--set", closed]) == 0
    }

    private func stop() {
        set(.stopping, "Stopping the VM")
        guard powerOff() else { return fail("The VM did not stop") }
        locked { status.moving = nil }
        set(.stopped, "Stopped: its services are down until it starts again")
        applyAssertion()
    }

    /// Lima keeps the size beside the VM's disk; the disk grows at its next start, and its file system
    /// with it. Whatever happens, one that should run is started again.
    private func runResize(_ size: HostSize) {
        guard powerOff() else { return fail("The VM did not stop") }
        if lima(["edit", vm, "--tty=false", "--cpus", "\(size.cpus)", "--memory", "\(size.memoryGB)", "--disk", "\(size.diskGB)"]) == 0 {
            locked {
                (status.cpus, status.memoryGB, status.diskGB) = (size.cpus, size.memoryGB, size.diskGB)
                saveLocked()
            }
            if currentStatus().mode == .installation { _ = writeMark() }
        } else {
            locked { status.sizeProblem = "Not changed: \(status.log.last(where: { !$0.isEmpty }) ?? "the VM kept its size")" }
        }
        if locked({ wanted }) { start() } else { stop() }
    }

    /// Shuts the VM down from inside. A sandboxed helper may not signal what an earlier run of
    /// itself started (after a crash, an update, a restart of the helper), and limactl stops a VM
    /// by signalling its host agent; a VM powered off from inside stops its host agent itself.
    /// Docker goes first: the daemon stops its containers with their own signals and timeouts, a
    /// database writing its last checkpoint, and unlike `docker stop` leaves them to start again with
    /// it. The installer has containers outlive the daemon (live-restore), which would leave them to
    /// be killed with the machine: off for this stop, back on for the next start.
    func powerOff() -> Bool {
        var state = vmState()
        if state == "Stopped" || (state != "Running" && !vmExists()) { return true }
        // Forcing one that is only slow would be a power cut.
        state = steadyState()
        if state == "Stopped" { return true }
        let agents = agentPIDs()
        _ = lima(["shell", vm, "--", "sudo", "bash", "-c", """
            f=/etc/docker/daemon.json
            if grep -q '"live-restore": true' $f 2>/dev/null; then
              sed -i 's/"live-restore": true/"live-restore": false/' $f && systemctl reload docker && sleep 1
            fi
            timeout 120 systemctl stop docker.socket docker.service
            sed -i 's/"live-restore": false/"live-restore": true/' $f 2>/dev/null
            sync; systemctl poweroff
            """])
        for _ in 0..<(state == "Running" ? 150 : 30) {
            if vmState() == "Stopped" { return true }
            Thread.sleep(forTimeInterval: 2)
        }
        // Still up: limactl's own way, which works when this run of the helper started it. It clears
        // its files away even when the signal was refused, so the processes themselves are asked.
        _ = lima(["stop", "--force", vm])
        return vmState() == "Stopped" && !agents.contains(where: Self.isLimactl)
    }

    /// The processes of the VM, as Lima noted them.
    private func agentPIDs() -> [pid_t] {
        ["ha.pid", "vz.pid"].compactMap {
            (try? String(contentsOf: home.appendingPathComponent(vm).appendingPathComponent($0), encoding: .utf8))
                .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    /// Whether the process still runs and is a limactl: its number may have gone to another program.
    static func isLimactl(_ pid: pid_t) -> Bool {
        guard kill(pid, 0) == 0 || errno == EPERM else { return false }
        var path = [UInt8](repeating: 0, count: 4096)
        let length = Int(proc_pidpath(pid, &path, UInt32(path.count)))
        return length <= 0 || String(decoding: path[..<length], as: UTF8.self).hasSuffix("/limactl")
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

    func vmExists() -> Bool { limaOutput(["list", "--quiet"]).split(separator: "\n").contains { $0 == vm } }

    /// Running, Stopped, or Broken: a VM whose host agent does not answer, which is not stopped.
    func vmState() -> String {
        limaOutput(["list", "--format", "{{.Status}}", vm]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The same once it is one or the other: Broken may be a host agent that was slow to answer.
    func steadyState() -> String {
        var state = vmState()
        for _ in 0..<15 where state != "Running" && state != "Stopped" {
            Thread.sleep(forTimeInterval: 2)
            state = vmState()
        }
        return state
    }

    func vmRunning() -> Bool { vmState() == "Running" }

    func fail(_ what: String) {
        // A sentence says it all; a word or two are followed by what the step printed last.
        let last = what.hasSuffix(".") ? "" : currentStatus().log.last(where: { !$0.isEmpty }) ?? ""
        locked {
            startTries += 1
            nextTry = Date.now.addingTimeInterval(min(900, 60 * pow(2, Double(startTries - 1))))
        }
        set(.failed, last.isEmpty ? what : "\(what): \(last)")
        applyAssertion()
    }

    /// On `queue`.
    func set(_ phase: HostStatus.Phase, _ detail: String) {
        locked {
            status.phase = phase
            status.detail = detail
            if phase != .failed { status.log = [] }
            saveLocked()
        }
        applyAssertion()
    }

    /// A step's phase, set before the call that asks for it returns; the caller holds `lock`.
    private func beginLocked(_ phase: HostStatus.Phase, _ detail: String) {
        status.phase = phase
        status.detail = detail
        status.log = []
        saveLocked()
    }

    /// Writes the setup to disk; the caller holds `lock`.
    @discardableResult
    func saveLocked() -> Bool {
        var saved = Saved(status: status, wanted: wanted, dev: dev, madeNode: madeNode, moveSeen: moveSeen)
        saved.status.log = []
        guard let data = try? JSONEncoder().encode(saved) else { return false }
        return (try? data.write(to: statePath, options: .atomic)) != nil
    }

    /// Holds a power assertion against idle sleep while the VM serves or is set up and the person wants it (ADR 0088),
    /// and while Servera moves from here (ADR 0115). On `queue`.
    func applyAssertion() {
        let want = locked { HostMove.keepsAwake(status, seen: moveSeen) }
        if want && assertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "This Mac is a Servera server" as CFString, &assertion)
        } else if !want && assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }

    // MARK: - limactl

    /// With `output`, the lines limactl prints go there, and what it says on the side (its warnings)
    /// is dropped, so an answer is only ever the answer; without, both are the step's log.
    @discardableResult
    func lima(_ args: [String], quiet: Bool = false, output: ((String) -> Void)? = nil) -> Int32 {
        run(limactl, args, quiet: quiet, output: output)
    }

    func run(_ program: URL, _ args: [String], quiet: Bool = false, pidFile: URL? = nil, output: ((String) -> Void)? = nil) -> Int32 {
        let p = Process()
        p.executableURL = program
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["LIMA_HOME"] = home.path
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = output == nil ? pipe : FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            appendLog("could not run \(program.lastPathComponent): \(error.localizedDescription)")
            return -1
        }
        if let pidFile { try? String(p.processIdentifier).write(to: pidFile, atomically: true, encoding: .utf8) }
        defer { if let pidFile { try? FileManager.default.removeItem(at: pidFile) } }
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

    func limaOutput(_ args: [String]) -> String {
        var lines: [String] = []
        lima(args, quiet: true) { lines.append($0) }
        return lines.joined(separator: "\n")
    }

    /// Keeps the last lines a step printed, without Lima's log prefixes.
    func appendLog(_ raw: String) {
        var line = raw
        if let m = raw.firstMatch(of: /msg="((?:[^"\\]|\\.)*)"/) { line = String(m.1).replacingOccurrences(of: "\\\"", with: "\"") }
        line = line.replacing(/\u{1B}\[[0-9;]*[A-Za-z]/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        locked {
            status.log.append(String(line.prefix(300)))
            if status.log.count > 30 { status.log.removeFirst(status.log.count - 30) }
        }
    }
}
