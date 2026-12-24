import Foundation

// A move from Railway or Dokploy as a person follows it: each step is read from how things are, none is ticked by
// hand (features/project/migration.ts).

struct Migration: Decodable, Sendable {
    let environments: [MoveEnvironment]
    let finishedAt: Date?
    let hasToken: Bool
    let from: MoveSource
    /// The project there: its name, and where it is.
    let name: String
    let address: URL?

    private enum Keys: String, CodingKey { case environments, finishedAt, hasToken, source, sourceUrl, sourceProjectId, sourceProjectName, railwayProjectId, railwayProjectName }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        environments = try c.decode([MoveEnvironment].self, forKey: .environments)
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
        hasToken = try c.decode(Bool.self, forKey: .hasToken)
        // An older installation knows Railway alone.
        from = try c.decodeIfPresent(MoveSource.self, forKey: .source) ?? .railway
        name = try c.decodeIfPresent(String.self, forKey: .sourceProjectName) ?? c.decode(String.self, forKey: .railwayProjectName)
        let id = try c.decodeIfPresent(String.self, forKey: .sourceProjectId) ?? c.decode(String.self, forKey: .railwayProjectId)
        address = switch from {
        case .railway: URL(string: "https://railway.com/project/\(id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-"))) ?? "")/settings")
        case .dokploy: try c.decodeIfPresent(String.self, forKey: .sourceUrl).flatMap(URL.init)
        }
    }
}

enum MoveSource: String, Decodable, Sendable {
    case railway, dokploy
    var name: String { self == .railway ? "Railway" : "Dokploy" }
}

struct MoveEnvironment: Decodable, Sendable {
    struct Service: Decodable, Sendable {
        let serviceId: UUID
        let name: String
        /// Set for a database whose data the move copies.
        let engine: String?
    }
    struct Copy: Decodable, Sendable {
        struct Count: Decodable, Sendable { let name: String; let source: Int; let target: Int }
        let serviceId: UUID
        /// running, done or failed.
        let state: String
        let startedAt: Date?
        let finishedAt: Date?
        let error: String?
        let counts: [Count]?
    }
    struct Cutover: Decodable, Sendable {
        struct Step: Decodable, Sendable, Identifiable { let id: String; let title: String; let state: String; let detail: String? }
        struct Domain: Decodable, Sendable {
            let domainId: UUID
            let hostname: String?
            /// cloudflare or manual.
            let mode: String
            let proxy: Bool?
            let switched: Bool
        }
        /// running, switched, failed, moving-back or moved-back.
        let state: String
        let startedAt: Date?
        let finishedAt: Date?
        let error: String?
        let steps: [Step]
        let domains: [Domain]
        let stopped: [String]?

        var acts: Bool { state == "running" || state == "moving-back" }
        /// Something it did still stands: domains it pointed here, apps it paused.
        var canMoveBack: Bool { (state == "switched" || state == "failed") && (domains.contains(where: \.switched) || !(stopped ?? []).isEmpty) }
    }
    let environmentId: UUID
    let services: [Service]
    let copies: [Copy]
    let cutover: Cutover?

    var databases: [Service] { services.filter { $0.engine != nil } }
    var isBusy: Bool { cutover?.acts == true || copies.contains { $0.state == "running" } }

    /// How long the databases took last time: they are copied side by side, so as long as the slowest.
    var lastCopyTook: TimeInterval? {
        copies.filter { $0.state == "done" }.compactMap { c in c.finishedAt.flatMap { end in c.startedAt.map { end.timeIntervalSince($0) } } }.max()
    }
}

/// The move of one environment, read with the services it is about.
struct Move {
    enum Kind { case bring, data, services, `switch`, finish }
    enum State { case done, now, later }

    struct Result {
        var text: String?
        var at: Date?
        var warns = false
        /// The numbers behind it, for whoever wants them.
        var detail: [String] = []
    }
    struct Step: Identifiable {
        let id: Kind
        let title: String
        var state: State
        var result: Result?
    }
    struct Database: Identifiable {
        let id: UUID
        let name: String
        /// none, running, done or failed.
        let state: String
        let since: Date?
        let error: String?
    }
    struct OwnDomain: Identifiable {
        let id: String
        let domain: DomainSummary
        let service: UUID
        /// Its visitors come here.
        var here: Bool { ["live", "ready", "local"].contains(domain.dns?.state ?? "") }
    }

    let env: MoveEnvironment
    let steps: [Step]
    let current: Step
    let done: Int
    /// Work is under way, or something went wrong.
    let tone: Tone?
    let databases: [Database]
    /// The services that came over, as they are on the map now.
    let services: [CanvasService]
    let domains: [OwnDomain]
    /// Services a person has to look at.
    let problems: [CanvasService]
    /// How many should run, and how many do.
    let all: Int
    let well: Int

    /// Nil while its services are not known yet.
    init?(_ env: MoveEnvironment, _ canvas: [CanvasService], from: MoveSource = .railway, now: Date = .now) {
        let ours = canvas.filter { s in env.services.contains { $0.serviceId == s.id } }
        guard !ours.isEmpty else { return nil }
        self.env = env
        services = ours
        databases = env.databases.map { d in
            let c = env.copies.first { $0.serviceId == d.serviceId }
            return Database(id: d.serviceId, name: d.name, state: c?.state ?? "none", since: c?.startedAt, error: c?.error)
        }
        let rest = ours.filter { !$0.condition.serves && $0.condition.is != "stopped" }
        problems = rest.filter { !$0.condition.word.busy }
        all = ours.count { $0.condition.is != "stopped" }
        well = all - rest.count
        domains = ours.flatMap { s in (s.domains ?? []).filter { $0.kind == "custom" }.map { OwnDomain(id: $0.id?.uuidString ?? $0.hostname, domain: $0, service: s.id) } }

        let co = env.cutover, switched = co?.state == "switched"
        // While a switch acts, failed or is done, what comes before it is behind the person.
        let past = switched || co?.acts == true || co?.state == "failed"
        // The map is read a little after the move: right after a Move Back it still has the domains here.
        let justBack = co?.state == "moved-back" && co?.finishedAt.map { now.timeIntervalSince($0) < 60 } == true
        let busy = rest.count > problems.count

        var list: [(step: Step, done: Bool)] = [(Step(id: .bring, title: "Import the project", state: .done), true)]
        if !databases.isEmpty { list.append((Step(id: .data, title: "Copy the data", state: .done, result: Self.compared(env)), past || databases.allSatisfy { $0.state == "done" })) }
        list.append((Step(id: .services, title: "Check the services", state: .done), past || (problems.isEmpty && !busy)))
        // Only Railway's apps can be paused and its domains switched so far (ADR 0121).
        if from == .railway, co != nil || !domains.isEmpty || !databases.isEmpty {
            let title = co?.state == "moving-back" ? "Move back to Railway" : domains.isEmpty ? "Copy the data a last time" : "Switch to Servera"
            let there = switched ? Self.byHand(env, domains).isEmpty : !past && !justBack && !domains.isEmpty && domains.allSatisfy(\.here)
            list.append((Step(id: .switch, title: title, state: .done, result: switched ? Result(at: co?.finishedAt) : nil), there))
        }
        list.append((Step(id: .finish, title: "Finish the move", state: .done), false))

        let at = list.firstIndex { !$0.done }!
        steps = list.enumerated().map { i, one in
            var step = one.step
            step.state = i < at ? .done : i == at ? .now : .later
            if i >= at { step.result = nil }
            return step
        }
        current = steps[at]
        done = at
        let broken = problems.contains { $0.condition.word.tone == .danger || $0.condition.lastFailed == true }
        tone = switch steps[at].id {
        case .data: databases.contains { $0.state == "failed" } ? .danger : databases.contains { $0.state == "running" } ? .warning : nil
        case .services: broken ? .danger : busy ? .warning : nil
        case .switch: co?.state == "failed" ? .danger : co?.acts == true ? .warning : nil
        case .bring, .finish: nil
        }
    }

    /// After a switch, the domains whose record only the person can change and has not yet.
    var leftByHand: [OwnDomain] { Self.byHand(env, domains) }

    private static func byHand(_ env: MoveEnvironment, _ domains: [OwnDomain]) -> [OwnDomain] {
        guard let co = env.cutover, co.state == "switched" else { return [] }
        let hand = Set(co.domains.filter { $0.mode == "manual" }.map(\.domainId.uuidString))
        return domains.filter { hand.contains($0.id) && !$0.here }
    }

    /// After a switch, the domains Cloudflare's proxy was on for and could not be turned back on.
    var withoutProxy: [OwnDomain] {
        guard let co = env.cutover, co.state == "switched", co.steps.contains(where: { $0.id == "proxy" && $0.state == "failed" }) else { return [] }
        let had = Set(co.domains.filter { $0.proxy == true && $0.switched }.map(\.domainId.uuidString))
        // The records say it no more once somebody turned it on: then the name is behind the proxy again.
        return domains.filter { had.contains($0.id) && $0.domain.dns?.state != "proxied" }
    }

    /// The addresses the services have here: their own domains still lead to Railway.
    func triable(_ installation: Installation) -> [(id: UUID, name: String, url: URL)] {
        services.compactMap { s in
            guard let url = s.domains?.first(where: { $0.kind == "generated" })?.url(installation) else { return nil }
            return (s.id, s.service.name, url)
        }
    }

    /// What counting on both sides found after the last copy. Railway's apps write on meanwhile, so a
    /// difference is worth a look only once they were switched: until then it says when the copy was.
    private static func compared(_ env: MoveEnvironment) -> Result? {
        let items = ["postgres": ("row", "table"), "mysql": ("row", "table"), "mongo": ("document", "collection"), "redis": ("key", "")]
        let copies = env.databases.compactMap { d in env.copies.first { $0.serviceId == d.serviceId && $0.state == "done" }.map { (d, $0) } }
        guard !copies.isEmpty else { return nil }
        let counts = copies.flatMap { $0.1.counts ?? [] }
        func short(_ name: String) -> String { name.hasPrefix("public.") ? String(name.dropFirst(7)) : name }
        let differ = counts.filter { $0.source >= 0 && $0.target >= 0 && $0.source != $0.target }
        if !differ.isEmpty, env.cutover?.state == "switched" {
            return Result(text: "\(ImportWords.names(differ.map { short($0.name) }, max: 2)) \(differ.count > 1 ? "differ" : "differs")", warns: true,
                          detail: differ.map { "\(short($0.name)): \(Format.count($0.source)) on Railway, \(Format.count($0.target)) here" })
        }
        let detail = copies.compactMap { d, c -> String? in
            guard let counts = c.counts, !counts.isEmpty, let (item, unit) = items[d.engine ?? ""] else { return nil }
            let total = Format.plural(counts.reduce(0) { $0 + max($1.target, 0) }, item)
            return "\(d.name): \(total)\(unit.isEmpty ? "" : " in \(Format.plural(counts.count, unit))")"
        }
        let counted = copies.count == env.databases.count && copies.allSatisfy { ($0.1.counts ?? []).isEmpty == false && $0.1.counts!.allSatisfy { $0.source >= 0 && $0.target >= 0 } }
        if counted, differ.isEmpty { return Result(text: "Same as on Railway", detail: detail) }
        return Result(at: copies.compactMap(\.1.finishedAt).max(), detail: detail)
    }
}

// MARK: - The switch, before it happens

/// GET /projects/{id}/migration/cutover: what a switch would do.
struct SwitchPlan: Decodable, Sendable {
    struct Record: Decodable, Sendable, Hashable { let type: String; let name: String; let value: String }
    struct Entry: Decodable, Sendable { let type: String; let content: String }
    struct Change: Decodable, Sendable { let action: String; let before: Entry?; let after: Entry? }
    struct Changes: Decodable, Sendable { let changes: [Change]?; let hash: String }
    struct Domain: Decodable, Sendable, Identifiable {
        let domainId: UUID
        let hostname: String
        /// cloudflare, manual or here.
        let mode: String
        let proxy: Bool?
        let note: String?
        let plan: Changes?
        let records: [Record]?
        var id: UUID { domainId }
    }
    let apps: [String]
    let databases: [String]
    let domains: [Domain]
    /// What stands in the way; it ends by itself.
    let blocker: String?
    let hasToken: Bool

    /// Pausing keeps what is written during the copy; without a copy, or while a person changes records,
    /// it only costs.
    var pausesAtFirst: Bool { !databases.isEmpty && !domains.contains { $0.mode == "manual" } }
    /// The records that were reviewed: the server refuses when Cloudflare has others by now.
    var reviewed: [String: String] {
        Dictionary(domains.compactMap { d in d.mode == "cloudflare" ? d.plan.map { (d.domainId.uuidString.lowercased(), $0.hash) } : nil }, uniquingKeysWith: { a, _ in a })
    }

    struct Step: Identifiable {
        enum Kind { case pause, copy, dns, certificate, proxy, hand }
        let id: Kind
        let title: String
        var note: String?
        /// The domains the step changes, each with its records.
        var domains: [Domain] = []
    }

    /// What it does, in order, under the same names as while it runs.
    func steps(pause: Bool, copyTook: TimeInterval?) -> [Step] {
        let ours = domains.filter { $0.mode == "cloudflare" }, hand = domains.filter { $0.mode == "manual" }, proxied = ours.filter { $0.proxy == true }
        let data = !databases.isEmpty
        var out: [Step] = []
        if !apps.isEmpty {
            // As long as the copy takes, and a minute for the records and their certificates.
            let down = hand.isEmpty ? "Down for \(Self.about((data ? copyTook ?? 60 : 0) + (ours.isEmpty ? 0 : 60)))" : "Down until you have changed the records below"
            let note = pause ? (!hand.isEmpty || !data ? down : "\(down), so that nothing written there is lost")
                : data ? "No downtime, but what is written there meanwhile is left behind" : "No downtime"
            out.append(Step(id: .pause, title: "Pause the apps on Railway", note: note))
        }
        if data { out.append(Step(id: .copy, title: "Copy the data a last time", note: "\(ImportWords.names(databases, max: 4)), with a backup of what is here first")) }
        if !ours.isEmpty {
            out.append(Step(id: .dns, title: "Point the domains here", domains: ours))
            out.append(Step(id: .certificate, title: "Wait for the certificates"))
        }
        if !proxied.isEmpty {
            out.append(Step(id: .proxy, title: "Turn Cloudflare’s proxy back on", note: proxied.count < ours.count ? ImportWords.names(proxied.map(\.hostname)) : nil))
        }
        if !hand.isEmpty { out.append(Step(id: .hand, title: out.isEmpty ? "Change these records yourself" : "Then change these records yourself", domains: hand)) }
        return out
    }

    /// "about a minute", "about 12 minutes", "about 3 hours": as far as anyone can know.
    private static func about(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes <= 1 { return "about a minute" }
        return minutes < 90 ? "about \(minutes) minutes" : "about \(Int((Double(minutes) / 60).rounded())) hours"
    }
}
