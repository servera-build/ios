import Foundation

/// Whether the installation is open to the internet, and what opens with it (GET /settings/publish,
/// ADR 0113). One on this Mac alone is published through a Cloudflare Tunnel in its owner's account.
struct Publishing: Decodable, Sendable, Equatable {
    struct Zone: Decodable, Sendable, Equatable {
        let name: String
        /// Why nothing can be published under it with this token.
        var problem: String?
    }
    /// The free name it can be published at, without a domain of one's own.
    struct Free: Decodable, Sendable, Equatable {
        struct Account: Decodable, Sendable, Equatable {
            let id: String
            let name: String
        }
        let name: String
        /// The Cloudflare accounts that could carry it.
        var accounts: [Account] = []
        /// Why the token cannot.
        var problem: String?
    }
    /// Where it can be published: the free name in one account, or a domain.
    struct Choice: Hashable {
        let name: String
        var account: String?
        let title: String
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
    var free: Free?
    var addresses: [Address] = []
    var open = false
    var problem: String?
    /// Private again, and what was made at Cloudflare is still being taken away; nil from a server of before
    /// it said so. What kept the last try from it.
    var closing: Bool?
    var closingProblem: String?

    /// Where the dialog begins: with the token while none is of use, then with the domain.
    var step: Step {
        if !canPublish { return .progress }
        guard connected else { return .token }
        if let free, free.problem == nil { return .domain }
        return zones.allSatisfy { $0.problem?.contains("token") == true } ? .token : .domain
    }
    /// Why the token that is there is of no use.
    var tokenProblem: String? {
        guard connected, step == .token else { return nil }
        return problem ?? free?.problem ?? zones.first?.problem ?? "The token reaches no domains."
    }
    /// The free name first, once for each account that could carry it, then the domains.
    var usable: [Choice] {
        let accounts = free.map { $0.problem == nil ? $0.accounts : [] } ?? []
        return accounts.map { Choice(name: free?.name ?? "", account: $0.id, title: "\(free?.name ?? "") (\(accounts.count > 1 ? $0.name : "free"))") }
            + zones.filter { $0.problem == nil }.map { Choice(name: $0.name, title: $0.name) }
    }
    var unusable: [Zone] {
        (free.flatMap { f in f.problem.map { [Zone(name: f.name, problem: $0)] } } ?? []) + zones.filter { $0.problem != nil }
    }

    /// What opens: as it is called now, or as it will be under a domain.
    func lines(under chosen: String? = nil) -> [Line] {
        let zone = chosen == free?.name ? nil : chosen // at the free name everything is called what it is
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
        guard let name, isFree(name) else { return nil }
        return "\(name.breaking) opens when you publish"
    }
    static func isFree(_ name: String) -> Bool { name.hasSuffix(".servera.run") }

    /// Cloudflare's form for a token with what publishing needs chosen.
    static let newToken: String = {
        let keys = #"[{"key":"argotunnel","type":"edit"},{"key":"workers_scripts","type":"edit"},{"key":"page","type":"edit"},{"key":"connectivity_directory","type":"admin"},{"key":"account_settings","type":"read"},{"key":"zone","type":"read"},{"key":"dns","type":"edit"}]"#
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
    /// It was made private then, and has not said yet that all it made at Cloudflare is gone.
    var closingSince: Date? {
        get { local == nil ? nil : UserDefaults.standard.object(forKey: closingKey) as? Date }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: closingKey) }
    }
    private var publishedKey: String { Self.published + id.uuidString }
    private var closingKey: String { Self.closing + id.uuidString }
    private static let published = "published-", closing = "closing-"

    private static var openKeys: [String] {
        UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix(published) || $0.hasPrefix(closing) }
    }
    /// Signing out leaves an installation as open as it is: this is known without anyone signed in.
    static var leftOpen: Bool { !openKeys.isEmpty }
    /// Forgets which are open, but for one: a Mac holds one installation at a time.
    static func forgetOpen(except id: UUID? = nil) {
        for key in openKeys where id.map({ !key.hasSuffix($0.uuidString) }) ?? true { UserDefaults.standard.removeObject(forKey: key) }
    }
}
