import SwiftUI

// The servers as their administrator is told about them (GET /nodes and a node's own calls), and how
// they are said (web/src/features/nodes/node.ts).

/// A server: what it is made of, how full it is, and how it is reached.
struct ServerNode: Decodable, Sendable, Identifiable, Equatable {
    struct Capacity: Decodable, Sendable, Equatable {
        let os: String?
        let arch: String?
        let cpus: Double?
        let cpuPercent: Double?
        let memoryBytes: Double?
        let memoryUsed: Double?
        let diskBytes: Double?
        let diskFree: Double?
        let docker: String?
        let load1: Double?
        let storage: ServerStorage?
    }
    let id: UUID
    let name: String
    let status: String
    let address: String?
    let version: String?
    let capacity: Capacity?
    let lastSeenAt: Date?
    let createdAt: Date?
    let meshIndex: Int?
    let meshEndpoint: String?
    /// The servers it has had no word from for minutes (ADR 0085).
    let meshUnreachable: [String]?
    var schedulable: Bool
    var online: Bool
    let services: Int?
    let volumes: Int?
    let controlPlane: Bool?
    /// False for a server behind a router (ADR 0085).
    let `public`: Bool?
    /// The installation is reached through a Cloudflare Tunnel (ADR 0086).
    let tunnel: Bool?
    /// It builds for the others and takes no new services (ADR 0120). An older installation says neither of these.
    var buildServer: Bool?
    /// It can be made one; where it is one, another server runs what it builds.
    let canBuild: Bool?

    var joining: Bool { status == "pending" }
    /// It runs Servera itself.
    var leads: Bool { controlPlane == true }
    var builds: Bool { buildServer == true }

    /// Nothing on the internet reaches it (ADR 0085).
    var behindRouter: Bool { `public` == false }

    /// Services can be put on it now: what the server asks before it picks one (nodes.go, takesWork).
    var takesWork: Bool { online && schedulable && !behindRouter }

    /// The address it is reached at from outside: its own, else its private network's outer one.
    var publicAddress: String? {
        guard !behindRouter, tunnel != true else { return nil }
        if let address, !address.isEmpty { return address }
        return meshEndpoint.map { $0.replacing(/:\d+$/, with: "") }.flatMap { $0.isEmpty ? nil : $0 }
    }

    var meshAddress: String? { meshIndex.map { "10.127.0.\($0)" } }

    /// Where a server without a public address is, in words.
    var whereabouts: String? { tunnel == true ? "Cloudflare Tunnel" : behindRouter ? "Behind a router" : nil }

    var diskUsed: Double? { capacity.flatMap { c in c.diskBytes.flatMap { total in c.diskFree.map { total - $0 } } } }

    /// How full it is, in percent; nil where it has not said.
    func usage(_ measure: ServerMeasure) -> Double? {
        func share(_ used: Double?, _ of: Double?) -> Double? {
            guard let used, let of, of > 0 else { return nil }
            return used / of * 100
        }
        return switch measure {
        case .cpu: capacity?.cpuPercent
        case .memory: share(capacity?.memoryUsed, capacity?.memoryBytes)
        case .disk: share(diskUsed, capacity?.diskBytes)
        }
    }

    /// How much of a measure is taken: cores, or bytes.
    func used(_ measure: ServerMeasure) -> Double? {
        switch measure {
        case .cpu: capacity.flatMap { c in c.cpuPercent.flatMap { share in c.cpus.map { share / 100 * $0 } } }
        case .memory: capacity?.memoryUsed
        case .disk: diskUsed
        }
    }

    /// A free name for one more server.
    static func nextName(_ taken: [String]) -> String {
        var n = taken.count + 1
        while taken.contains("server-\(n)") { n += 1 }
        return "server-\(n)"
    }
}

/// What a server is asked about: each a meter, and each its last day.
enum ServerMeasure: String, CaseIterable, Identifiable, Sendable {
    case cpu, memory, disk
    var id: Self { self }
    var label: String { self == .cpu ? "CPU" : rawValue.capitalized }

    static func share(_ value: Double?) -> String { value.map(Format.percent) ?? "—" }
}

/// Its RAID arrays and each disk's own check, as they were last read.
struct ServerStorage: Decodable, Sendable, Equatable {
    struct Array: Decodable, Sendable, Equatable {
        let name: String
        let level: String
        let devices: Int
        let active: Int
        let sync: String?
        var degraded: Bool { active < devices }
    }
    struct Disk: Decodable, Sendable, Equatable {
        let device: String
        let model: String?
        let passed: Bool
        let problem: String?
        let wearPercent: Int?
        var failing: Bool { !passed || said != nil }
        var said: String? { problem.flatMap { $0.isEmpty ? nil : $0 } }
    }
    struct Fact { let name, says: String; var wrong = false }
    let arrays: [Array]?
    let disks: [Disk]?
    let smartCheckedAt: Date?

    /// The disks in as few lines as they need: what is well together, the rest one by one.
    func facts(now: Date = .now) -> [Fact] {
        let arrays = arrays ?? [], disks = disks ?? []
        func line(_ parts: String?...) -> String { parts.compactMap { $0.flatMap { $0.isEmpty ? nil : $0 } }.joined(separator: " · ") }
        func level(_ array: Array) -> String { array.level.uppercased().replacing("RAID", with: "RAID ") }
        func worn(_ percent: Int) -> String { "\(percent)%\u{a0}worn" }
        let busy = arrays.filter { $0.degraded || $0.sync?.isEmpty == false }
        var facts = busy.map { array in
            Fact(name: array.name, says: line(array.degraded ? "\(array.active) of \(array.devices) disks" : "Healthy", level(array), array.sync), wrong: array.degraded)
        }
        let whole = arrays.filter { !$0.degraded && $0.sync?.isEmpty != false }.map(level)
        if !whole.isEmpty { facts.append(Fact(name: Set(whole).sorted().joined(separator: ", "), says: "Healthy")) }
        for disk in disks where disk.failing {
            facts.append(Fact(name: disk.device, says: line(disk.said ?? "Failing", disk.wearPercent.map(worn)), wrong: true))
        }
        let well = disks.filter { !$0.failing }, wear = well.compactMap(\.wearPercent)
        if !well.isEmpty {
            facts.append(Fact(name: well.count < disks.count ? "Other disks" : "Disks",
                              says: line("\(well.count) healthy", wear.max().map { (wear.contains { [most = $0] in $0 < most } ? "up to " : "") + worn($0) })))
        }
        // They are checked every hour (docs/guides/disks.md): said only once that stopped.
        if !disks.isEmpty, let smartCheckedAt, now.timeIntervalSince(smartCheckedAt) > 86_400 {
            facts.append(Fact(name: "Disks last checked", says: Format.ago(smartCheckedAt, now: now)))
        }
        return facts
    }
}

// MARK: - What is wrong

struct ServerTrouble: Identifiable, Equatable {
    enum Kind { case mesh, disk, diskSoon, memory, failingDisk, raid, builds, version }
    let kind: Kind
    let tone: Tone
    let title: String
    var detail: String?
    /// A meter shows it already.
    var metered = false
    var id: String { title + (detail ?? "") }

    var ofDisk: Bool { kind == .disk || kind == .diskSoon }
}

extension [ServerTrouble] {
    /// The colour of a meter and its figure: that of the trouble it is about, and none while there is none.
    func tone(of measure: ServerMeasure) -> Tone? {
        first { measure == .disk ? $0.ofDisk : measure == .memory && $0.kind == .memory }?.tone
    }
}

/// What Servera tells about its servers beside their own figures.
struct ServersTold: Equatable {
    /// The rows of the one list: only it knows how fast a disk fills up, or that an update left a server behind.
    var needs: [NeedsList.Need] = []
    /// The server that is being updated now: it restarts, which is not trouble.
    var updating: String?
}

/// How a server is, in one word.
struct ServerStanding: Equatable {
    let tone: Tone
    /// Said beside the name; nothing when it is simply online.
    var word: String?
    var busy = false
    /// It answers, so its figures are of now.
    var answers = false
}

extension ServerNode {
    /// What is wrong with a server that answers, worst first. The limits and the words are those of the
    /// one list (internal/server/needsources.go), so that the bar, the list and the page agree.
    func troubles(_ told: ServersTold) -> [ServerTrouble] {
        let gb = 1_073_741_824.0
        var found: [ServerTrouble] = []
        if let away = meshUnreachable, !away.isEmpty {
            found.append(.init(kind: .mesh, tone: .danger, title: "Cannot reach \(away.joined(separator: ", "))",
                               detail: "Services here do not reach those there. Check that UDP can leave this server."))
        }
        if let free = capacity?.diskFree, let total = capacity?.diskBytes, total > 0, free < total * 0.1 || free < 5 * gb {
            found.append(.init(kind: .disk, tone: free < gb ? .danger : .warning, title: "The disk is almost full",
                               detail: "\(Format.bytes(free)) left. Backups, builds and databases fail when it is full.", metered: true))
        }
        for disk in capacity?.storage?.disks ?? [] where disk.failing {
            found.append(.init(kind: .failingDisk, tone: .warning, title: "A disk shows signs of failing",
                               detail: "\(disk.device): \(disk.said ?? "its own check failed")."))
        }
        for array in capacity?.storage?.arrays ?? [] where array.degraded {
            let rest = array.sync.flatMap { $0.isEmpty ? nil : ", \($0)." } ?? ": the next one that fails takes the data with it."
            found.append(.init(kind: .raid, tone: .warning, title: "A mirrored disk is missing",
                               detail: "\(array.name) runs on \(array.active) of \(array.devices) disks\(rest)"))
        }
        if let used = capacity?.memoryUsed, let total = capacity?.memoryBytes, total > 0, used > total * 0.95 {
            found.append(.init(kind: .memory, tone: .warning, title: "Short of memory", detail: "Apps are stopped when it runs out.", metered: true))
        }
        func need(_ kind: String) -> NeedsList.Need? { told.needs.first { $0.id.lowercased() == "server-\(kind):\(id.uuidString.lowercased())" } }
        if builds, canBuild == false {
            found.append(.init(kind: .builds, tone: .warning, title: "No other server runs what it builds", detail: capacity?.arch.flatMap { $0.isEmpty ? nil : "It is \($0)." }))
        }
        if let soon = need("disk-soon") {
            found.append(.init(kind: .diskSoon, tone: .warning, title: soon.title.replacing("The disk of \(name)", with: "The disk"), detail: soon.detail))
        }
        if let old = need("version") {
            found.append(.init(kind: .version, tone: .warning, title: "Runs an older Servera", detail: old.detail?.replacing("-", with: "\u{2011}")))
        }
        return found.filter { $0.tone == .danger } + found.filter { $0.tone != .danger }
    }

    /// No other place works this out for itself.
    func standing(_ told: ServersTold, now: Date = .now) -> ServerStanding {
        if joining { return .init(tone: .warning, word: "Waiting to join", busy: true) }
        if told.updating == name { return .init(tone: .warning, word: "Updating", busy: true, answers: online) }
        if !online {
            // One that lost its connection is taken for restarting this long, as the alerts do.
            if let lastSeenAt, now.timeIntervalSince(lastSeenAt) < 120 { return .init(tone: .warning, word: "Reconnecting", busy: true) }
            return .init(tone: .danger, word: offlineSince(now))
        }
        let wrong = troubles(told)
        if let worst = wrong.first { return .init(tone: worst.tone, word: wrong.first { !$0.metered }?.title, answers: true) }
        return .init(tone: .success, word: builds ? "Build server" : schedulable ? nil : "Takes no new services", answers: true)
    }

    /// What becomes of what runs on a server that is away (docs/guides/servers.md, "When a server is
    /// lost"): what keeps no data starts on the others, except off a server behind a router.
    func meanwhile(_ contents: ServerContents?, canMove: Bool, servers: [ServerNode] = []) -> String? {
        // Known also when Servera restarted since: no other build server is there to build instead.
        let stuck = builds && contents?.buildsFor?.isEmpty == false && !servers.contains { $0.id != id && $0.builds && $0.online }
        let said = [runsMeanwhile(contents, canMove: canMove, stuck: stuck), stuck ? "What is built on it cannot be deployed until it is back." : nil].compactMap(\.self)
        return said.isEmpty ? nil : said.joined(separator: " ")
    }

    private func runsMeanwhile(_ contents: ServerContents?, canMove: Bool, stuck: Bool) -> String? {
        guard let contents, contents.reported else { return nil }
        guard !contents.services.isEmpty else { return contents.volumes.isEmpty && !stuck ? "Nothing waits for it." : nil }
        if behindRouter || !canMove { return "Its services start again when it is back." }
        let keep = contents.services.count { s in contents.volumes.contains { $0.serviceId == s.serviceId && $0.environmentId == s.environmentId } }
        if keep == 0 { return "Its services start on your other servers." }
        if keep == contents.services.count { return "Its services wait for it: their data is there." }
        return "Its services with a volume wait for it. The others start on your other servers."
    }

    private func offlineSince(_ now: Date) -> String {
        guard let lastSeenAt else { return "Offline" }
        let ago = Format.ago(lastSeenAt, now: now)
        return ago.hasSuffix(" ago") ? "Offline for \(ago.dropLast(4))" : "Offline since \(ago)"
    }
}

extension [ServerNode] {
    /// Trouble first, then what is on its way, then what is held back, then by name.
    func inOrder(_ told: ServersTold) -> [ServerNode] {
        func rank(_ node: ServerNode) -> Int {
            let now = node.standing(told)
            let tone = switch now.tone {
            case .danger: 0
            case .warning, .change: 1
            case .neutral: 2
            case .success: 3
            }
            return tone * 2 + (now.busy || now.tone == .success && (now.word == nil || node.builds) ? 1 : 0)
        }
        let ranks = Dictionary(uniqueKeysWithValues: map { ($0.id, rank($0)) })
        return sorted { a, b in
            let one = ranks[a.id] ?? 0, other = ranks[b.id] ?? 0
            return one == other ? a.name.localizedStandardCompare(b.name) == .orderedAscending : one < other
        }
    }
}

// MARK: - What it is there for

/// What a server's menu offers of that: whether it takes new services, or builds for the others.
enum ServerUse: Hashable {
    case open, close, build
    /// `asks`: something could not be deployed without it.
    case endBuilds(asks: Bool)

    var label: String {
        switch self {
        case .open: "Take New Services"
        case .close: "Stop Taking New Services"
        case .build: "Use as Build Server"
        case .endBuilds(let asks): "Stop Using as Build Server\(asks ? "…" : "")"
        }
    }
}

extension ServerNode {
    /// `several`: there are servers besides this one. `lost`: what ends with it as a build server.
    func uses(several: Bool, lost: String?) -> [ServerUse] {
        if builds { return [.endBuilds(asks: lost != nil)] }
        guard several || !schedulable else { return [] }
        return [schedulable ? .close : .open] + (several && canBuild == true ? [.build] : [])
    }

    /// What stops deploying when this build server is one no longer, as it is the last: the services that are set
    /// to use one, without their names while they are not known.
    func buildsLost(_ servers: [ServerNode], _ contents: ServerContents?) -> String? {
        guard builds, !servers.contains(where: { $0.builds && $0.id != id }) else { return nil }
        guard let contents else { return "What is built on it cannot be deployed until there is another build server." }
        let names = contents.buildsFor ?? []
        guard !names.isEmpty else { return nil }
        let who = listed(names.count > 4 ? names.prefix(3) + ["\(names.count - 3) others"] : names)
        return names.count == 1 ? "\(who) is built on it. It cannot be deployed until there is another build server."
            : "\(who) are built on it. They cannot be deployed until there is another build server."
    }
}

// MARK: - What runs on it

extension ServerContents? {
    /// The words of the button that frees space, with how much there is to free where the server says it;
    /// nil when there is nothing, and before it is known.
    var offer: String? {
        guard let self else { return nil }
        guard let bytes = self.disk?.freeable else { return "Free Up Space" }
        return bytes > 0 ? "Free Up \(Format.bytes(bytes))" : nil
    }
    /// While it works the button stands, whatever the figure does meanwhile.
    var standing: String { offer ?? "Free Up Space" }
}

/// GET /nodes/{id}/services: what runs on a server and what it keeps.
struct ServerContents: Decodable, Sendable, Equatable {
    struct Service: Decodable, Sendable, Equatable {
        let serviceId: UUID
        let serviceName: String
        let serviceKind: String
        let serviceTemplate: String?
        let serviceIcon: String?
        let sourceType: String?
        let repo: String?
        let image: String?
        let projectId: UUID
        let projectName: String
        let environmentId: UUID
        let environmentName: String
        let containers: Int
        let healthy: Int
        let state: String
        let cpuPercent: Double
        let memoryBytes: Double
        /// What its containers wrote outside its volumes.
        let diskBytes: Double?
        let restarts: Int
    }
    struct Volume: Decodable, Sendable, Equatable {
        let id: UUID
        let name: String
        let mountPath: String
        let usedBytes: Double
        let projectId: UUID
        let projectName: String
        let serviceId: UUID?
        let serviceName: String?
        let environmentId: UUID
        let environmentName: String
        /// What its service's icon is made of; an older installation says it only of what runs.
        let serviceKind: String?
        let serviceTemplate: String?
        let serviceIcon: String?
        let sourceType: String?
        let repo: String?
        let image: String?
    }
    /// Work of Servera itself: builds and jobs.
    struct Other: Decodable, Sendable, Equatable {
        let name: String
        let cpuPercent: Double?
        let memoryBytes: Double?
        let diskBytes: Double?
    }
    /// What takes the disk beside the volumes of services and what containers wrote.
    struct Disk: Decodable, Sendable, Equatable {
        let images: Double
        let buildCache: Double
        /// Servera's own data.
        let system: Double
        let otherVolumes: Double
        /// What removing unused images would free now; nil from a server that does not say.
        let freeable: Double?
    }
    /// What a build server builds now, for a service that runs on another.
    struct Build: Decodable, Sendable, Equatable {
        let deploymentId: UUID
        let startedAt: Date
        let projectId: UUID
        let projectName: String
        let environmentId: UUID
        let environmentName: String
        let serviceId: UUID
        let serviceName: String
        let serviceKind: String
        let serviceTemplate: String?
        let serviceIcon: String?
        let sourceType: String?
        let repo: String?
        let image: String?

        var of: String { ServerTaker.belongs(projectName, environmentName) }
        /// Where it leads: its deployment.
        func open(_ place: inout Place) {
            place.enter(project: projectId, environment: environmentId)
            place.service = serviceId
            place.servicePlace = .deployments
            place.deployment = deploymentId
        }
    }
    let reported: Bool
    let services: [Service]
    let volumes: [Volume]
    let others: [Other]
    /// Every container that is no service, by name. An older installation has only `others`.
    let containers: [Other]?
    /// Missing until the server has measured it, and from an older one.
    let disk: Disk?
    /// What can no longer be put back once the server is gone.
    let deleted: [String]?
    /// Backups that have no copy elsewhere.
    let onlyBackups: Int?
    /// Everything on it is being moved to another server, or was.
    var emptying: ServerEmptying?
    /// What a build server builds now, the oldest first, and the names of the services that are set to use one. An
    /// older installation has neither.
    let building: [Build]?
    let buildsFor: [String]?

    /// What stands under Building while nothing is.
    var buildsNothing: String { buildsFor?.isEmpty == false ? "Nothing is building" : "Turn on “Build on a build server” in a service’s Source settings" }

    /// What goes for good when a server that nothing uses any more is removed.
    var lost: String? {
        let backups = onlyBackups ?? 0, deleted = deleted ?? []
        let names = deleted.count > 3 ? "\(deleted.count) deleted things"
            : deleted.count > 1 ? "\(deleted.dropLast().joined(separator: ", ")) and \(deleted[deleted.count - 1])" : deleted.first
        let parts = [backups > 0 ? "\(Format.plural(backups, "backup")) without a copy elsewhere \(backups == 1 ? "goes" : "go") with it" : nil,
                     names.map { "\($0) can no longer be put back" }].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", and ") + "."
    }
}

/// One thing on a server and how much of a measure it takes.
struct ServerTaker: Identifiable {
    /// What a service's icon is made of.
    struct Look { let kind: String, template: String?, icon: String?, sourceType: String?, repo: String?, image: String? }
    enum What { case service, volume, work, container, kept, rest }
    /// The images: what can be freed is among them.
    static let images = "images"
    let id: String
    let what: What
    let name: String
    /// What it belongs to: its project, and its environment where that is not production.
    var of: String?
    /// Where it is a service or belongs to one.
    var look: Look?
    var amount = 0.0
    var figure: String?
    /// Said only when it is not simply online.
    var trouble: (text: String, tone: Tone)?
    /// Where it leads.
    var open: ((inout Place) -> Void)?

    /// What takes a measure, the largest first.
    static func of(_ node: ServerNode, _ contents: ServerContents, _ measure: ServerMeasure) -> [ServerTaker] {
        measure == .disk ? volumes(node, contents) : services(node, contents, measure)
    }

    private static func look(_ s: ServerContents.Service) -> Look {
        Look(kind: s.serviceKind, template: s.serviceTemplate, icon: s.serviceIcon, sourceType: s.sourceType, repo: s.repo, image: s.image)
    }

    private static func look(_ v: ServerContents.Volume) -> Look? {
        v.serviceKind.flatMap { $0.isEmpty ? nil : Look(kind: $0, template: v.serviceTemplate, icon: v.serviceIcon, sourceType: v.sourceType, repo: v.repo, image: v.image) }
    }

    fileprivate static func belongs(_ project: String, _ environment: String) -> String {
        environment == "production" ? project : "\(project) · \(environment)"
    }

    private static func wellness(_ s: ServerContents.Service) -> (String, Tone)? {
        let again = s.restarts > 0 ? ", restarted \(s.restarts == 1 ? "once" : "\(s.restarts) times")" : ""
        switch s.state {
        case "failed": return ("Down\(again)", .danger)
        case "exited": return ("Stopped", .neutral)
        case "starting": return ("Starting\(again)", .warning)
        default: return s.healthy < s.containers ? ("\(s.healthy) of \(s.containers) online\(again)", .warning) : nil
        }
    }

    private static func services(_ node: ServerNode, _ contents: ServerContents, _ measure: ServerMeasure) -> [ServerTaker] {
        func amount(_ cpu: Double?, _ memory: Double?) -> Double { measure == .cpu ? (cpu ?? 0) / 100 : memory ?? 0 }
        func figure(_ value: Double) -> String? { !node.online ? nil : measure == .cpu ? Format.cores(value) : Format.bytes(value) }
        var list = contents.services.map { s in
            let value = amount(s.cpuPercent, s.memoryBytes)
            return ServerTaker(id: "\(s.serviceId)\(s.environmentId)", what: .service, name: s.serviceName, of: belongs(s.projectName, s.environmentName), look: look(s),
                               amount: value, figure: s.state == "exited" ? nil : figure(value), trouble: node.online ? wellness(s) : nil) { $0.enter(s) }
        }
        guard node.online else { return list.sorted { $0.name < $1.name } }
        if let containers = contents.containers {
            list += containers.map { c in
                let value = amount(c.cpuPercent, c.memoryBytes)
                return ServerTaker(id: "container \(c.name)", what: .container, name: c.name, amount: value, figure: figure(value))
            }
        } else if !contents.others.isEmpty {
            let all = contents.others.reduce(0) { $0 + amount($1.cpuPercent, $1.memoryBytes) }
            list.append(ServerTaker(id: "work", what: .work, name: "Builds and jobs", amount: all, figure: figure(all)))
        }
        list.sort(by: larger)
        // Without the containers that are no service the rest would be theirs.
        if contents.containers?.isEmpty == false, let used = node.used(measure) {
            let rest = max(0, used - list.reduce(0) { $0 + $1.amount })
            list.append(ServerTaker(id: "rest", what: .rest, name: "Outside containers", amount: rest, figure: figure(rest)))
        }
        return list
    }

    private static func larger(_ a: ServerTaker, _ b: ServerTaker) -> Bool { a.amount != b.amount ? a.amount > b.amount : a.name < b.name }

    /// What a container wrote is listed from here on: nearly every one writes a few kilobytes.
    private static let worthARow = 1_048_576.0

    private static func volumes(_ node: ServerNode, _ contents: ServerContents) -> [ServerTaker] {
        var list = contents.volumes.map { v in
            let several = v.serviceId != nil && contents.volumes.count(where: { $0.serviceId == v.serviceId && $0.environmentId == v.environmentId }) > 1
            let name = v.serviceName.flatMap { $0.isEmpty ? nil : $0 } ?? v.name
            return ServerTaker(id: v.id.uuidString, what: .volume, name: name,
                               of: belongs(v.projectName, v.environmentName) + (several ? " · \(v.mountPath)" : ""),
                               look: look(v) ?? contents.services.first { $0.serviceId == v.serviceId }.map(look), amount: v.usedBytes, figure: Format.bytes(v.usedBytes),
                               trouble: v.serviceId == nil ? ("No service uses it", .neutral) : nil,
                               open: v.serviceId == nil ? nil : { place in
                                   place.enter(project: v.projectId, environment: v.environmentId)
                                   place.volume = v.id
                               })
        }
        for s in contents.services {
            guard let wrote = s.diskBytes, wrote >= worthARow else { continue }
            list.append(ServerTaker(id: "wrote \(s.serviceId)\(s.environmentId)", what: .service, name: s.serviceName, of: "\(belongs(s.projectName, s.environmentName)) · outside volumes",
                                    look: look(s), amount: wrote, figure: Format.bytes(wrote)) { $0.enter(s) })
        }
        for c in contents.containers ?? [] {
            guard let wrote = c.diskBytes, wrote >= worthARow else { continue }
            list.append(ServerTaker(id: "wrote \(c.name)", what: .container, name: c.name, of: "outside volumes", amount: wrote, figure: Format.bytes(wrote)))
        }
        if let disk = contents.disk {
            for (id, name, size) in [(images, "Images", disk.images), ("cache", "Build cache", disk.buildCache), ("system", "Servera’s own data", disk.system),
                                     ("volumes", "Volumes of other software", disk.otherVolumes)] where size > 0 {
                list.append(ServerTaker(id: id, what: .kept, name: name, amount: size, figure: Format.bytes(size)))
            }
        }
        list.sort(by: larger)
        if let used = node.diskUsed {
            let rest = max(0, used - list.reduce(0) { $0 + $1.amount })
            list.append(ServerTaker(id: "rest", what: .rest, name: "Everything else", amount: rest, figure: Format.bytes(rest)))
        }
        return list
    }
}

extension Place {
    /// Into a project from somewhere outside it, at its services.
    mutating func enter(project id: UUID, environment: UUID) {
        leaveProject()
        page = nil
        home = .projects
        project = id
        self.environment = environment
        projectPlace = .services
        servicePlace = .overview
    }

    fileprivate mutating func enter(_ s: ServerContents.Service) {
        enter(project: s.projectId, environment: s.environmentId)
        service = s.serviceId
    }
}

// MARK: - Answers

/// GET /nodes/{id}/metrics: CPU, memory and disk over a time.
struct ServerMetrics: Decodable, Sendable {
    struct Point: Decodable, Sendable {
        let ts: Date
        let cpuPercent: Double
        let memoryBytes: Double
        let memoryTotal: Double
        let diskTotal: Double?
        let diskFree: Double?

        /// As a share of the most there can be.
        func share(_ measure: ServerMeasure) -> Double? {
            let value: Double? = switch measure {
            case .cpu: cpuPercent / 100
            case .memory: memoryTotal > 0 ? memoryBytes / memoryTotal : nil
            case .disk: diskTotal.flatMap { total in total > 0 ? diskFree.map { 1 - $0 / total } : nil }
            }
            return value.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        }
    }
    let points: [Point]
}

/// The command that makes a machine a server, shown once.
struct ServerJoin: Decodable, Sendable, Identifiable {
    struct Node: Decodable, Sendable {
        let id: UUID
        let name: String
        let `public`: Bool?
    }
    let joinCommand: String
    let node: Node
    var id: UUID { node.id }
}

/// POST /nodes/{id}/drain: what moved, and what stays with its data.
struct ServerMoved: Decodable, Sendable {
    let moved: [String]
    let needsVolumeMove: [String]
}

/// GET /system/upgrade, as far as servers are asked about.
struct ServersUpgrade: Decodable, Sendable, Equatable {
    let available: Bool?
    let nodesRunning: Bool?
    let nodesCurrent: String?
}
