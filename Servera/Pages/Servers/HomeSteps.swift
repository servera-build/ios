import Foundation

// Servera itself on one of its servers, its move to another one (ADR 0115), and how that is said
// (web/src/features/nodes/home.ts). No views: HomeMove.swift draws it.

/// Where Servera runs, as it says itself (GET /system/home).
struct SystemHome: Decodable, Sendable, Equatable {
    struct Copy: Decodable, Sendable, Equatable {
        let nodeId: UUID
        let name: String?
    }
    /// What still leads through the server that was the home.
    struct Address: Decodable, Sendable, Equatable {
        let through: String
        /// certificate, pointed or tunnel.
        let step: String
        var problem: String?
        var throughId: UUID?

        func leads(through node: ServerNode) -> Bool { throughId.map { $0 == node.id } ?? (through == node.name) }

        /// In one line.
        var note: String {
            if let problem, !problem.isEmpty { return problem }
            return switch step {
            case "tunnel": "Its tunnel is moving."
            case "pointed": "The address leads here now. The old way closes in a few minutes."
            default: "The address moves once its certificate is here."
            }
        }
    }

    let nodeId: UUID
    let name: String
    /// When it came there from another server.
    var movedAt: Date?
    /// The dashboard's address, and whether it leads to the new home by now.
    var url: String?
    var reachable: Bool?
    /// The servers that keep what Servera had there before it moved away.
    var copies: [Copy]?
    /// The servers it has been on, whose addresses may still be in somebody's DNS.
    var former: [UUID]?
    var address: Address?
    /// The last move, or the one under way.
    var move: HomeMove?

    var moving: Bool { move?.runs == true }

    /// How the installation is reached may be another way once one of these is: the session says it (GET /me).
    var reach: [String] { [nodeId.uuidString, moving ? "moving" : "", address?.step ?? ""] }

    /// Where an installation nobody could reach opens to everyone once it runs on a server.
    func opens(door: String?) -> String? {
        guard door == "none", let url, !url.isEmpty else { return nil }
        return url.replacing(/^https?:\/\//, with: "")
    }

    func wasOn(_ node: UUID) -> Bool { nodeId != node && former?.contains(node) == true }
    func hasCopy(on node: UUID) -> Bool { copies?.contains { $0.nodeId == node } == true }

    /// How soon it is asked again: closely through a move, while Servera is away too.
    var pause: Double { moving ? 2 : address != nil ? 5 : 60 }
}

/// A move of Servera itself.
struct HomeMove: Decodable, Sendable, Equatable {
    let attempt: String
    let fromId: UUID
    let fromName: String
    let toId: UUID
    let toName: String
    /// running, done, failed or cancelled.
    var state: String
    /// check, prepare, hold, switch, start, follow or done.
    var step: String
    var detail: String?
    var endedAt: Date?
    var error: String?
    var expectedSeconds: Double?
    var percent: Double?
    var waitsFor: [String]?

    struct Step: Equatable, Identifiable {
        let name: String
        let stage: UpgradeStage
        var value: String?
        var note: String?
        var id: String { name }
    }

    var runs: Bool { state == "running" }

    /// It can be called off until Servera steps aside: the server says no after that.
    var cancellable: Bool { runs && ["check", "prepare", "hold"].contains(step) }

    /// A move that did not come through is told where it was going, for a day.
    func failedLately(now: Date = .now) -> Bool {
        guard state == "failed", let endedAt else { return false }
        return now.timeIntervalSince(endedAt) < 86_400
    }

    /// In three steps: everything is copied while it runs, it changes over, and the server it was on becomes
    /// one like the others. `away`: it does not answer now, as while it changes over.
    func steps(away: Bool = false) -> [Step] {
        let at = state == "done" ? 3 : ["follow", "done"].contains(step) ? 2 : away || ["switch", "start"].contains(step) ? 1 : 0
        func stage(_ i: Int) -> UpgradeStage { i < at ? .done : i == at ? .now : .later }
        let waits = waitsFor ?? []
        return [
            Step(name: "Copy everything", stage: stage(0),
                 value: at == 0 ? percent.flatMap { $0 > 0 ? "\(Int($0))%" : nil } : nil,
                 note: at != 0 ? nil : waits.isEmpty ? detail.flatMap { $0.isEmpty ? nil : $0 } : "Waits for \(waits.joined(separator: ", "))"),
            Step(name: "Start on \(toName)", stage: stage(1),
                 note: at == 1 ? "Servera answers again in a moment"
                     : at == 0 ? expectedSeconds.flatMap { $0 > 0 ? "Servera is away for \(Self.about($0))" : nil } : nil),
            Step(name: "Connect \(fromName)", stage: stage(2)),
        ]
    }

    private static func about(_ seconds: Double) -> String {
        seconds < 90 ? "about \(max(5, Int((seconds / 5).rounded(.up)) * 5)) seconds" : "about \(Int((seconds / 60).rounded())) minutes"
    }
}

/// POST /system/home/check: what keeps Servera from moving to a server, and what it would wait for.
struct HomeCheck: Decodable, Sendable, Equatable {
    var problems: [String]?
    var waitsFor: [String]?
    /// What is in the way is the copy of an earlier move.
    var copyThere: Bool?

    var clear: Bool { problems?.isEmpty != false }

    var question: String {
        let waits = waitsFor ?? []
        return "The dashboard, accounts, secrets and buckets go there, and are away for a moment. Your apps keep running where they are."
            + (waits.isEmpty ? "" : " It starts now and waits for \(waits.joined(separator: ", ")).")
    }
}

/// GET /nodes/{id}/names: the DNS records that lead to a server.
struct NodeNames: Decodable, Sendable, Equatable {
    struct Name: Decodable, Sendable, Equatable {
        let record: String
        /// dashboard, apps, domain or databases.
        let kind: String
        let type: String?
        let value: String?
        /// Servera can change it itself.
        let cloudflare: Bool?

        /// What it is for; a domain says so itself.
        var purpose: String? { ["dashboard": "The dashboard", "apps": "Generated addresses", "databases": "Databases from outside"][kind] }

        var says: String {
            guard let value, !value.isEmpty else { return "Behind Cloudflare: change it there" }
            return [type, value].compactMap(\.self).joined(separator: " ")
        }
    }
    var names: [Name] = []
    /// Where they should lead.
    var to: String?
    var toName: String?
    /// Those that could not be looked up.
    var unread: [String]?

    /// Whether Servera can point any of them there.
    var own: Bool { names.contains { $0.cloudflare == true } }

    /// What keeps a server from being removed. What an IPv6 address leads to is not known: it is listed only.
    private var known: Int { names.count { $0.type != "AAAA" } }

    /// "2 names still lead here"
    var still: String? { known == 0 ? nil : "\(Format.plural(known, "name")) still \(known == 1 ? "leads" : "lead") here" }

    /// Nothing is known to lead there any more, and everything was looked up.
    var clear: Bool { known == 0 && unread?.isEmpty != false }

    /// What stops working with the server.
    var warning: String? {
        var records: [String] = []
        for name in names where !records.contains(name.record) { records.append(name.record) }
        return records.isEmpty ? nil : "\(Self.lead(records)) here and will stop working."
    }

    /// What may stop working with it. `names`: nil where they could not be asked for.
    static func doubt(_ names: NodeNames?) -> String? {
        guard let names else { return "Could not check whether names still lead here." }
        guard let unread = names.unread, !unread.isEmpty else { return nil }
        return "Could not check whether \(lead(unread)) here."
    }

    private static func lead(_ records: [String]) -> String {
        let last = records.last ?? ""
        let who = records.count > 3 ? "\(records.count) names" : records.count > 1 ? "\(records.dropLast().joined(separator: ", ")) and \(last)" : last
        return "\(who) still \(records.count == 1 ? "leads" : "lead")"
    }
}

/// Everything on a server on its way to another one, or as far as that came.
struct ServerEmptying: Decodable, Sendable, Equatable {
    struct Left: Decodable, Sendable, Equatable {
        let serviceId: UUID
        let environmentId: UUID
        let name: String
        let why: String?
    }
    let toId: UUID?
    let toName: String
    /// running, done or stopped.
    let state: String
    let total: Int
    let moved: Int
    let left: [Left]?
    let now: String?
    let detail: String?

    var runs: Bool { state == "running" }

    var title: String {
        "Moving \(now.flatMap { $0.isEmpty ? nil : $0 } ?? "everything") to \(toName), \(min(total, moved + (left?.count ?? 0) + 1)) of \(total)"
    }

    /// What stayed, each with its data there. What was moved by hand since is no longer worth a word.
    func stayed(_ volumes: [ServerContents.Volume]) -> [(left: Left, volume: ServerContents.Volume)] {
        (left ?? []).compactMap { l in volumes.first { $0.serviceId == l.serviceId && $0.environmentId == l.environmentId }.map { (l, $0) } }
    }
}

extension ServerNode {
    /// Servera itself can move here: it runs on another server, and is not on its way already.
    func canBeHome(_ home: SystemHome?) -> Bool {
        guard let home else { return false }
        return !leads && !builds && !joining && online && !behindRouter && home.nodeId != id && !home.moving
    }

    /// Everything on it was moved away: what is left to do is to remove it.
    func emptied(_ contents: ServerContents?) -> ServerEmptying? {
        guard let contents, let emptying = contents.emptying, emptying.state == "done", !leads, !schedulable, !builds,
              contents.services.isEmpty, contents.volumes.isEmpty else { return nil }
        return emptying
    }

    /// An emptied server can be removed: no name leads there, and visitors do not come in through it. What is not
    /// known yet holds it back.
    func canGo(_ names: NodeNames?, _ home: SystemHome?) -> Bool {
        guard let names, let home else { return false }
        return names.clear && home.address?.leads(through: self) != true
    }

    /// Another server finds it by an address of its own.
    var isDialled: Bool { meshEndpoint?.isEmpty == false }
}

/// How an installation without a public address of its own takes a server: it connects to that instead, and has
/// to know where it is.
enum DialsOut {
    static func from(door: String?) -> Bool { door == "none" || door == "cloudflare" }
    /// It runs on somebody's computer, which nothing finds: a server behind a router could not join it, and one
    /// with an address is there for Servera to move to. It stays reached through its tunnel after that.
    static func fromComputer(door: String?, lead: ServerNode?) -> Bool { from(door: door) && lead?.isDialled != true }
    static func isAddress(_ text: String) -> Bool { text.wholeMatch(of: /(\d{1,3}\.){3}\d{1,3}/) != nil }
}
