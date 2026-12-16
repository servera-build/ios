import Foundation

/// Creates services as the dashboard's command palette does (CommandPalette.tsx): to the right of the
/// cards already on the canvas, a cron job's schedule set before its first deploy, and the first
/// deploy started when the form asks for one.
struct ProjCreator {
    let context: ProjectContext
    let canvas: ProjCanvas?

    /// The created service, and why its first deploy failed when it did (the service stays).
    func create(_ input: ProjCreateService, deploy: Bool, schedule: String? = nil) async throws -> (ProjCreated, String?) {
        var input = input
        let spot = Self.nextFreePosition(canvas?.services ?? [])
        input.canvasX = spot.x
        input.canvasY = spot.y
        let client = context.client
        let created: ProjCreated = try await client.call("POST", "/projects/\(context.project.id.uuidString)/services", body: input)
        let path = "/services/\(created.id.uuidString)"
        if let schedule {
            // The schedule is a setting of the environment, set before the first deploy.
            var config: JSONValue = try await client.get(path + "/config", query: context.query)
            config["deploy.cronSchedule"] = .string(schedule)
            try await client.send("PUT", path + "/config", query: context.query, body: config)
        }
        var deployFailure: String?
        if deploy {
            do {
                try await client.send("POST", path + "/deployments", query: context.query)
            } catch {
                deployFailure = "Service created, but the first deploy failed: \(error.localizedDescription)"
            }
        }
        return (created, deployFailure)
    }

    /// The services of a template, created together (POST /projects/{id}/stacks/{key}).
    func createStack(_ key: String) async throws -> [ProjCreated] {
        try await context.client.call("POST", "/projects/\(context.project.id.uuidString)/stacks/\(key)", body: Empty())
    }

    // canvasLayout.ts: the grid a card occupies, for spreading cards placed on one spot.
    private static let nodeWidth = 292.0
    private static let gridX = nodeWidth + 48
    private static let gridY = 210.0
    private static let cardHeight = 190.0
    private static let columns = 4

    /// A free spot to the right of the cards, as the canvas lays them out (nextFreePosition).
    static func nextFreePosition(_ items: [ProjCanvas.Item]) -> (x: Double, y: Double) {
        guard !items.isEmpty else { return (0, 0) }
        let spots = layout(items)
        return (((spots.map(\.x).max() ?? 0) + gridX).rounded(), (spots.map(\.y).min() ?? 0).rounded())
    }

    /// Where each card shows: services stacked on one spot are spread onto a grid, and cards that
    /// overlap are nudged down (layoutPositions and separate).
    private static func layout(_ items: [ProjCanvas.Item]) -> [(x: Double, y: Double)] {
        var taken = Set<String>()
        func key(_ x: Double, _ y: Double) -> String { "\(Int(x.rounded())):\(Int(y.rounded()))" }
        var slot = 0
        var spots: [(x: Double, y: Double)] = []
        for item in items {
            var x = item.service.canvasX ?? 0
            var y = item.service.canvasY ?? 0
            if taken.contains(key(x, y)) {
                repeat {
                    x = Double(slot % columns) * gridX
                    y = Double(slot / columns) * gridY
                    slot += 1
                } while taken.contains(key(x, y))
            }
            taken.insert(key(x, y))
            spots.append((x, y))
        }
        var placed: [(x: Double, y: Double)] = []
        for spot in spots.sorted(by: { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }) {
            var q = spot
            var guardCount = 0
            while guardCount < 50, placed.contains(where: { abs($0.x - q.x) < nodeWidth + 24 && abs($0.y - q.y) < cardHeight + 24 }) {
                q.y += 24
                guardCount += 1
            }
            placed.append(q)
        }
        return placed
    }
}
