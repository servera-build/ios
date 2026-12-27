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
        case .dokploy, .other: try c.decodeIfPresent(String.self, forKey: .sourceUrl).flatMap(URL.init)
        }
    }
}

enum MoveSource: Decodable, Sendable, Equatable {
    case railway, dokploy
    /// A place this app was not told about: the page says its name, and the dashboard has the steps.
    case other(String)

    init(from decoder: Decoder) throws {
        let id = try decoder.singleValueContainer().decode(String.self)
        self = switch id { case "railway": .railway; case "dokploy": .dokploy; default: .other(id) }
    }

    var name: String {
        switch self { case .railway: "Railway"; case .dokploy: "Dokploy"; case .other(let id): id.capitalized }
    }
    /// What a token is asked for once the project is here: Dokploy's key stops and starts the apps.
    var tokenNote: String { "\(self == .dokploy ? "It needs the right to deploy. " : "")Used for this, and not kept" }
}

struct MoveEnvironment: Decodable, Sendable {
    struct Service: Decodable, Sendable {
        let serviceId: UUID
        let name: String
        /// app or database.
        let kind: String?
        /// Set for a database whose data the move copies.
        let engine: String?
        /// Where the volumes are mounted whose files can be copied.
        let volumes: [String]?
        /// What the source calls what it runs. Not from an installation, or an import, from before Dokploy's data
        /// could be copied.
        let container: String?
    }
    struct Copy: Decodable, Sendable {
        struct Count: Decodable, Sendable { let name: String; let source: Int; let target: Int }
        let serviceId: UUID
        /// Where the volume is mounted whose files these are; nil for a database.
        let path: String?
        /// running, done or failed.
        let state: String
        let startedAt: Date?
        let finishedAt: Date?
        let error: String?
        let counts: [Count]?
        /// What the copy left out, or may not have whole.
        let warnings: [String]?

        var id: String { serviceId.uuidString + (path ?? "") }
    }
    /// A command that was made for Dokploy's server (ADR 0123) and has not sent all it is to send.
    struct Command: Decodable, Sendable {
        let madeAt: Date
        /// An hour after it was made, and later once something of it has come.
        let expiresAt: Date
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
        /// The apps it comes from stop meanwhile.
        let pause: Bool?
        let startedAt: Date?
        let finishedAt: Date?
        let error: String?
        let steps: [Step]
        let domains: [Domain]
        let stopped: [String]?
        /// All the data from Dokploy was here before the switch began.
        let copied: Bool?
        /// A person cancelled it: it is no failure.
        let cancelled: Bool?
        /// What was not imported, and goes on running on Dokploy.
        let others: [String]?

        var acts: Bool { state == "running" || state == "moving-back" }
        var isCancelled: Bool { cancelled == true }
        /// It runs, has failed or was cancelled, and undoes what it did.
        var puttingBack: Bool { state == "running" && (isCancelled || steps.contains { $0.state == "failed" && $0.id != "proxy" }) }
        /// It waits for its command to run on Dokploy's server.
        var waitsForCommand: Bool { state == "running" && steps.contains { $0.id == "command" && ["pending", "running"].contains($0.state) } }
        /// Something it did still stands: domains it pointed here, apps it paused.
        var canMoveBack: Bool { (state == "switched" || state == "failed") && (domains.contains(where: \.switched) || !(stopped ?? []).isEmpty) }
    }
    let environmentId: UUID
    let services: [Service]
    let copies: [Copy]
    let command: Command?
    let cutover: Cutover?

    /// A switch may begin: none runs or is done, and none that failed left something to move back.
    var canSwitch: Bool { cutover.map { $0.state == "moved-back" || ($0.state == "failed" && !$0.canMoveBack) } ?? true }
    var isBusy: Bool { cutover?.acts == true || copies.contains { $0.state == "running" } || commandOut() }
    /// It is waited for only so long.
    func commandOut(_ now: Date = .now) -> Bool { command.map { now < $0.expiresAt } == true }
    /// A command was made since the one that was to expire then, on another device or by somebody else: only the last
    /// one works. They are told apart by when they were made, as the same one lasts longer once it runs.
    func replaces(_ expiresAt: Date) -> Bool { command.map { $0.madeAt > expiresAt.addingTimeInterval(1 - 3600) } == true }

    /// Each database, and each volume that can be copied, with how its copy stands.
    var data: [Move.Copying] {
        services.flatMap { s in
            ((s.engine == nil ? [] : [""]) + (s.volumes ?? [])).map { path in
                let id = s.serviceId.uuidString + path, c = copies.first { $0.id == id }
                return Move.Copying(id: id, service: s.serviceId, name: path.isEmpty ? s.name : "\(s.name) \(path)", engine: path.isEmpty ? s.engine : nil,
                                    state: c?.state ?? "none", since: c?.startedAt, error: c?.error)
            }
        }
    }

    /// How long the databases took last time: side by side, so as long as the slowest; from Dokploy one after the other.
    func lastCopyTook(_ from: MoveSource) -> TimeInterval? {
        let took = copies.filter { $0.state == "done" }.compactMap { c in c.finishedAt.flatMap { end in c.startedAt.map { end.timeIntervalSince($0) } } }
        return from == .dokploy && !took.isEmpty ? took.reduce(0, +) : took.max()
    }

    /// The databases and folders that a switch copies right now.
    var copyingNow: [String] { data.filter { $0.state == "running" }.map(\.name) }
}

/// The move of one environment, read with the services it is about.
struct Move {
    enum Kind { case bring, data, services, `switch`, others, finish }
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
    /// A database, or a volume of a service.
    struct Copying: Identifiable {
        let id: String
        let service: UUID
        let name: String
        /// Nil for a volume.
        let engine: String?
        /// none, running, done or failed.
        var state: String
        let since: Date?
        var error: String?
    }
    struct OwnDomain: Identifiable {
        let id: String
        let domain: DomainSummary
        let service: UUID
        /// Its visitors come here.
        var here: Bool { ["live", "ready", "local"].contains(domain.dns?.state ?? "") }
    }

    let env: MoveEnvironment
    let from: MoveSource
    private(set) var steps: [Step]
    private(set) var current: Step
    let done: Int
    /// Work is under way, or something went wrong.
    private(set) var tone: Tone?
    /// Nothing of this environment is left to lead here.
    let over: Bool
    /// The other environments of the same move where something is.
    private(set) var others: [Other] = []
    /// What the data step is made of.
    let data: [Copying]
    /// A command for Dokploy's server is out, and more is to come of it.
    let waiting: Bool
    /// The services that came over, as they are on the map now.
    let services: [CanvasService]
    let domains: [OwnDomain]
    /// Services a person has to look at.
    let problems: [CanvasService]
    /// How many should run, and how many do.
    let all: Int
    let well: Int

    /// Nil while its services are not known yet. `switches`: the installation can switch from Dokploy; one from before
    /// leaves the domains to the person.
    init?(_ env: MoveEnvironment, _ canvas: [CanvasService], from: MoveSource = .railway, switches: Bool = true, now: Date = .now) {
        let ours = canvas.filter { s in env.services.contains { $0.serviceId == s.id } }
        guard !ours.isEmpty else { return nil }
        self.env = env
        self.from = from
        services = ours
        data = from == .dokploy ? Self.sent(env, ours, now) : env.data
        waiting = from == .dokploy && env.commandOut(now)
        let rest = ours.filter { !$0.condition.serves && $0.condition.is != "stopped" }
        problems = rest.filter { !$0.condition.word.busy }
        all = ours.count { $0.condition.is != "stopped" }
        well = all - rest.count
        domains = ours.flatMap { s in (s.domains ?? []).filter { $0.kind == "custom" }.map { OwnDomain(id: $0.id?.uuidString ?? $0.hostname, domain: $0, service: s.id) } }

        let co = env.cutover, switched = co?.state == "switched", acting = co?.acts == true, failed = co?.state == "failed"
        // While a switch acts, failed or is done, what comes before it is behind the person.
        let past = switched || acting || failed
        // The map is read a little after the move: right after a Move Back it still has the domains here.
        let justBack = co?.state == "moved-back" && co?.finishedAt.map { now.timeIntervalSince($0) < 60 } == true
        // Somebody pointed the domains here, without a switch.
        let here = !past && !justBack && !domains.isEmpty && domains.allSatisfy(\.here)
        let busy = rest.count > problems.count

        let whole = data.allSatisfy { $0.state == "done" }
        // Somebody copies, or did, apart from a switch: what is newer than one that ended is not its own.
        let ended = co.map { $0.finishedAt ?? .distantFuture } ?? .distantPast
        let copied = !acting && (waiting || data.contains { ($0.since ?? .distantPast) > ended })
        // From Dokploy the switch copies too, with the one command it needs anyway: copying first is a choice.
        let first = from == .railway || !switches || domains.isEmpty || here || copied || (co?.state == "running" ? co?.copied == true : whole)

        var list: [(step: Step, done: Bool)] = [(Step(id: .bring, title: "Import the project", state: .done), true)]
        if !data.isEmpty, first {
            list.append((Step(id: .data, title: "Copy the data", state: .done, result: Self.compared(env, from, data)), acting || switched || (failed && !copied) || (whole && !waiting)))
        }
        list.append((Step(id: .services, title: "Check the services", state: .done), past || (problems.isEmpty && !busy)))
        if from == .railway || switches, co != nil || !domains.isEmpty || (from == .railway && !data.isEmpty) {
            let title = co?.state == "moving-back" ? "Move back to \(from.name)" : domains.isEmpty ? "Copy the data a last time" : "Switch to Servera"
            list.append((Step(id: .switch, title: title, state: .done, result: switched ? Result(at: co?.finishedAt) : nil), switched ? Self.byHand(env, domains).isEmpty : here))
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
        over = list.first { $0.step.id == .switch }?.done ?? true
        let broken = problems.contains { $0.condition.word.tone == .danger || $0.condition.lastFailed == true }
        tone = switch steps[at].id {
        case .data: data.contains { $0.state == "failed" } ? .danger : waiting || data.contains { $0.state == "running" } ? .warning : nil
        case .services: broken ? .danger : busy ? .warning : nil
        case .switch: failed && co?.isCancelled != true ? .danger : acting ? .warning : nil
        case .bring, .others, .finish: nil
        }
    }

    /// Another environment of the same move, where something still leads to where it comes from.
    struct Other: Identifiable {
        let id: UUID
        let name: String
        let move: Move

        /// How it stands, in a word.
        var word: String {
            switch move.env.cutover?.state {
            case "running": "Switching"
            case "moving-back": "Moving back"
            case "switched": "Records to change"
            case "failed" where !failed: "Not switched"
            case "failed": "Failed"
            default: "Not switched"
            }
        }
        var failed: Bool { move.env.cutover?.state == "failed" && move.env.cutover?.isCancelled != true }
        /// Services that do not answer here yet.
        var unwell: [String] { move.services.filter { !$0.condition.serves && $0.condition.is != "stopped" }.map(\.service.name) }
    }

    /// The move is not over with the environment in view: before it is finished, the others are switched too.
    func with(_ all: [Other]) -> Move {
        var move = self
        move.others = all.filter { !$0.move.over }
        guard current.id == .finish, let first = move.others.first else { return move }
        let now = Step(id: .others, title: move.others.count > 1 ? "Switch the other environments" : "Switch \(first.name)", state: .now)
        move.current = now
        move.steps[done].state = .later
        move.steps.insert(now, at: done)
        move.tone = move.others.contains(where: \.failed) ? .danger : move.others.contains { $0.move.env.cutover?.acts == true } ? .warning : nil
        return move
    }

    /// The other environments that one switch moves along. From Dokploy each needs a command of its own on the server.
    var along: [Other] { from == .railway ? others.filter(\.move.env.canSwitch) : [] }
    /// Its own domains whose visitors still go where it comes from, in every environment.
    var elsewhere: [String] { (domains + others.flatMap(\.move.domains)).filter { !$0.here }.map(\.domain.hostname) }

    /// From Dokploy: without what was deleted here since, and what failed before is waited for again once a new
    /// command is out.
    private static func sent(_ env: MoveEnvironment, _ services: [CanvasService], _ now: Date) -> [Copying] {
        let here = Set(services.flatMap { s in [s.id.uuidString] + (s.volumes ?? []).compactMap(\.mountPath).map { s.id.uuidString + clean($0) } })
        // A new command ends the copy it takes the place of, a moment after it was made.
        let since = env.commandOut(now) ? env.command?.madeAt.addingTimeInterval(10) : nil
        return env.data.filter { here.contains($0.id) }.map { d in
            guard d.state == "failed", let since, let at = env.copies.first(where: { $0.id == d.id })?.finishedAt, at < since else { return d }
            var d = d
            (d.state, d.error) = ("none", nil)
            return d
        }
    }

    /// A path as the server keeps it, without a slash at its end.
    private static func clean(_ path: String) -> String {
        var path = path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// What a new command is for: each service that something is missing of, or all when nothing is.
    var missing: [Copying] {
        let of = Set(data.filter { $0.state != "done" }.map(\.service))
        return of.isEmpty ? data : data.filter { of.contains($0.service) }
    }

    /// Imported from Dokploy before its data could be copied (v0.1.0-rc.51): nothing says what it was there.
    var startedEmpty: [CanvasService] {
        guard from == .dokploy else { return [] }
        return services.filter { s in
            guard let was = env.services.first(where: { $0.serviceId == s.id }), was.container == nil else { return false }
            return was.kind == "database" || !(s.volumes ?? []).isEmpty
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

    /// The addresses the services have here: their own domains still lead to where they come from.
    func triable(_ installation: Installation) -> [(id: UUID, name: String, url: URL)] {
        services.compactMap { s in
            guard let url = s.domains?.first(where: { $0.kind == "generated" })?.url(installation) else { return nil }
            return (s.id, s.service.name, url)
        }
    }

    /// What counting on both sides found after the last copy. Railway's apps write on meanwhile, so a
    /// difference is worth a look only once they were switched: until then it says when the copy was. Of a copy
    /// from Dokploy, which can be the only one, it is always told, with what was left out.
    private static func compared(_ env: MoveEnvironment, _ from: MoveSource, _ data: [Copying]) -> Result? {
        let items = ["postgres": ("row", "table"), "mysql": ("row", "table"), "mongo": ("document", "collection"), "redis": ("key", "")]
        let done = data.compactMap { d in env.copies.first { $0.id == d.id && $0.state == "done" }.map { (d, $0) } }
        guard !done.isEmpty else { return nil }
        let warnings = done.flatMap { d, c in (c.warnings ?? []).map { w in "\(env.services.first { $0.serviceId == d.service }?.name ?? d.name): \(w)" } }
        let databases = done.filter { $0.0.engine != nil }
        let counts = databases.flatMap { $0.1.counts ?? [] }
        func short(_ name: String) -> String { name.hasPrefix("public.") ? String(name.dropFirst(7)) : name }
        let differ = counts.filter { $0.source >= 0 && $0.target >= 0 && $0.source != $0.target }
        if !differ.isEmpty, from == .dokploy || env.cutover?.state == "switched" {
            return Result(text: "\(ImportWords.names(differ.map { short($0.name) }, max: 2)) \(differ.count > 1 ? "differ" : "differs")", warns: true,
                          detail: differ.map { "\(short($0.name)): \(Format.count($0.source)) on \(from.name), \(Format.count($0.target)) here" } + warnings)
        }
        if !warnings.isEmpty { return Result(text: Format.plural(warnings.count, "warning"), warns: true, detail: warnings) }
        let detail = databases.compactMap { d, c -> String? in
            guard let counts = c.counts, !counts.isEmpty, let (item, unit) = items[d.engine ?? ""] else { return nil }
            let total = Format.plural(counts.reduce(0) { $0 + max($1.target, 0) }, item)
            return "\(d.name): \(total)\(unit.isEmpty ? "" : " in \(Format.plural(counts.count, unit))")"
        }
        let counted = !databases.isEmpty && databases.count == data.count { $0.engine != nil }
            && databases.allSatisfy { ($0.1.counts ?? []).isEmpty == false && $0.1.counts!.allSatisfy { $0.source >= 0 && $0.target >= 0 } }
        if counted, differ.isEmpty { return Result(text: "Same as on \(from.name)", detail: detail) }
        return Result(at: done.compactMap(\.1.finishedAt).max(), detail: detail)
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
    /// Nil from an installation that switches from Railway alone.
    let source: MoveSource?
    let apps: [String]
    let databases: [String]
    let domains: [Domain]
    /// What stands in the way.
    let blocker: String?
    let hasToken: Bool
    /// All the data from Dokploy is here already.
    let copied: Bool?
    /// Apps that ran in the Swarm mode Global, which Dokploy cannot stop: until that is changed there, a switch that
    /// pauses the apps is refused.
    let global: [String]?

    var from: MoveSource { source ?? .railway }

    /// What a switch of several environments does: the same steps, for all of them at once.
    static func together(_ plans: [SwitchPlan]) -> SwitchPlan? {
        guard let first = plans.first else { return nil }
        func all(_ of: (SwitchPlan) -> [String]) -> [String] { plans.flatMap(of).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
        return SwitchPlan(source: first.source, apps: all(\.apps), databases: all(\.databases), domains: plans.flatMap(\.domains), blocker: plans.count == 1 ? first.blocker : nil,
                          hasToken: first.hasToken, copied: plans.allSatisfy { $0.copied == true }, global: all { $0.global ?? [] })
    }

    /// An environment of the move with what it does there: each pauses its own apps, or does not.
    struct Part { let name: String; let plan: SwitchPlan; let pause: Bool }

    /// The steps of a switch of several environments.
    static func steps(_ parts: [Part], copyTook: TimeInterval?, copy: Bool = true) -> [Step] {
        guard let plan = together(parts.map(\.plan)) else { return [] }
        let paused = parts.filter(\.pause), others = parts.filter { !$0.pause && !$0.plan.apps.isEmpty }
        var steps = plan.steps(pause: !paused.isEmpty, copyTook: copyTook, copy: copy)
        // Only some: then it is said which, and what that means for the rest.
        guard !others.isEmpty, let i = steps.firstIndex(where: { $0.id == .pause }),
              let note = together(paused.map(\.plan))?.steps(pause: true, copyTook: copyTook, copy: copy).first(where: { $0.id == .pause })?.note else { return steps }
        let losing = others.filter { copy && !$0.plan.databases.isEmpty }.map(\.name)
        steps[i].note = "Only \(ImportWords.names(paused.map(\.name))): \(note.prefix(1).lowercased())\(note.dropFirst())"
            + (losing.isEmpty ? "" : ". What is written in \(ImportWords.names(losing)) meanwhile is left behind")
        return steps
    }

    /// Pausing keeps what is written during the copy; without a copy, or while a person changes records,
    /// it only costs.
    func pausesAtFirst(copy: Bool = true) -> Bool { copy && !databases.isEmpty && !domains.contains { $0.mode == "manual" } }
    /// Whether the switch needs the token, or Dokploy's key, typed again. `owes`: an earlier try could not start all
    /// of the apps there again.
    func needsToken(pause: Bool, owes: Bool) -> Bool { !hasToken && (pause || (from == .dokploy ? owes : !databases.isEmpty)) }
    /// The records that were reviewed: the server refuses when Cloudflare has others by now.
    var reviewed: [String: String] {
        Dictionary(domains.compactMap { d in d.mode == "cloudflare" ? d.plan.map { (d.domainId.uuidString.lowercased(), $0.hash) } : nil }, uniquingKeysWith: { a, _ in a })
    }

    struct Step: Identifiable {
        enum Kind { case command, pause, copy, dns, certificate, proxy, hand }
        let id: Kind
        let title: String
        var note: String?
        /// The domains the step changes, each with its records.
        var domains: [Domain] = []
    }

    /// What it does, in order, under the same names as while it runs.
    func steps(pause: Bool, copyTook: TimeInterval?, copy: Bool = true) -> [Step] {
        let ours = domains.filter { $0.mode == "cloudflare" }, hand = domains.filter { $0.mode == "manual" }, proxied = ours.filter { $0.proxy == true }
        let data = !databases.isEmpty && copy
        // From Dokploy nothing may have been copied before, or only some of it: that tells no time.
        let unknown = data && from == .dokploy && (copied != true || copyTook == nil)
        var out: [Step] = []
        if data, from == .dokploy { out.append(Step(id: .command, title: "Run one command on Dokploy’s server", note: "You get it next. Nothing stops before it runs")) }
        if !apps.isEmpty {
            // As long as the copy takes, and a minute for the records and their certificates.
            let down = !hand.isEmpty ? "Down until you have changed the records below" : unknown ? "Down for as long as the copy takes"
                : "Down for \(Self.about((data ? copyTook ?? 60 : 0) + (ours.isEmpty ? 0 : 60)))"
            let swarm = global ?? [], more = swarm.count > 1
            let note = pause && !swarm.isEmpty ? "\(ImportWords.names(swarm)) ran in the Swarm mode Global, which \(from.name) cannot stop. Set \(more ? "them" : "it") to Replicated there, remove \(more ? "their services" : "its service") with docker service rm and deploy again first"
                : pause ? (!hand.isEmpty || !data ? down : "\(down), so that nothing written there is lost")
                : data ? "No downtime, but what is written there meanwhile is left behind" : "No downtime"
            out.append(Step(id: .pause, title: "Pause the apps on \(from.name)", note: note))
        }
        if !databases.isEmpty, !copy { out.append(Step(id: .copy, title: "Copy the data a last time", note: "What was written on \(from.name) since the last copy stays there")) }
        if data {
            out.append(Step(id: .copy, title: copied == true || from == .railway ? "Copy the data a last time" : "Copy the data",
                            note: "\(ImportWords.names(databases, max: 4)), with a backup of what is here first"))
        }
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
    static func about(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes <= 1 { return "about a minute" }
        return minutes < 90 ? "about \(minutes) minutes" : "about \(Int((Double(minutes) / 60).rounded())) hours"
    }
}
