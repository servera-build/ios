import Foundation

/// What the status widget shows: the dashboard's status (Projects' "N issues"), for one installation.
struct Glance: Sendable {
    struct Issue: Sendable, Identifiable {
        enum Kind: Sendable { case project, server }
        let id: UUID
        let name: String
        let kind: Kind
        /// For a project, how many of its services are failing.
        var failing = 0
    }

    let installationID: UUID?
    let title: String
    let services: Int
    let running: Int
    let issues: [Issue]
    /// Why the installation could not be asked; what it said last stays out of the widget.
    var problem: String?

    static let sample = Glance(installationID: nil, title: "servera.example.com", services: 12, running: 12, issues: [])
    static let sampleIssues = Glance(installationID: nil, title: "servera.example.com", services: 12, running: 10, issues: [
        Issue(id: UUID(), name: "shop", kind: .project, failing: 1),
        Issue(id: UUID(), name: "worker-2", kind: .server),
    ])

    static func failed(_ title: String, _ id: UUID?, _ problem: String) -> Glance {
        Glance(installationID: id, title: title, services: 0, running: 0, issues: [], problem: problem)
    }
}

/// Asks the installation the app shows, with this phone's token, as the dashboard's status does:
/// projects with a failing service, and servers that are not online.
enum GlanceLoader {
    private struct Project: Decodable { let id: UUID; let name: String; let services: Int; let running: Int; let failing: Int }
    private struct Node: Decodable { let id: UUID; let name: String; let online: Bool? }

    static func load() async -> Glance {
        let directory = Keychain.directory()
        guard let installation = directory.shown else {
            return .failed("Servera", nil, "Open the app and connect it to an installation.")
        }
        // The demo (docs/demo.md) answers inside the app only; here it is as the app shows it.
        if installation.server.host() == "demo.servera.build" {
            return Glance(installationID: installation.id, title: installation.title, services: 9, running: 9, issues: [])
        }
        guard let token = Keychain.token(for: installation.id) else {
            return .failed(installation.title, installation.id, "Open the app to sign this phone in again.")
        }
        do {
            async let projects: [Project] = get(installation.server, "/projects", token: token)
            // Only administrators see the servers; for anyone else there are none to report.
            async let nodes: [Node]? = try? get(installation.server, "/nodes", token: token)
            let list = try await projects
            var issues = list.filter { $0.failing > 0 }.map { Glance.Issue(id: $0.id, name: $0.name, kind: .project, failing: $0.failing) }
            issues += (await nodes ?? []).filter { $0.online != true }.map { Glance.Issue(id: $0.id, name: $0.name, kind: .server) }
            return Glance(installationID: installation.id, title: installation.title,
                          services: list.reduce(0) { $0 + $1.services }, running: list.reduce(0) { $0 + $1.running }, issues: issues)
        } catch {
            return .failed(installation.title, installation.id, "Not reachable")
        }
    }

    private static func get<T: Decodable>(_ server: URL, _ path: String, token: String) async throws -> T {
        var request = URLRequest(url: server.appending(path: "/api/v1" + path), timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
