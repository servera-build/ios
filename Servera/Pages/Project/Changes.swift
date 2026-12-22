import SwiftUI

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
