import SwiftUI

/// The services of a project (docs/design.md, "The map").
struct MapPage: View {
    let project: ProjectModel
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    @State private var refit = 0
    @State private var arranging = false

    /// How far from the foot the changes pill floats.
    private var foot: CGFloat { wide ? 24 : 12 }
    private var mayChange: Bool { session.reads(project) }

    var body: some View {
        GeometryReader { geo in
            let count = project.services?.count ?? 0
            ZStack {
                Rectangle().fill(.bg)
                if let services = project.services {
                    ServiceMap(project: project, services: services, room: room(geo), mayChange: mayChange, refit: refit)
                    if services.isEmpty { EmptyProject(project: project).safeAreaPadding(geo.safeAreaInsets) }
                } else if let failure = project.failure {
                    PageError(failure) { await project.load() }
                } else {
                    Waiting()
                }
            }
            .ignoresSafeArea()
            .contextMenu {
                if mayChange {
                    Button("Add…") { route.add() }
                    if count > 1 { Button("Arrange") { Task { await arrange() } }.disabled(arranging) }
                }
                if count > 0 { Button("Show Everything") { refit += 1 } }
            }
        }
        .overlay(alignment: .topLeading) { MovingPanel(project: project).padding(.leading, wide ? 16 : 12).padding(.top, 8) }
        .overlay(alignment: .bottom) { ChangesPill(project: project).padding(.bottom, foot) }
        .takesFolders(project)
        .id(project.environmentID)
    }

    /// What the bar and the pills cover, and a little air at the sides.
    private func room(_ geo: GeometryProxy) -> EdgeInsets {
        let side = wide ? (geo.size.width * 0.06).rounded() : 16
        let pill = foot + (Size.target > 40 ? 56 : 44)
        return EdgeInsets(top: geo.safeAreaInsets.top + 32, leading: geo.safeAreaInsets.leading + side,
                          bottom: geo.safeAreaInsets.bottom + pill + 24, trailing: geo.safeAreaInsets.trailing + side)
    }

    private struct Arranged: Decodable, Sendable {
        struct Point: Decodable, Sendable { let x: Double; let y: Double }
        let before: [String: Point]
    }

    /// Lays the map out again from its lines: apps above what they use, databases at the bottom. The
    /// cards glide to their places, and Put Back takes them to where they were.
    private func arrange() async {
        guard !arranging else { return }
        arranging = true
        defer { arranging = false }
        do {
            let answer: Arranged = try await project.client.call("POST", "/projects/\(project.id.uuidString)/arrange", query: project.query)
            await project.loadServices()
            refit += 1
            toasts.show("Arranged", action: "Put Back") {
                Task {
                    do {
                        for (id, p) in answer.before { try await project.client.patch("/services/\(id)", body: ["canvasX": p.x, "canvasY": p.y]) }
                    } catch { toasts.fail(error) }
                    await project.loadServices()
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
