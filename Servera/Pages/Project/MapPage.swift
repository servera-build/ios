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
                    if services.isEmpty { EmptyProject(project: project).safeAreaPadding(geo.safeAreaInsets) }
                } else if let failure = project.failure {
                    PageError(failure) { await project.load() }
                } else {
                    Waiting()
                }
            }
            .ignoresSafeArea()
            .contextMenu {
                Button("Add…") { route.add() }
                Button("Arrange") { Task { await arrange() } }.disabled((project.services?.count ?? 0) < 2)
                Button("Show Everything") { refit += 1 }.disabled((project.services ?? []).isEmpty)
            }
        }
        .overlay(alignment: .topLeading) { MovingPanel(project: project).padding(.leading, wide ? 16 : 12).padding(.top, 8) }
        .overlay(alignment: .bottom) { ChangesPill(project: project).padding(.bottom, wide ? 24 : 12) }
        .takesFolders(project)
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
