import SwiftUI

/// The servers of an installation, and what is done with them. One for every window, so that a page
/// opened again shows at once what it knew.
@MainActor
@Observable
final class ServersModel {
    @ObservationIgnored private static var known: [UUID: ServersModel] = [:]

    static func of(_ installation: Installation) -> ServersModel {
        // One that answers at another address by now is asked there.
        if let model = known[installation.id], model.installation.server == installation.server { return model }
        let model = ServersModel(installation)
        known[installation.id] = model
        return model
    }

    let installation: Installation
    private(set) var list: [ServerNode]?
    private(set) var failure: String?
    private(set) var upgrade: ServersUpgrade?
    private(set) var contents: [UUID: ServerContents] = [:]
    /// Why what runs on a server could not be read, while there is nothing to show.
    private(set) var contentsFailure: [UUID: String] = [:]

    /// Counts what was changed here: an answer that was asked for before it is an old one.
    @ObservationIgnored private var changes = 0

    private init(_ installation: Installation) { self.installation = installation }

    var client: APIClient { installation.client() }

    var lead: ServerNode? { list?.first { $0.leads } }

    /// How many there were tells what to show while they are read the next time.
    private var countKey: String { "servers-\(installation.id.uuidString)" }
    var lastCount: Int { max(1, UserDefaults.standard.integer(forKey: countKey)) }

    // MARK: Reading

    /// Reads again while a window shows them: closely while something is on its way.
    func run() async {
        while !Task.isCancelled {
            async let servers: Void = load()
            async let version: Void = loadUpgrade()
            _ = await (servers, version)
            let moving = upgrade?.nodesRunning == true || (list ?? []).contains { $0.joining || !$0.online }
            try? await Task.sleep(for: .seconds(moving ? 4 : 10))
        }
    }

    func load() async {
        do {
            // Whoever does not administer the installation learns only the names, which are not these.
            let asked = changes
            let fresh: [ServerNode] = try await client.get("/nodes")
            guard asked == changes else { return }
            if fresh != list { withAnimation(list == nil ? nil : .panel) { list = fresh } }
            failure = nil
            UserDefaults.standard.set(fresh.count, forKey: countKey)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if list == nil { failure = Unread.why(error) }
        }
    }

    private func loadUpgrade() async {
        guard let fresh: ServersUpgrade = try? await client.get("/system/upgrade"), fresh != upgrade else { return }
        upgrade = fresh
    }

    func loadContents(_ id: UUID) async {
        do {
            let fresh: ServerContents = try await client.get("/nodes/\(id.uuidString)/services")
            if fresh != contents[id] { withAnimation(contents[id] == nil ? nil : .panel) { contents[id] = fresh } }
            contentsFailure[id] = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if contents[id] == nil { contentsFailure[id] = Unread.why(error) }
        }
    }

    /// There is a newer Servera for it, or the one that leads has one already.
    func behind(_ node: ServerNode) -> Bool {
        guard let upgrade, !node.joining else { return false }
        return upgrade.available == true || (lead.map { $0.version != node.version } ?? false)
    }

    func told(_ needs: NeedsList?) -> ServersTold {
        ServersTold(needs: needs?.rows ?? [], updating: upgrade?.nodesRunning == true ? upgrade?.nodesCurrent : nil)
    }

    // MARK: Changing

    func take(_ node: ServerNode, new: Bool) async throws {
        try await client.patch("/nodes/\(node.id.uuidString)", body: ["schedulable": new])
        await load()
    }

    /// Everything that can move by itself goes to the other servers, and nothing new comes here.
    func moveAway(from node: ServerNode) async throws -> ServerMoved {
        let moved: ServerMoved = try await client.call("POST", "/nodes/\(node.id.uuidString)/drain")
        await load()
        await loadContents(node.id)
        return moved
    }

    func add(_ name: String, behindRouter: Bool) async throws -> ServerJoin {
        struct New: Encodable, Sendable { let name: String; let noPublicAddress: Bool }
        let join: ServerJoin = try await client.post("/nodes", body: New(name: name, noPublicAddress: behindRouter))
        await load()
        return join
    }

    /// A new command to join with; the one before it stops working.
    func newCommand(_ node: ServerNode) async throws -> ServerJoin {
        let join: ServerJoin = try await client.call("POST", "/nodes/\(node.id.uuidString)/token")
        // It has lost its connection, whatever was read before: the command waits for it to come back.
        changes += 1
        if let i = list?.firstIndex(where: { $0.id == node.id }) { list?[i].online = false }
        return join
    }

    /// `leave` goes away from its page before its row leaves the list.
    func remove(_ node: ServerNode, leave: () -> Void) async throws {
        try await client.delete("/nodes/\(node.id.uuidString)")
        leave()
        changes += 1
        withAnimation(.panel) { list?.removeAll { $0.id == node.id } }
        contents[node.id] = nil
        #if os(macOS)
        // This Mac itself: nothing of it stays behind. Its row says how far that is.
        let host = HostClient.shared
        await host.refresh()
        if host.status?.mode == .node, host.status?.nodeID == node.id { Task {
                // The helper may be in the middle of its own look at the VM.
                for _ in 0..<30 {
                    do { return try await host.leave(nil) } catch { try? await Task.sleep(for: .seconds(2)) }
                    if host.status?.phase == .failed || host.status?.nodeID != node.id { return }
                }
            }
        }
        #endif
    }

    /// Removes at once what Servera removes by itself in time: old images, and volumes nobody can put
    /// back. Says how much that was.
    func freeSpace(_ node: ServerNode) async throws -> Double {
        struct Outcome: Decodable, Sendable { let node: String; let bytes: Double?; let error: String? }
        var freed = 0.0
        for what in ["volume-gc", "image-gc"] {
            let outcomes: [Outcome]? = try await client.call("POST", "/system/\(what)")
            for outcome in outcomes ?? [] where outcome.node == node.name {
                if let error = outcome.error, !error.isEmpty { throw APIError(status: 0, message: error) }
                freed += outcome.bytes ?? 0
            }
        }
        await load()
        await loadContents(node.id)
        return freed
    }
}
