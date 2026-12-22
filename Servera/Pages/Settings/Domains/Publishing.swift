import Foundation

/// Whether the installation is open to the internet, and what opens with it (GET /settings/publish,
/// ADR 0112). One on this Mac alone is published through a Cloudflare Tunnel in its owner's account.
struct Publishing: Decodable, Sendable, Equatable {
    struct Zone: Decodable, Sendable, Equatable {
        let name: String
        /// Why nothing can be published under it with this token.
        var problem: String?
    }
    struct Address: Decodable, Sendable, Equatable {
        let service: String
        let hostname: String
        /// It is made under the installation's domain, and changes with it; one of the service's own stays.
        let moves: Bool
        let protected: Bool
    }
    /// One line of what opens: whose address it is, and the address.
    struct Line: Equatable, Identifiable {
        let id: Int
        let name: String
        let address: String
        var teamOnly = false
        /// Every name under a wildcard is an address, it is none itself.
        var url: URL? { address.hasPrefix("*.") ? nil : URL(string: "https://\(address)") }
    }
    enum Step: Equatable { case token, domain, progress }

    var canPublish = false
    var canStop = false
    var panel = ""
    var base = ""
    var connected = false
    var zones: [Zone] = []
    var addresses: [Address] = []
    var open = false
    var problem: String?

    /// Where the dialog begins: with the token while none is of use, then with the domain.
    var step: Step {
        if !canPublish { return .progress }
        return connected && !zones.allSatisfy { $0.problem?.contains("token") == true } ? .domain : .token
    }
    /// Why the token that is there is of no use.
    var tokenProblem: String? {
        guard connected, step == .token else { return nil }
        return problem ?? zones.first?.problem ?? "The token reaches no domains."
    }
    var usable: [String] { zones.filter { $0.problem == nil }.map(\.name) }
    var unusable: [Zone] { zones.filter { $0.problem != nil } }

    /// What opens: as it is called now, or as it will be under a domain.
    func lines(under zone: String? = nil) -> [Line] {
        let moved = addresses.map { a -> Line in
            var name = a.hostname
            if let zone, a.moves, name.lowercased().hasSuffix(".\(base)".lowercased()) { name = "\(name.dropLast(base.count))\(zone)" }
            return Line(id: 0, name: a.service, address: name, teamOnly: a.protected)
        }
        return ([Line(id: 0, name: "Dashboard", address: zone.map { "servera.\($0)" } ?? panel)] + moved).enumerated()
            .map { Line(id: $0.offset, name: $0.element.name, address: $0.element.address, teamOnly: $0.element.teamOnly) }
    }

    /// The free name it was given leads nowhere until then; one of its own is not promised.
    static func waiting(_ name: String?) -> String? {
        guard let name, name.hasSuffix(".servera.run") else { return nil }
        return "\(name.breaking) opens when you publish"
    }

    /// Cloudflare's form for a token with what publishing needs chosen.
    static let newToken: String = {
        let keys = #"[{"key":"zone","type":"read"},{"key":"dns","type":"edit"},{"key":"argotunnel","type":"edit"}]"#
        let encoded = keys.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return "https://dash.cloudflare.com/profile/api-tokens?permissionGroupKeys=\(encoded)&accountId=*&zoneId=all&name=Servera"
    }()
}

extension Installation {
    /// Where everybody reaches the installation this Mac runs, while it is published. The app itself goes
    /// on at this Mac's own address, which needs no internet; what it opens and copies leads there.
    var publishedURL: URL? {
        get { local == nil ? nil : UserDefaults.standard.string(forKey: publishedKey).flatMap(URL.init(string:)) }
        nonmutating set { UserDefaults.standard.set(newValue?.absoluteString, forKey: publishedKey) }
    }
    private var publishedKey: String { "published-\(id.uuidString)" }
}
