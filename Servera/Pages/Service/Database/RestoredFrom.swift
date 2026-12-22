import SwiftUI

/// Who uses the database another one was restored from, and who will use the restored one once it is
/// deployed: a variable that leads to it is among the changes that wait.
struct RestoredUsers {
    let other: Service?
    let using: [Service]
    let waiting: [Service]

    init(_ services: [CanvasService], _ connections: [Connection], id: UUID, from: UUID, changes: [WaitingList.Entry] = []) {
        let all = services.map(\.service), apps = all.filter { $0.standbyOf == nil && $0.restoredFrom == nil }
        other = all.first { $0.id == from }
        using = apps.filter { app in connections.contains { $0.from == app.id && $0.to == from } }
        waiting = apps.filter { app in
            let waits = changes.first { $0.service.id == app.id }?.changes
            let keys = Set(((waits?.variables ?? []) + (waits?.shared ?? [])).map(\.key))
            return connections.contains { $0.from == app.id && $0.to == id && ($0.keys ?? []).contains(where: keys.contains) }
        }
    }

    /// "web and worker", "4 services", and what they do.
    static func who(_ names: [String]) -> String { names.count > 3 ? Format.plural(names.count, "service") : listed(names) }
}

/// On a database restored beside another one: that its data is still coming, then the tables the other
/// misses, on their way back into it, and who uses the other, with the way to have them use this one.
/// Their variables change, which a deployment brings to them. Once the tables are back this one has done
/// its work: using it now would lose what was written since.
struct RestoredFrom: View {
    let project: ProjectModel
    let item: CanvasService
    /// What waits for a deployment, as the page reads it (`waiting`).
    @Binding var changes: [WaitingList.Entry]
    /// Deployed from here: until that is live they still use the other.
    @State private var deployed: Set<UUID> = []
    @State private var deploying = false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts

    var body: some View {
        if let to = item.service.restoringTo {
            Pane { Row("Its data is still being restored", lead: Dot(.warning), value: "to \(BackupTime.sinceThen(to))") }
        } else if item.condition.serves, let from = item.service.restoredFrom, item.service.database?.engine != "postgres" || project.losses.known {
            // What it is for is not known without the lost tables; `LostTables` says when they cannot be read.
            users(from)
        }
    }

    private func users(_ from: UUID) -> some View {
        let services = project.services ?? []
        let all = RestoredUsers(services, project.connections, id: item.id, from: from, changes: Self.edited(project, item).isEmpty ? [] : changes)
        let going = services.filter { deployed.contains($0.id) && $0.condition.doing != nil }.map(\.service)
        let next = all.waiting.isEmpty ? going : all.waiting
        let loss = project.losses.all.missing(besides: item.id), back = project.losses.all.broughtBack(from: item.id)
        let done = loss == nil && !project.connections.contains { $0.to == item.id } ? back : nil
        let still = back == nil && all.other != nil && !all.using.isEmpty
        return Group {
            if loss != nil || done != nil || still || !next.isEmpty { Pane {
                if let loss { LossRow(project: project, loss: loss, onCopy: true) }
                if let done {
                    Row(done.backIn, stacks: size.isAccessibilitySize, trail: {
                        if session.isWorkspaceAdmin {
                            Button("Delete…") { route.asking = ServiceQuestion(kind: .delete, project: project.id, service: item.id) }.buttonStyle(.pill(.destructive, .small))
                        }
                    })
                }
                if let other = all.other, still {
                    Row("\(says(all.using)) \(other.name)", trail: {
                        if session.canDeploy { WorkButton("Use This One", .secondary, .small) { try await point(all.using) } }
                    })
                } else if !next.isEmpty {
                    Row("\(says(next)) this one from \(next.count == 1 ? "its" : "their") next deployment", lead: Dot(.change), trail: {
                        if session.canDeploy {
                            if deploying || all.waiting.isEmpty { Spinner().padding(.trailing, 8).accessibilityLabel("Deploying") } else {
                                Button("Deploy") { Task { await deploy(all.waiting) } }.buttonStyle(.pill(.secondary, .small))
                            }
                        }
                    })
                }
            } }
        }
    }

    /// Those that lead here and have variables that wait: whether they were pointed here is among those
    /// changes, by the variables' names. Empty for what was not restored.
    static func edited(_ project: ProjectModel, _ item: CanvasService) -> [String] {
        guard item.service.restoredFrom != nil else { return [] }
        return (project.services ?? []).filter { s in s.pending > 0 && s.variablesChanged == true && project.connections.contains { $0.from == s.id && $0.to == item.id } }
            .map { "\($0.id) \($0.pending)" }
    }

    private func says(_ who: [Service]) -> String { "\(RestoredUsers.who(who.map(\.name))) \(who.count == 1 ? "uses" : "use")" }

    private func point(_ users: [Service]) async throws {
        try await owner("Have \(RestoredUsers.who(users.map(\.name))) use \(item.service.name)")
        try await project.client.post("/services/\(item.id.uuidString)/use-instead", query: project.query)
        changes = (try? await WaitingList.of(project).services) ?? changes
        await project.loadServices()
    }

    private func deploy(_ waiting: [Service]) async {
        guard !deploying else { return }
        deploying = true
        defer { deploying = false }
        let ids = waiting.map(\.id)
        deployed.formUnion(ids)
        let (_, problems) = await project.deployChanges(of: ids, note: nil)
        if !problems.isEmpty { toasts.fail(problems.joined(separator: "\n")) }
    }
}
