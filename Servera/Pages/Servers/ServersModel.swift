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
        // What was known of it is still true there, a move under way before all.
        if let old = known[installation.id] { (model.list, model.contents, model.home, model.movesHome, model.names) = (old.list, old.contents, old.home, old.movesHome, old.names) }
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
    /// Where Servera itself runs, and its move; what it said last stands while it does not answer.
    private(set) var home: SystemHome?
    /// False for an installation from before it could move (ADR 0115), nil until it has said so.
    private(set) var movesHome: Bool?
    /// Servera moves and does not answer now, as while it changes over.
    private(set) var homeAway = false
    /// The names that lead to a server, once they were asked for: none where that could not be said.
    private(set) var names: [UUID: NodeNames] = [:]
    /// Those whose names were asked for, whatever came of it.
    private(set) var namesAsked: Set<UUID> = []

    /// Counts what was changed here: an answer that was asked for before it is an old one.
    @ObservationIgnored private var changes = 0
    /// Counts the questions where Servera runs: only the last one's answer is of now.
    @ObservationIgnored private var homeAsks = 0

    private init(_ installation: Installation) { self.installation = installation }

    var client: APIClient { installation.client() }

    var lead: ServerNode? { list?.first { $0.leads } }

    /// How many there were tells what to show while they are read the next time.
    private var countKey: String { "servers-\(installation.id.uuidString)" }
    var lastCount: Int { max(1, UserDefaults.standard.integer(forKey: countKey)) }

    // MARK: Reading

    /// Reads again while a window shows them: closely while something is on its way.
    func run() async {
        async let servers: Void = runList()
        async let home: Void = runHome()
        _ = await (servers, home)
    }

    private func runList() async {
        while !Task.isCancelled {
            async let servers: Void = load()
            async let version: Void = loadUpgrade()
            _ = await (servers, version)
            let moving = upgrade?.nodesRunning == true || (list ?? []).contains { $0.joining || !$0.online }
            try? await Task.sleep(for: .seconds(moving || failure != nil ? 4 : 10))
        }
    }

    /// Servera is followed through its own move: while it is away the same is asked again.
    private func runHome() async {
        while !Task.isCancelled {
            await loadHome()
            let asked = Date.now
            // A move that begins meanwhile is not waited for.
            while !Task.isCancelled, Date.now.timeIntervalSince(asked) < (home?.pause ?? (movesHome == false ? 60 : 10)) - 0.5 {
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func loadHome() async {
        homeAsks += 1
        let asked = homeAsks, wasMoving = home?.moving == true
        do {
            let fresh: SystemHome = try await InstallationModel.patiently(wasMoving ? 5 : 15) { [client] in try await client.get("/system/home") }
            guard asked == homeAsks else { return }
            let arrived = wasMoving && !fresh.moving
            withAnimation(home == nil ? nil : .panel) {
                if fresh != home { home = fresh }
                homeAway = false
            }
            movesHome = true
            if arrived { await load() }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled || error.code == .notConnectedToInternet {
        } catch {
            guard asked == homeAsks else { return }
            if wasMoving {
                // Whatever stands in its place answers now: it is on its way.
                if !homeAway { withAnimation(.panel) { homeAway = true } }
            } else if (error as? APIError)?.status == 404 {
                (home, movesHome) = (nil, false)
            }
        }
    }

    func loadNames(_ id: UUID) async {
        do {
            let fresh: NodeNames = try await client.get("/nodes/\(id.uuidString)/names")
            if fresh != names[id] { withAnimation(.panel) { names[id] = fresh } }
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch let error as APIError where error.status == 404 {
            // One of before does not look, and there is nothing to say about it.
            names[id] = NodeNames()
        } catch {}
        namesAsked.insert(id)
    }

    func load() async {
        do {
            // Whoever does not administer the installation learns only the names, which are not these.
            let asked = changes
            let fresh: [ServerNode] = try await InstallationModel.patiently(20) { [client] in try await client.get("/nodes") }
            guard asked == changes else { return }
            // For whom a server builds is said only of a build server: it is read again before its page shows it.
            for node in fresh where node.builds && contents[node.id] != nil && list?.contains(where: { $0.id == node.id && !$0.builds }) == true {
                await loadContents(node.id)
            }
            guard asked == changes, !Task.isCancelled else { return }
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

    /// Makes it a build server, or an ordinary one again.
    func build(_ node: ServerNode, on: Bool) async throws {
        try await client.patch("/nodes/\(node.id.uuidString)", body: ["buildServer": on])
        await load()
    }

    /// Everything that can move by itself goes to the other servers, and nothing new comes here.
    func moveAway(from node: ServerNode) async throws -> ServerMoved {
        let moved: ServerMoved = try await client.call("POST", "/nodes/\(node.id.uuidString)/drain")
        await load()
        await loadContents(node.id)
        return moved
    }

    // MARK: Servera itself, and everything on a server

    private struct Target: Encodable, Sendable { let nodeId: UUID }

    /// What keeps Servera from moving there, asked before the question.
    func checkHome(_ node: ServerNode) async throws -> HomeCheck {
        try await client.post("/system/home/check", body: Target(nodeId: node.id))
    }

    func moveHome(to node: ServerNode, _ identity: Identity) async throws {
        struct Move: Encodable, Sendable { let nodeId: UUID; let password: String; let code: String }
        let started: HomeMove
        do {
            started = try await client.post("/system/home/move", body: Move(nodeId: node.id, password: identity.password, code: identity.trimmed.code))
        } catch where !(error is APIError) {
            // Only the answer may be lost.
            Task { await loadHome() }
            throw error
        }
        // It is under way, whatever becomes of the next look: from here on it is followed closely.
        withAnimation(.panel) {
            var now = home ?? SystemHome(nodeId: started.fromId, name: started.fromName)
            now.move = started
            home = now
        }
        await loadHome()
    }

    func cancelHomeMove() async throws {
        do { try await client.post("/system/home/move/cancel") } catch {
            await loadHome()
            throw error
        }
        await loadHome()
    }

    /// What Servera had on a server before it moved away from there.
    func deleteHomeCopy(on node: ServerNode) async throws {
        try await client.delete("/nodes/\(node.id.uuidString)/home-copy")
        await loadHome()
    }

    /// Has Servera change the records it can change itself.
    func pointNames(of node: ServerNode) async throws {
        let now: NodeNames = try await client.call("POST", "/nodes/\(node.id.uuidString)/names/point")
        withAnimation(.panel) { names[node.id] = now }
    }

    /// Moves everything on a server to another one, its data with it. False where the installation is of
    /// before that: there only what keeps no data moves (`moveAway`).
    func empty(_ node: ServerNode, to other: ServerNode) async throws -> Bool {
        struct Where: Encodable, Sendable { let toId: UUID }
        do {
            try await client.send("POST", "/nodes/\(node.id.uuidString)/empty", body: Where(toId: other.id))
        } catch let error as APIError where error.status == 404 && movesHome != true {
            movesHome = false
            return false
        }
        await load()
        await loadContents(node.id)
        return true
    }

    func stopEmptying(_ node: ServerNode) async throws {
        do { try await client.delete("/nodes/\(node.id.uuidString)/empty") } catch {
            await loadContents(node.id)
            throw error
        }
        await loadContents(node.id)
    }

    // MARK: Joining and leaving

    /// `address`: where an installation without a public address of its own finds the server.
    func add(_ name: String, behindRouter: Bool = false, address: String? = nil) async throws -> ServerJoin {
        struct New: Encodable, Sendable { let name: String; let noPublicAddress: Bool; let address: String? }
        let join: ServerJoin = try await client.post("/nodes", body: New(name: name, noPublicAddress: behindRouter, address: address))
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
        #if os(macOS)
        let host = HostClient.shared
        await host.refresh()
        if host.status?.mode == .node, host.status?.nodeID == node.id {
            // This Mac itself: while anybody needs it to get to Servera, its server stays too. Asked first, since
            // the app may go on at another address then, and this question with it.
            await loadHome()
            if home?.address?.leads(through: node) == true {
                throw APIError(status: 409, message: "Visitors still come in through \(node.name). Remove it when the address has moved.")
            }
            let servers = ServersModel.of(try await MacHome.shared.letGo(of: installation))
            try await servers.client.delete("/nodes/\(node.id.uuidString)")
            leave()
            // Another address has made the window anew, on the page of this server.
            if let route = MacWindows.shared.front?.route, route.place.server == node.id { route.home(.servers) }
            servers.drop(node.id)
            // Nothing of it stays behind. Its row says how far that is, and what is left when it could not go.
            Task {
                // The helper may be in the middle of its own look at the VM.
                for _ in 0..<30 {
                    do { return try await host.leave(nil) } catch { try? await Task.sleep(for: .seconds(2)) }
                    if host.status?.phase == .failed || host.status?.nodeID != node.id { return }
                }
            }
            return
        }
        #endif
        try await client.delete("/nodes/\(node.id.uuidString)")
        leave()
        drop(node.id)
    }

    private func drop(_ id: UUID) {
        changes += 1
        withAnimation(.panel) { list?.removeAll { $0.id == id } }
        (contents[id], names[id]) = (nil, nil)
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
