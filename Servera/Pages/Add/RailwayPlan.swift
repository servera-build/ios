import Foundation

/// A project of a Railway account, as the token sees it.
struct RailwayProject: Decodable, Sendable, Identifiable, Hashable {
    struct Environment: Decodable, Sendable, Identifiable, Hashable { let id: String; let name: String }
    let id: String
    let name: String
    let services: Int
    let environments: [Environment]
}

/// What the import would make of it (POST /import/railway/plan).
struct RailwayPlan: Decodable, Sendable {
    struct Env: Decodable, Sendable {
        let railwayId: String
        let name: String
        let services: [Service]
    }
    struct Service: Decodable, Sendable {
        struct Config: Decodable, Sendable {
            struct Source: Decodable, Sendable { let type: String?; let repo: String?; let image: String? }
            let source: Source?
        }
        let railwayId: String
        let name: String
        let kind: String
        let template: String?
        let config: Config?
        let volumeMount: String?
        let warnings: [String]
        let dataCopy: Bool
        // From here on not every installation says it.
        let becomes: String?
        let uses: [String]?
    }
    struct Domain: Decodable, Sendable {
        let environment: String
        let hostname: String
        let service: String
        let state: String?
        let provider: String?
        /// A service here has it already.
        let taken: Bool?
    }
    let projectName: String
    let environments: [Env]
    let domains: [Domain]?

    var isEmpty: Bool { environments.allSatisfy(\.services.isEmpty) }
    var remarks: [String] { environments.flatMap { $0.services.flatMap { s in s.warnings.map { "\(s.name): \($0)" } } } }
}

/// What of a Railway project comes over: everything, but for what a person left out (whatComes.ts).
struct RailwayChoice: Equatable {
    /// Environments and services by their Railway ID, domains by their name.
    var environments: Set<String> = []
    var services: Set<String> = []
    var domains: Set<String> = []

    /// Everything comes, except the environments Railway made for pull requests.
    init(_ project: RailwayProject) {
        let previews = project.environments.filter { Pattern.has(#"(^|-)pr-\d+$"#, $0.name, caseless: true) }
        environments = previews.count == project.environments.count ? [] : Set(previews.map(\.id))
    }
}

extension Set {
    mutating func toggle(_ element: Element) { if remove(element) == nil { insert(element) } }
}

struct RailwayComing {
    /// One service, whichever environments it is in; its settings are those of the first.
    struct Service: Identifiable {
        let id: String
        let plan: RailwayPlan.Service
        /// The environments it is in, when that is not all of them.
        let only: [String]
        /// What a person has to see to, each thing once.
        let remarks: [String]
        let comes: Bool
        /// The services that come and use it.
        let usedBy: [String]
    }
    struct Domain: Identifiable {
        let plan: RailwayPlan.Domain
        let comes: Bool
        /// It cannot come: its service stays, or a service here has it already.
        let fixed: Bool
        var id: String { plan.hostname }
    }

    let services: [Service]
    let databases: [Service]
    let domains: [Domain]

    init(_ plan: RailwayPlan, without left: RailwayChoice) {
        let envs = plan.environments.filter { !left.environments.contains($0.railwayId) }
        var order: [String] = []
        var seen: [String: (plan: RailwayPlan.Service, envs: [String], remarks: [String], uses: Set<String>)] = [:]
        for env in envs {
            for s in env.services {
                if seen[s.railwayId] == nil { order.append(s.railwayId) }
                var at = seen[s.railwayId] ?? (s, [], [], [])
                at.envs.append(env.name)
                at.remarks += s.warnings.filter { !at.remarks.contains($0) }
                at.uses.formUnion(s.uses ?? [])
                seen[s.railwayId] = at
            }
        }
        func comes(_ id: String) -> Bool { seen[id] != nil && !left.services.contains(id) }
        let all = order.map { id -> Service in
            let s = seen[id]!
            let files = s.plan.kind == "app" ? s.plan.volumeMount.map { ["The files in \($0) stay on Railway"] } ?? [] : []
            return Service(id: id, plan: s.plan, only: s.envs.count < envs.count ? s.envs : [], remarks: s.remarks + files, comes: comes(id),
                           usedBy: order.filter { $0 != id && comes($0) && seen[$0]!.uses.contains(id) }.map { seen[$0]!.plan.name })
        }.sorted { $0.plan.name.localizedStandardCompare($1.plan.name) == .orderedAscending }
        services = all.filter { $0.plan.kind != "database" }
        databases = all.filter { $0.plan.kind == "database" }
        domains = (plan.domains ?? []).compactMap { d in
            guard let service = envs.first(where: { $0.name == d.environment })?.services.first(where: { $0.name == d.service }) else { return nil }
            let fixed = d.taken == true || !comes(service.railwayId)
            return Domain(plan: d, comes: !fixed && !left.domains.contains(d.hostname), fixed: fixed)
        }.sorted { $0.plan.hostname < $1.plan.hostname }
    }

    var coming: [Service] { (services + databases).filter(\.comes) }
}
