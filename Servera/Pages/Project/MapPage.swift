import SwiftUI

/// The services of a project (docs/design.md, "The map").
struct MapPage: View {
    let project: ProjectModel
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @State private var refit = 0

    var body: some View {
        GeometryReader { geo in
            let room = EdgeInsets(top: geo.safeAreaInsets.top + 32, leading: 0, bottom: max(geo.safeAreaInsets.bottom, 24) + 64, trailing: 0)
            ZStack {
                Rectangle().fill(.bg)
                if let services = project.services {
                    ServiceMap(project: project, services: services, room: room, refit: refit)
                    if services.isEmpty { EmptyProject() }
                } else if let failure = project.failure {
                    PageError(failure) { await project.load() }
                } else {
                    Waiting()
                }
            }
            .ignoresSafeArea()
            .contextMenu {
                Button("Add…") { route.adding = .init() }
                Button("Arrange") { Task { await arrange() } }.disabled((project.services?.count ?? 0) < 2)
                Button("Show Everything") { refit += 1 }.disabled((project.services ?? []).isEmpty)
            }
        }
        .overlay(alignment: .bottom) { ChangesPill(project: project).padding(.bottom, wide ? 24 : 12) }
        .id(project.environmentID)
    }

    private struct Arranged: Decodable, Sendable {
        struct Point: Decodable, Sendable { let x: Double; let y: Double }
        let before: [String: Point]
    }

    /// Lays the map out again from its lines: apps above what they use, databases at the bottom. Undo
    /// puts every card back.
    private func arrange() async {
        do {
            let answer: Arranged = try await project.client.call("POST", "/projects/\(project.id.uuidString)/arrange", query: project.query)
            await project.loadServices()
            refit += 1
            toasts.show("Arranged", action: "Undo") {
                Task {
                    for (id, p) in answer.before { if let id = UUID(uuidString: id) { try? await project.move(id, to: CGPoint(x: p.x, y: p.y)) } }
                    refit += 1
                }
            }
        } catch { toasts.fail(error) }
    }
}

/// What stands on the map of a project with nothing in it.
struct EmptyProject: View {
    @Environment(Route.self) private var route

    var body: some View {
        Button { route.adding = .init() } label: { Label("Add Your First Service", .plus) }
            .buttonStyle(.pill(.primary, .tall))
    }
}

/// The mark, while something is read for longer than a blink.
struct Waiting: View {
    @State private var shown = false

    var body: some View {
        Mark(motion: .loop).frame(width: 40, height: 40).foregroundStyle(.fgSubtle)
            .opacity(shown ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                withAnimation(.surface) { shown = true }
            }
            .accessibilityLabel("Loading")
    }
}

/// Saved, not live yet (docs/design.md, "Changes"): one pill at the foot, in the same place on the
/// map and in a service.
struct ChangesPill: View {
    let project: ProjectModel
    /// Inside a service, only its own.
    var only: UUID?
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let waiting = project.changed.filter { only == nil || $0.id == only }
        ZStack {
            if !waiting.isEmpty {
                HStack(spacing: 4) {
                    Dot(.change)
                    Text(Format.plural(waiting.reduce(0) { $0 + $1.pending }, "change")).type(.body, .semibold).monospacedDigit().foregroundStyle(.fg)
                        .padding(.horizontal, 8)
                        .contentTransition(.numericText())
                    WorkButton("Deploy", .primary, .small) { try await deploy(waiting) }
                }
                .padding(.leading, 20)
                .padding([.trailing, .vertical], 6)
                .glass()
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.panel, value: waiting.map(\.id))
    }

    private func deploy(_ waiting: [CanvasService]) async throws {
        struct Body: Encodable, Sendable { let services: [UUID] }
        struct Answer: Decodable, Sendable {
            struct Failure: Decodable, Sendable { let name: String; let error: String }
            let failed: [Failure]?
        }
        let answer: Answer = try await project.client.call("POST", "/projects/\(project.id.uuidString)/changes/deploy", query: project.query, body: Body(services: waiting.map(\.id)))
        for failure in answer.failed ?? [] { toasts.fail("\(failure.name): \(failure.error)") }
        await project.loadServices()
    }
}
