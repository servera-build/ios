import CryptoKit
import Foundation

/// A whole Servera in the VM (ADR 0099): private at first, its dashboard and apps at two ports of the
/// Mac's loopback. Its data exists nowhere else, so nothing here deletes a VM: only `remove` does,
/// asked for by name.
extension HostService {
    private var vmDir: URL { home.appendingPathComponent(vm) }
    /// There while the VM is being made, and gone before it is started.
    private var makingPath: URL { home.appendingPathComponent("making") }
    /// The process making it, which outlives a helper that is killed.
    private var orphanPath: URL { home.appendingPathComponent("making.pid") }
    private var markPath: URL { vmDir.appendingPathComponent("servera.json") }

    func readMark() -> HostMark? {
        guard let data = try? Data(contentsOf: markPath) else { return nil }
        // A mark that cannot be read is a mark all the same.
        return (try? JSONDecoder().decode(HostMark.self, from: data)) ?? HostMark(installed: true)
    }

    /// Only an installation has one.
    func writeMark() -> Bool {
        let st = currentStatus()
        return st.mode != .installation || write(HostMark(st))
    }

    private func write(_ mark: HostMark) -> Bool {
        guard let data = try? JSONEncoder().encode(mark) else { return false }
        return (try? data.write(to: markPath, options: .atomic)) != nil
    }

    // MARK: - The home may move (ADR 0115)

    /// What the VM is and whether Servera moves out of it, asked now; nil when it does not say. One that
    /// hangs is given up after a while, and asked no more until it lets go.
    private func lookInside() -> VMLook? {
        final class Answer: @unchecked Sendable {
            var text = "", late = false
        }
        let answer = Answer(), done = DispatchSemaphore(value: 0)
        looks.async {
            if self.locked({ answer.late }) { return }
            let text = self.limaOutput(["shell", self.vm, "--", "sudo", "sh", "-c", VMLook.command()])
            self.locked { answer.text = text }
            done.signal()
        }
        guard done.wait(timeout: .now() + 30) == .success else {
            locked { answer.late = true }
            return nil
        }
        return VMLook(locked { answer.text })
    }

    /// Whether a move is under way by the last look; the caller holds `lock`.
    var movingLocked: Bool { HostMove.holds(seen: moveSeen, phase: status.phase) }

    /// Looks into the VM, which runs, and becomes what it says: once Servera has moved, a server of the
    /// installation. The state is written first and the mark goes last, so whatever cuts this off, the next
    /// look ends it. The other way round for a VM that was made the home again.
    @discardableResult
    func settle() -> VMLook? {
        let look = lookInside()
        locked {
            guard let look else {
                if !movingLocked { status.moving = nil }
                return
            }
            let known = moveSeen != nil
            moveSeen = look.moving ? .now : nil
            status.moving = look.moving ? true : nil
            status.isCopy = look.retired ? true : nil
            let marked = FileManager.default.fileExists(atPath: markPath.path)
            guard let next = status.settled(by: look, marked: marked) else {
                if known != look.moving { saveLocked() }
                return
            }
            if next.mode == .installation, !write(HostMark(next)) { return }
            status = next
            homeKept = false // a server dials out where an installation does not
            startTries = 0
            if saveLocked(), next.mode == .node { try? FileManager.default.removeItem(at: markPath) }
        }
        return look
    }

    /// The app asks for a look: before it removes an installation, say, which may be another server's by now.
    func look(_ done: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard self.vmRunning() else { return done("Servera is not running on this Mac") }
            done(self.settle() == nil ? "Servera on this Mac did not say where it is" : nil)
            self.queue.async { self.applyAssertion() }
        }
    }

    /// Asks the VM, before something takes it away, whether that may be: the last look may be a minute old.
    func unlessRefused(_ ask: HostAsk, _ done: @escaping (String?) -> Void, _ go: @escaping () -> String?) {
        DispatchQueue.global(qos: .userInitiated).async {
            // It would be refused for that anyway, and may be free by the time it is asked for.
            guard !self.locked({ self.busy }) else { return done("Servera Host is busy with another step") }
            guard HostAsk.asksFirst(lima: self.vmState(), there: FileManager.default.fileExists(atPath: self.vmDir.path)) else { return done(go()) }
            let look = self.settle()
            // It is not off, whatever the last step made of it.
            let (moving, joined, unsettled) = self.locked { (HostMove.holds(seen: self.moveSeen, phase: .running), self.status.joined, self.moveSeen != nil) }
            done(ask.refusal(look, moving: moving, joined: joined, unsettled: unsettled) ?? go())
        }
    }

    /// A VM that was last seen in the middle of a move is asked whose it is, and started for that when it is
    /// off: it may be a server by now, and hold what is nowhere else. Why it is kept, or nil.
    func becameOfMove() -> String? {
        guard locked({ moveSeen != nil }), vmExists() else { return nil }
        if steadyState() != "Running", startVM() != nil { return HostAsk.unread }
        let look = settle()
        let (joined, unsettled) = locked { (status.joined, moveSeen != nil) }
        return HostAsk.remove(.installation).refusal(look, moving: look?.moving == true, joined: joined, unsettled: unsettled)
    }

    // MARK: - An earlier VM

    /// Clears away a VM left from before, for a new one. Refuses, saying why, one that holds an
    /// installation and one it cannot look into.
    func clearEarlier(as phase: HostStatus.Phase) -> String? {
        guard vmExists() else { return nil }
        set(phase, "Looking at an earlier VM")
        if let why = keepReason() { return why }
        guard powerOff() else { return "An earlier VM did not stop" }
        return lima(["delete", "--force", vm]) == 0 ? nil : "An earlier VM could not be deleted"
    }

    /// Why the VM must be kept, or nil when it holds no installation. A stopped VM is started to look:
    /// macOS cannot read its disk.
    func keepReason() -> String? {
        if readMark() != nil { return HostAsk.holdsInstallation }
        // Without a disk there is nothing to look into.
        let disks = ["disk", "diffdisk"].map { vmDir.appendingPathComponent($0).path }
        guard vmExists(), disks.contains(where: FileManager.default.fileExists(atPath:)) else { return nil }
        let blind = "An earlier VM is on this Mac and could not be looked into, so it was kept: \(vmDir.path)"
        guard vmRunning() || lima(["start", vm, "--tty=false"]) == 0 else { return blind }
        // A server that joined an installation has that installation's address; one without is whole.
        let answer = limaOutput(["shell", vm, "--", "sudo", "sh", "-c",
                                 "if [ ! -e /opt/servera/.env ]; then echo empty; elif grep -q '^SERVERA_SERVER_URL=.' /opt/servera/.env; then echo node; else echo whole; fi"])
        switch answer.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "empty", "node": return nil
        case "whole": return HostAsk.holdsInstallation
        default: return blind
        }
    }

    // MARK: - Installing

    /// Every step looks first whether it is done, so a try after a failure, or after the helper was
    /// restarted in the middle, goes on where the last one stopped.
    func runInstall() {
        defer { locked { busy = false } }
        endOrphan()
        // One this helper was still making when it was cut off never ran: there is nothing in it.
        if readMark() == nil, FileManager.default.fileExists(atPath: makingPath.path), vmExists(),
           lima(["delete", "--force", vm]) != 0 { return fail("The VM could not be made again") }
        if readMark() == nil, let why = clearEarlier(as: .installing) { return fail(why) }

        if !vmExists() {
            begin(.download, "Downloading Linux")
            guard let panel = Self.freePort(from: 4081), let apps = Self.freePort(from: 4080, not: panel) else { return fail("No free port was found") }
            locked { (status.panelPort, status.appsPort) = (panel, apps) }
            let image: URL
            switch downloadLinux() {
            case .success(let file): image = file
            case .failure(let problem): return fail(problem.text)
            }
            let specURL = home.appendingPathComponent("servera.yaml")
            guard (try? installationSpec(image: image).write(to: specURL, atomically: true, encoding: .utf8)) != nil else { return fail("The VM's settings could not be written") }
            begin(.start, "Starting Linux")
            guard (try? Data().write(to: makingPath)) != nil else { return fail("The VM's settings could not be written") }
            guard run(limactl, ["create", "--name", vm, "--tty=false", specURL.path], pidFile: orphanPath) == 0 else {
                // What it left has no disk and nothing in it.
                if vmExists() { _ = lima(["delete", "--force", vm], quiet: true) }
                return fail("The VM could not be created")
            }
        }
        // From here on there is something to lose: Lima itself refuses to delete a protected VM.
        guard writeMark(), lima(["protect", vm]) == 0 else { return fail("The VM could not be protected") }

        try? FileManager.default.removeItem(at: makingPath)

        if currentStatus().step != .start || currentStatus().phase != .installing { begin(.start, "Starting Linux") }
        if let why = startVM() { return fail(why) }
        dropDownloads()
        if currentStatus().mode == .node { return serve() }

        begin(.install, "Installing Servera")
        if !answers() {
            guard lima(["shell", vm, "--", "sudo", "bash", "-c", installScript()]) == 0 else { return fail("Servera could not be installed") }
        }
        if let why = waitUntilUp() { return fail(why) }
        settle() // the first look at what was just installed leaves the mark in it
        if currentStatus().mode == .node { return serve() }

        locked {
            status.installed = true
            status.step = .ready
            status.stepBegan = nil
            startTries = 0
        }
        _ = writeMark()
        serve()
    }

    private func serve() {
        set(.running, "Serving")
        applyAssertion()
    }

    /// Starts the VM of an installation that was made, and waits for its control plane. Where that has moved,
    /// the VM runs and that is all: whether the new home can be reached is not this Mac's to say.
    func startInstallation() -> String? {
        if let why = startVM() { return why }
        return currentStatus().mode == .installation ? waitUntilUp() : nil
    }

    /// Ends the `limactl create` an earlier run of this helper left behind, before it writes to the
    /// same disk as the next one.
    private func endOrphan() {
        defer { try? FileManager.default.removeItem(at: orphanPath) }
        guard let text = try? String(contentsOf: orphanPath, encoding: .utf8), let pid = pid_t(text), Self.isLimactl(pid) else { return }
        kill(pid, SIGKILL)
        for _ in 0..<50 where kill(pid, 0) == 0 { Thread.sleep(forTimeInterval: 0.1) }
    }

    private func dropDownloads() {
        for file in (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? []
        where file.lastPathComponent.hasPrefix("linux-") { try? FileManager.default.removeItem(at: file) }
    }

    private func begin(_ step: HostStatus.Step, _ detail: String) {
        locked {
            status.step = step
            status.stepBegan = .now
            status.progress = nil
        }
        set(.installing, detail)
    }

    private func installationSpec(image: URL) -> String {
        let st = currentStatus()
        return """
        images:
        - location: "\(image.path)"
          arch: "\(Self.arch)"
        cpus: \(st.cpus ?? 4)
        memory: "\(st.memoryGB ?? 8)GiB"
        disk: "\(st.diskGB ?? 100)GiB"
        vmType: vz
        mounts: []
        containerd:
          system: false
          user: false
        # The dashboard and the edge, at this Mac's loopback and nowhere else.
        portForwards:
        - guestIP: 127.0.0.1
          guestPort: 8080
          proto: tcp
          hostIP: 127.0.0.1
          hostPort: \(st.panelPort ?? 0)
        - guestIP: 127.0.0.1
          guestPort: 80
          proto: tcp
          hostIP: 127.0.0.1
          hostPort: \(st.appsPort ?? 0)
        \(Self.ignoreOtherPorts)

        """
    }

    /// Lima forwards whatever the VM listens on unless told otherwise; `guestIP` with
    /// `guestIPMustBeZero: false` is every address, where a rule without it covers the VM's own only.
    static let ignoreOtherPorts = """
    - guestIP: 0.0.0.0
      guestIPMustBeZero: false
      proto: any
      ignore: true
    """

    /// The installer, in a unit of its own: it outlives the helper and the connection to the VM, and a
    /// second try follows the one that still runs instead of starting another beside it.
    private func installScript() -> String {
        var get = "curl -fsSL --retry 5 --retry-all-errors https://get.servera.build -o /root/servera-get.sh && bash /root/servera-get.sh"
        #if DEBUG
        if let dev = locked({ dev }) {
            get = """
            curl -fsSL '\(dev.installer)' -o /root/install.sh && curl -fsSL '\(dev.images)' -o /root/servera.tar && \
            SERVERA_NAMES_URL='\(dev.names)' bash /root/install.sh --version '\(dev.version)' --images /root/servera.tar
            """
        }
        #endif
        let name = (currentStatus().nodeName ?? "mac").filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        return """
        log=/var/log/servera-setup.log code=/run/servera-setup.code
        if ! systemctl is-active --quiet servera-setup; then
          rm -f $code; : > $log
          cat > /root/servera-setup.sh <<'SETUP'
        \(get) --private --node-name \(name) --yes
        echo $? > /run/servera-setup.code
        SETUP
          systemctl reset-failed servera-setup 2>/dev/null
          systemd-run --quiet --unit=servera-setup --setenv=HOME=/root -p StandardOutput=append:$log -p StandardError=append:$log \
            bash /root/servera-setup.sh || exit 1
        fi
        tail -n +1 -f $log & follow=$!
        while systemctl is-active --quiet servera-setup; do sleep 1; done
        sleep 1; kill $follow
        exit "$(cat $code 2>/dev/null || echo 1)"
        """
    }

    // MARK: - Starting

    private func startVM() -> String? {
        if vmRunning() { return waitInside() ?? homeSettled() }
        // Another program may have taken a port while the VM was off. Lima would start all the same
        // and say so in its log only, and the app would talk to that program.
        let st = currentStatus()
        var panel = st.panelPort ?? 4081, apps = st.appsPort ?? 4080
        if Self.taken(panel) { panel = Self.freePort(from: panel + 1, not: apps) ?? panel }
        if Self.taken(apps) { apps = Self.freePort(from: apps + 1, not: panel) ?? apps }
        // Kept before the start and told to Lima at every start, so the two never disagree, whatever
        // becomes of this one.
        if panel != st.panelPort || apps != st.appsPort {
            locked {
                (status.panelPort, status.appsPort) = (panel, apps)
                saveLocked()
            }
            _ = writeMark()
        }
        let ports = ".portForwards[0].hostPort = \(panel) | .portForwards[1].hostPort = \(apps)"
        guard lima(["start", vm, "--tty=false", "--set", ports]) == 0 else { return "Linux did not start" }
        return waitInside() ?? homeSettled()
    }

    /// Before the installer runs, or its apps are asked for. One that could not be kept from the Mac runs
    /// all the same, says so, and is tried again every minute.
    private func homeSettled() -> String? {
        settle() // what may be reached at home depends on what the VM is
        keepHome()
        return nil
    }

    /// Lima calls a VM running as soon as its host agent is there. When the helper was cut off during a
    /// start, nobody waited for Linux itself: until it lets us in and has finished booting.
    private func waitInside() -> String? {
        for _ in 0..<150 {
            if lima(["shell", vm, "--", "sudo", "test", "-e", "/run/lima-boot-done"], quiet: true) == 0 { return nil }
            Thread.sleep(forTimeInterval: 2)
        }
        return "Linux did not start"
    }

    /// The control plane answers through the Mac's port, and the port is the VM's.
    private func waitUntilUp() -> String? {
        for turn in 1...150 {
            if answers() { return nil }
            // It may end a move meanwhile, that a restart had cut off, and be gone from here.
            if turn % 10 == 0 {
                settle()
                if currentStatus().mode == .node {
                    keepHome()
                    return nil
                }
            }
            Thread.sleep(forTimeInterval: 2)
        }
        // A move past its last step goes on until the new home answers, and the VM must run for that.
        return locked { movingLocked } ? nil : "Servera did not answer"
    }

    private func answers() -> Bool {
        guard let port = currentStatus().panelPort, let url = URL(string: "http://127.0.0.1:\(port)/healthz") else { return false }
        // What the VM's control plane says of itself, and what this Mac's port says, are the same.
        let inside = limaOutput(["shell", vm, "--", "curl", "-fsS", "--max-time", "5", "http://127.0.0.1:8080/healthz"])
        guard inside.contains("version") else { return false }
        if Self.hostLogRefuses(port, in: vmDir) { return false }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = "GET"
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var body = "" // read after `done`
        URLSession.shared.dataTask(with: request) { data, _, _ in
            body = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            done.signal()
        }.resume()
        done.wait()
        return body.trimmingCharacters(in: .whitespacesAndNewlines) == inside.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether Lima's host agent, in its log of this run, could not listen on the port.
    private static func hostLogRefuses(_ port: Int, in dir: URL) -> Bool {
        guard let log = try? String(contentsOf: dir.appendingPathComponent("ha.stderr.log"), encoding: .utf8) else { return false }
        return log.contains("failed to listen tcp: 127.0.0.1:\(port)") || log.contains("listen tcp 127.0.0.1:\(port): bind")
    }

    // MARK: - Ports

    /// Whether anything answers on the port at this Mac. Asked by connecting: binding it would also
    /// fail for a minute after the VM itself had it.
    private static func taken(_ port: Int) -> Bool {
        func connects(_ family: Int32, _ address: UnsafePointer<sockaddr>, _ size: Int) -> Bool {
            let fd = socket(family, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            return connect(fd, address, socklen_t(size)) == 0
        }
        var v4 = sockaddr_in()
        v4.sin_family = sa_family_t(AF_INET)
        v4.sin_port = in_port_t(port).bigEndian
        v4.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        // Browsers try ::1 first for *.localhost: a program there would get the app's visitors.
        var v6 = sockaddr_in6()
        v6.sin6_family = sa_family_t(AF_INET6)
        v6.sin6_port = in_port_t(port).bigEndian
        v6.sin6_addr = in6addr_loopback
        return withUnsafePointer(to: &v4) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connects(AF_INET, $0, MemoryLayout<sockaddr_in>.size) } }
            || withUnsafePointer(to: &v6) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connects(AF_INET6, $0, MemoryLayout<sockaddr_in6>.size) } }
    }

    private static func freePort(from: Int, not other: Int? = nil) -> Int? {
        (from..<from + 200).first { $0 != other && !taken($0) }
    }

    // MARK: - Download

    private struct Problem: Error { let text: String }

    private static var arch: String {
        #if arch(arm64)
        "aarch64"
        #else
        "x86_64"
        #endif
    }

    /// Ubuntu, the image Lima's own template names, checked against the digest there. Lima would
    /// download it too, but from the start after every cut, and without saying how far it is.
    private func downloadLinux() -> Result<URL, Problem> {
        let template = limactl.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("share/lima/templates/_images/ubuntu-24.04.yaml")
        guard let text = try? String(contentsOf: template, encoding: .utf8) else { return .failure(Problem(text: "Lima's list of images could not be read")) }
        var sources: [(url: URL, digest: String?)] = []
        for entry in text.components(separatedBy: "- location:").dropFirst() {
            let lines = entry.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\"", with: "") }
            guard lines.contains("arch: \(Self.arch)"), lines.contains("variant: server"), let first = lines.first, let url = URL(string: first) else { continue }
            sources.append((url, lines.first { $0.hasPrefix("digest: sha256:") }.map { String($0.dropFirst("digest: sha256:".count)) }))
        }
        var last = "No image for this Mac"
        for (url, digest) in sources {
            // A name of its own per source, so what is left of one is never continued with another.
            let name = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
            let file = home.appendingPathComponent("linux-\(name).img")
            let part = file.appendingPathExtension("part")
            if FileManager.default.fileExists(atPath: file.path) { return .success(file) }

            // Without a digest the address may lead to a newer image by now, and a part of the old one
            // would be continued with it.
            if digest == nil { try? FileManager.default.removeItem(at: part) }
            switch HostDownload.run(url, to: part, progress: { [weak self] done in self?.locked { self?.status.progress = done } }) {
            case .whole: break
            case .gone: // dated images are removed after some months
                try? FileManager.default.removeItem(at: part)
                last = "Linux is not where it was: \(url.absoluteString)"
                continue
            case .cut(let why):
                appendLog(why)
                return .failure(Problem(text: "The connection was lost. What was downloaded is kept."))
            case .disk(let why): return .failure(Problem(text: "Linux could not be written to this Mac's disk: \(why)"))
            }
            if let digest, Self.sha256(of: part) != digest {
                try? FileManager.default.removeItem(at: part)
                return .failure(Problem(text: "Linux did not arrive whole, and is downloaded again"))
            }
            guard (try? FileManager.default.moveItem(at: part, to: file)) != nil else { return .failure(Problem(text: "Linux could not be kept on this Mac's disk")) }
            return .success(file)
        }
        return .failure(Problem(text: last))
    }

    private static func sha256(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - What the app asks for by name

    /// These run beside the steps, not in their queue: a step may take minutes. Nothing they read is
    /// logged, kept or put in the status.
    func setupToken(_ reply: @escaping (String?, String?) -> Void) {
        ask("sed -n 's/^SERVERA_SETUP_TOKEN=//p' /opt/servera/.env") { text in
            guard let token = text?.trimmingCharacters(in: .whitespacesAndNewlines), token.wholeMatch(of: /[0-9a-f]{32}/) != nil else {
                return reply(nil, "Servera on this Mac did not give its setup token")
            }
            reply(token, nil)
        }
    }

    func recoveryFile(_ reply: @escaping (Data?, String?) -> Void) {
        ask("cat /opt/servera/.env") { text in
            guard let text, text.contains("SERVERA_SECRET_KEY=") else { return reply(nil, "Servera on this Mac did not give its keys") }
            reply(Data(text.utf8), nil)
        }
    }

    private func ask(_ command: String, _ done: @escaping (String?) -> Void) {
        guard locked({ status.mode == .installation && status.installed && status.phase == .running }) else { return done(nil) }
        DispatchQueue.global(qos: .userInitiated).async {
            done(self.limaOutput(["shell", self.vm, "--", "sudo", "sh", "-c", command]))
        }
    }
}
