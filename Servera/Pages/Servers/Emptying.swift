import SwiftUI

// Everything on a server moves to another one, its data with it (web/src/features/nodes/Emptying.tsx).

/// Where everything on a server goes, asked only when there is a choice.
struct ServerEmpty: View {
    let node: ServerNode
    let servers: ServersModel
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: UUID?

    /// The one Servera runs on first: it is the one that stays.
    private var takers: [ServerNode] {
        let all = (servers.list ?? []).filter { $0.id != node.id && $0.takesWork }
        return all.filter(\.leads) + all.filter { !$0.leads }
    }

    var body: some View {
        // One that was chosen and went away is waited for: another never takes its place unasked.
        let takers = takers, to = chosen == nil ? takers.first : takers.first { $0.id == chosen }
        let only = takers.count == 1 ? to : nil
        QuestionFrame(only.map { "Move Everything to \($0.name)?" } ?? "Move Everything From \(node.name)?",
                      text: "Services with data go one after the other, and each is away while its data is copied. Nothing new starts here.",
                      action: "Move", danger: false, ready: to != nil) {
            guard let to else { return }
            // One of before moves only what keeps no data: that is another question, asked in its place.
            guard try await servers.empty(node, to: to) else { throw CancellationError() }
            dismiss()
        } content: {
            if only == nil, !takers.isEmpty {
                VStack(spacing: 8) {
                    ForEach(takers) { server in
                        Choice(server.name, badge: server.publicAddress, on: server.id == to?.id) { withAnimation(.surface) { chosen = server.id } }
                    }
                }
            }
        }
    }
}

/// How far the move of everything is, and what could not move, each with why.
struct EmptyingRows: View {
    let node: ServerNode
    let emptying: ServerEmptying
    let volumes: [ServerContents.Volume]
    let servers: ServersModel
    @Environment(Route.self) private var route

    var body: some View {
        let stayed = emptying.stayed(volumes)
        if emptying.runs || !stayed.isEmpty {
            Pane {
                if emptying.runs {
                    Row(emptying.title, lead: Dot(.warning, busy: true), note: emptying.detail, whole: true) {
                        WorkButton("Stop", .secondary, .small) { try await servers.stopEmptying(node) }
                    }
                }
                ForEach(stayed, id: \.volume.id) { left, volume in
                    Row("\(left.name) stayed", lead: Dot(.warning), note: left.why, whole: true) {
                        route.go {
                            $0.enter(project: volume.projectId, environment: volume.environmentId)
                            $0.service = left.serviceId
                            $0.servicePlace = .settings
                            $0.section = "scale"
                        }
                    }
                }
            }
        }
    }
}

/// Everything on it was moved away. It can go once nothing leads there any more.
struct EmptiedRow: View {
    let node: ServerNode
    let emptying: ServerEmptying
    /// Nil until they are known.
    let names: NodeNames?
    let home: SystemHome?
    let remove: () -> Void

    var body: some View {
        Pane {
            Row("Everything moved to \(emptying.toName)", lead: Dot(.success), note: names?.still, whole: true) {
                if node.canGo(names, home) {
                    Button("Remove \(node.name)…", action: remove).buttonStyle(.pill(.secondary, .small))
                }
            }
        }
    }
}
