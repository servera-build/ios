import Foundation

// Servera itself may move from the VM on this Mac to another server (ADR 0115). The VM is then a server
// of the installation it once held. Here is what the helper and the app make of that; asking the VM and
// writing the files is the helper's part (HostService).

/// What the VM says of itself. Its own .env is the only truth about whether it holds the installation
/// or is a server of one: the helper's state and mark follow it.
struct VMLook: Equatable, Sendable {
    enum Role: Equatable, Sendable {
        /// Servera is not in it yet.
        case empty
        /// It holds the installation.
        case home
        /// It is a server of an installation whose home is elsewhere.
        case worker(Worker)
    }

    struct Worker: Equatable, Sendable {
        /// Where its agent dials.
        var dials: String
        /// This Mac's server on the installation's list, and the installation's address.
        var nodeID: UUID?
        var installationURL: String?
    }

    var role: Role
    /// Servera is on its way from here to another server.
    var moving: Bool
    /// It holds an old copy: the installation runs elsewhere, and what asks for it here is passed on. A Mac
    /// brought back from a backup made before the move finds itself like that, with the .env of then.
    var retired: Bool

    /// Run as root in the VM: says what `init(_:)` reads. It also leaves the mark of a helper that knows all
    /// this beside an installation: the server moves to another one only when it finds that. The last word
    /// says that the answer is whole. A move that left its file behind without its program ends to count
    /// after a quarter of an hour. `root` is there for the tests.
    static func command(root: String = "") -> String {
        """
        env='\(root)/opt/servera/.env' mark='\(root)/opt/servera/mac-helper' move='\(root)/var/lib/servera/home/mover.json'
        retired='\(root)/var/lib/docker/volumes/servera_servera-server-data/_data/retired.json'
        if [ -e "$env" ]; then
          echo there
          said=$(sed -n -E '/^(SERVERA_SERVER_URL|SERVERA_NODE_ID|SERVERA_INSTALLATION_URL)=/p' "$env") || exit 1
          printf '%s\\n' "$said"
          if ! printf '%s\\n' "$said" | grep -q '^SERVERA_SERVER_URL=.' && [ "$(cat "$mark" 2>/dev/null)" != 1 ]; then
            echo 1 > "$mark.new" && chmod 644 "$mark.new" && mv "$mark.new" "$mark"
          fi
        fi
        if [ -e "$move" ]; then
          if [ -z "$(find "$move" -mmin -15)" ] && found=$(timeout 10 docker ps -aq --filter 'name=^/?servera-mover$' 2>/dev/null) && [ -z "$found" ]; then :; else echo moving; fi
        fi
        if [ -e "$retired" ]; then echo retired; fi
        echo whole
        """
    }

    init(role: Role, moving: Bool = false, retired: Bool = false) { (self.role, self.moving, self.retired) = (role, moving, retired) }

    /// Nil when the answer did not come whole.
    init?(_ answer: String) {
        let lines = answer.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.last == "whole" else { return nil }
        moving = lines.contains("moving")
        retired = false
        guard lines.contains("there") else {
            role = .empty
            return
        }
        // As Docker reads the file: the last of a name counts.
        func value(_ name: String) -> String? {
            lines.last { $0.hasPrefix(name + "=") }
                .map { $0.dropFirst(name.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
                .flatMap { $0.isEmpty ? nil : $0 }
        }
        role = value("SERVERA_SERVER_URL").map {
            .worker(Worker(dials: $0, nodeID: value("SERVERA_NODE_ID").flatMap(UUID.init(uuidString:)), installationURL: value("SERVERA_INSTALLATION_URL")))
        } ?? .home
        // A server keeps the copy it was moved from, and that says nothing about it.
        retired = role == .home && lines.contains("retired")
    }
}

/// Kept beside the VM's disk while it holds an installation, and gone with it: what the VM is, whatever
/// happens to the helper's state.
struct HostMark: Codable, Equatable, Sendable {
    var nodeName: String?
    var cpus: Int?
    var memoryGB: Int?
    var diskGB: Int?
    var panelPort: Int?
    var appsPort: Int?
    var installed = false

    init(installed: Bool = false) { self.installed = installed }

    init(_ status: HostStatus) {
        (nodeName, cpus, memoryGB, diskGB) = (status.nodeName, status.cpus, status.memoryGB, status.diskGB)
        (panelPort, appsPort, installed) = (status.panelPort, status.appsPort, status.installed)
    }
}

extension HostStatus {
    /// The installation that was made on this Mac has moved, and the VM, a server of it now, passes on what
    /// still asks for it at this Mac's port. Only such a server has one.
    var passesOn: Bool { mode == .node && joined && panelPort != nil && phase != .none && phase != .removing }

    /// Where a helper that starts takes up: at its state, unless the mark says that there is an
    /// installation the state does not know of. Between the two a move may have been cut off after its state
    /// was written; then the state is the newer one, and the mark goes with the next look at the VM.
    static func takenUp(_ saved: HostStatus?, mark: HostMark?) -> (status: HostStatus, byMark: Bool) {
        let saved = saved ?? HostStatus()
        guard let mark, saved.mode != .installation, !saved.passesOn else { return (saved, false) }
        var status = HostStatus()
        status.mode = .installation
        (status.nodeName, status.cpus, status.memoryGB, status.diskGB) = (mark.nodeName, mark.cpus, mark.memoryGB, mark.diskGB)
        (status.panelPort, status.appsPort, status.installed) = (mark.panelPort, mark.appsPort, mark.installed)
        status.phase = mark.installed ? .stopped : .installing
        return (status, true)
    }

    /// What this Mac is by what its VM says, or nil when that is what it is already. The step under way, the
    /// size, the ports and what the person chose stay. `marked`: the mark of an installation is still there.
    func settled(by look: VMLook, marked: Bool) -> HostStatus? {
        var next = self
        switch look.role {
        case .worker(let worker):
            guard mode == .installation || marked || (nodeID == nil && worker.nodeID != nil) else { return nil }
            (next.mode, next.joined, next.installed) = (.node, true, false)
            next.nodeID = worker.nodeID ?? nodeID
            next.installationURL = worker.installationURL ?? installationURL
            (next.step, next.stepBegan, next.progress) = (nil, nil, nil)
        case .home:
            // Someone made the copy that stayed here the home again (`servera-server home take`).
            guard passesOn else { return nil }
            (next.mode, next.joined, next.installed) = (.installation, false, true)
            (next.nodeID, next.installationURL) = (nil, nil)
        case .empty: return nil
        }
        return next
    }
}

/// What a person may ask of the VM that would take it away.
enum HostAsk: Equatable, Sendable {
    case stop, resize
    /// Remove, and what the caller believes is in it.
    case remove(HostStatus.Mode)
    /// Remove an installation all the same, after `unread` was the answer and the person was told.
    case removeUnread

    static let moving = "Servera is moving to another server. This Mac has to stay on until it is there."
    static let elsewhere = "Servera is on another server now, and this Mac is one of its servers. Remove it from the list of servers."
    static let unread = "Servera was moving to another server when this Mac was last asked, and it does not say what became of that."
    static let holdsInstallation = "This Mac has a Servera of its own, with its projects and data"

    /// Whether the VM is asked first. Only one that is off, or not there, has nothing to say: Lima also calls
    /// one Broken whose host agent was slow to answer, and that one runs.
    static func asksFirst(lima state: String, there: Bool) -> Bool { there && state != "Stopped" }

    /// Why it cannot be, or nil. `look` is nil when the VM could not be asked: one that is broken can still be
    /// stopped and removed. `joined`: a server whose setup broke off has nothing to lose. `unsettled`: a move was
    /// seen in it, and no look since has said how that ended. It may be a server by now, with what is nowhere else.
    func refusal(_ look: VMLook?, moving: Bool, joined: Bool, unsettled: Bool = false) -> String? {
        if moving { return Self.moving }
        switch (self, look?.role) {
        case (.remove(.installation), .worker), (.removeUnread, .worker): return Self.elsewhere
        case (.remove(.installation), nil) where unsettled: return Self.unread
        case (.remove(.node), .home) where joined: return Self.holdsInstallation
        default: return nil
        }
    }
}

/// A move as the helper saw it last.
enum HostMove {
    /// Whether it still counts: a VM that is off moves nothing, and one that does not answer any more must
    /// not hold the Mac for ever.
    static func holds(seen: Date?, phase: HostStatus.Phase, now: Date = .now) -> Bool {
        guard let seen, ![.none, .stopped, .removing].contains(phase) else { return false }
        return now.timeIntervalSince(seen) < 600
    }

    /// Whether the Mac is kept from idle sleep: while it serves or is being set up and the person wants it, and
    /// through a move whatever they want. Asleep between the last copy and the first answer, nobody would have Servera.
    static func keepsAwake(_ status: HostStatus, seen: Date?, now: Date = .now) -> Bool {
        ([.creating, .starting, .joining, .installing, .running].contains(status.phase) && status.keepAwake) || holds(seen: seen, phase: status.phase, now: now)
    }
}
