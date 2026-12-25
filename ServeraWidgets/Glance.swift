import Foundation

/// How everything is, for the status widget: the dashboard's one state and the first of what needs
/// someone (GET /needs, ADR 0101), of the installation the app shows.
struct Glance: Sendable {
    struct Need: Sendable, Identifiable {
        let id: String
        /// "api is down"
        let title: String
        /// Why, and where: "It ran out of memory · storefront".
        let reason: String?
        let place: String?
        let broken: Bool
        /// Where it is mended, as an address of the dashboard.
        let address: String

        init(id: String, title: String, reason: String?, place: String?, broken: Bool, address: String) {
            self.id = id
            self.title = title
            self.reason = reason.map(Words.brief)
            self.place = place
            self.broken = broken
            self.address = address
        }

        var line: String? {
            let parts = [reason, place].compactMap { $0 }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    enum State: Sendable, Equatable {
        case fine, needs, unknown, notConnected
    }

    var installation: UUID?
    /// The installation's address, only where the app knows more than one.
    var name: String?
    var state: State
    /// How many need someone, and the first of them.
    var count = 0
    var needs: [Need] = []
    /// What makes "All fine" true, in the server's words.
    var facts: [String] = []
    /// Why it cannot be told.
    var why: String?

    /// The state in the words of the bar.
    var word: Word {
        switch state {
        case .fine: Words.needs("fine", count: 0, broken: false)
        case .needs: Words.needs("needs", count: count, broken: needs.contains(where: \.broken))
        case .unknown: Words.needs("unknown", count: 0, broken: false)
        case .notConnected: Word("Not connected", .neutral)
        }
    }

    /// One thing alone is said itself, instead of being counted.
    var headline: String { state == .needs && count == 1 ? needs.first?.title ?? word.label : word.label }

    /// Under the headline, a line for each: why and where, or the first of several.
    var lines: [String] {
        switch state {
        case .fine: []
        case .needs: count == 1 ? [needs.first?.reason, needs.first?.place].compactMap { $0 }.filter { !$0.isEmpty } : needs.prefix(2).map(\.title)
        case .unknown, .notConnected: [why].compactMap { $0 }
        }
    }

    /// The same some time later, when nothing newer came: what was true then is not claimed any more.
    func stale(since: Date) -> Glance {
        guard state == .fine || state == .needs else { return self }
        return Glance(installation: installation, name: name, state: .unknown, why: "Last seen at \(Format.time(since, seconds: false))")
    }

    /// Opens what it speaks of: the one thing, or the list.
    var link: URL {
        if state == .needs, count == 1, let need = needs.first { return link(to: need) }
        return Self.link(installation, state == .needs ? [URLQueryItem(name: "show", value: "state")] : [])
    }

    func link(to need: Need) -> URL { Self.link(installation, [URLQueryItem(name: "at", value: need.address)]) }

    private static func link(_ installation: UUID?, _ more: [URLQueryItem]) -> URL {
        var url = URLComponents(string: "servera://open")!
        if let installation { url.queryItems = [URLQueryItem(name: "installation", value: installation.uuidString)] + more }
        return url.url!
    }
}

// MARK: - Asking

/// Asks the installation the app shows, with this phone's token.
enum GlanceLoader {
    struct List: Decodable {
        struct Need: Decodable {
            struct Action: Decodable { let url: String }
            let id: String
            let rank: String
            let title: String
            let detail: String?
            let `where`: String?
            /// What happened at one moment, when.
            let at: String?
            let atAbout: Bool?
            let action: Action

            /// "14 tables disappeared from postgres at 14:02"
            var says: String {
                guard let at, let date = try? Date(at, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: at.contains("."))) else { return title }
                return "\(title) \(Format.at(date, about: atAbout == true))"
            }
        }

        struct Fact: Decodable { let id: String; let text: String; let fresh: Bool }
        let state: String
        let count: Int
        let rows: [Need]
        let facts: [Fact]

        private enum Keys: CodingKey { case state, count, rows, facts }

        /// One row it cannot read is left out: the trouble in the others is still said.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            state = try c.decode(String.self, forKey: .state)
            count = try c.decode(Int.self, forKey: .count)
            rows = try c.decode(Each<Need>.self, forKey: .rows).items
            facts = c.each(.facts)
        }
    }

    private struct Project: Decodable { let id: UUID; let name: String; let failing: Int }
    private struct Refused: Error { let status: Int }

    static func load() async -> Glance {
        let directory = Keychain.directory()
        guard let installation = directory.shown else {
            return Glance(state: .notConnected, why: "Open Servera to connect")
        }
        let name = directory.installations.count > 1 ? installation.title : nil
        // The demo answers inside the app only (docs/demo.md).
        if installation.server.host() == "demo.servera.build" {
            return Glance(installation: installation.id, name: nil, state: .fine, facts: demo)
        }
        guard let token = Keychain.token(for: installation.id) else {
            return Glance(installation: installation.id, name: name, state: .notConnected, why: "Open Servera to sign in again")
        }
        do {
            return Glance(try await get(installation.server, "/needs", token: token) as List, installation: installation.id, name: name)
        } catch let refused as Refused where refused.status == 404 {
            // An installation from before it kept the list: what its projects say of themselves.
            if let projects: [Project] = try? await get(installation.server, "/projects", token: token) {
                let down = projects.filter { $0.failing > 0 }
                return Glance(installation: installation.id, name: name, state: down.isEmpty ? .fine : .needs, count: down.count, needs: down.map {
                    .init(id: $0.id.uuidString, title: "\($0.name) is down", reason: nil, place: nil, broken: true, address: "/projects/\($0.id.uuidString.lowercased())")
                })
            }
        } catch let refused as Refused where refused.status == 401 {
            return Glance(installation: installation.id, name: name, state: .notConnected, why: "Open Servera to sign in again")
        } catch {}
        return Glance(installation: installation.id, name: name, state: .unknown, why: "Servera does not answer")
    }

    static let demo = ["All 9 services online", "All 4 addresses answer", "Newest backup 2 hr ago", "Every disk has room"]

    private static func get<T: Decodable>(_ server: URL, _ path: String, token: String) async throws -> T {
        var request = URLRequest(url: server.appending(path: "/api/v1" + path), timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Refused(status: status) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

extension Glance {
    init(_ list: GlanceLoader.List, installation: UUID?, name: String?) {
        let rows = ["broken", "waiting"].flatMap { rank in list.rows.filter { $0.rank == rank } }.map { row in
            Need(id: row.id, title: row.says, reason: row.detail, place: row.where,
                 broken: row.rank == "broken", address: row.action.url)
        }
        self.init(installation: installation, name: name, state: list.state == "fine" ? .fine : list.state == "needs" ? .needs : .unknown,
                  count: list.count, needs: rows,
                  // How much traffic there is proves nothing; and a line has room for one thing each.
                  facts: list.facts.filter { $0.fresh && $0.id != "requests" }.map { String($0.text.prefix { $0 != ";" }) },
                  why: list.state == "unknown" ? "The last check is too old" : nil)
    }
}

extension Glance {
    /// What the widget gallery shows.
    static let sample = Glance(state: .fine, facts: GlanceLoader.demo)
}
