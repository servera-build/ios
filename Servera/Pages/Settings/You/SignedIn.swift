import Foundation

/// What `GET /me/security` says about signing in.
/// The account's passkeys (ADR 0111): `GET /account/passkeys`.
struct AccountPasskeys: Decodable, Sendable, Equatable {
    struct Passkey: Decodable, Sendable, Equatable, Identifiable {
        let id: UUID
        let name: String
        /// The dashboard's name it was made at: it works there only.
        let host: String
        let usable: Bool
        let createdAt: Date
        let lastUsedAt: Date?

        var facts: [String?] { ["Added \(Format.ago(createdAt))", usable ? "For \(host)" : nil] }
        var note: String? { usable ? nil : "Made at \(host). It does not work here." }
    }

    /// Where a browser can add one. Nil: nowhere, as at a bare address.
    var origin: String?
    var passkeys: [Passkey] = []

    /// How many there are, and how many of them work when that is not all.
    var count: String {
        let usable = passkeys.count { $0.usable }
        return usable == passkeys.count ? "\(usable)" : "\(usable) of \(passkeys.count) work here"
    }
    /// Where there are none and none can be made there is nothing to show.
    var shown: Bool { origin?.isEmpty == false || !passkeys.isEmpty }
}

struct AccountSecurity: Decodable, Sendable, Equatable {
    struct Browser: Decodable, Sendable, Equatable, Identifiable {
        let id: String
        let userAgent: String
        let ip: String
        let createdAt: Date
        let lastSeenAt: Date?
    }

    struct Provider: Decodable, Sendable, Equatable, Identifiable {
        let id: UUID
        let kind: String
        let name: String
        let connected: Bool
    }

    let twoStep: Bool
    /// False for an account that an identity provider made: its second step is the provider's too.
    let password: Bool?
    /// Why the address cannot be changed, empty when it can. An older installation has nothing to change it with.
    let emailFixed: String?
    let recoveryCodesLeft: Int
    let sessions: [Browser]
    let providers: [Provider]?
}

/// A place the account is signed in: a browser, or the app on a phone, a tablet or a Mac.
struct SignedIn: Identifiable, Equatable {
    enum Shape { case laptop, tablet, phone }

    let id: String
    let isApp: Bool
    let name: String
    let shape: Shape
    let current: Bool
    let lastSeen: Date?
    /// What tells it from another one like it, a line each.
    let facts: [String]

    /// Everywhere the account is signed in: this device first, then by when each was last used.
    static func all(_ browsers: [AccountSecurity.Browser], _ devices: [SetDevice], this: UUID) -> [SignedIn] {
        let browsers = browsers.map { b in
            SignedIn(id: b.id, isApp: false, name: browserName(b.userAgent), shape: browserShape(b.userAgent), current: false, lastSeen: b.lastSeenAt,
                     facts: [b.ip, "Signed in \(Format.ago(b.createdAt))"])
        }
        let apps = devices.map { d in
            SignedIn(id: d.id.uuidString, isApp: true, name: "Servera on \(d.name)", shape: appShape(d.model), current: d.id == this, lastSeen: d.lastUsedAt,
                     facts: [d.model, "Connected \(Format.ago(d.createdAt))", d.notifications == true ? "Gets notifications" : ""])
        }
        return (browsers + apps).sorted { ($0.current ? 1 : 0, $0.lastSeen ?? .distantPast) > ($1.current ? 1 : 0, $1.lastSeen ?? .distantPast) }
    }

    private static let browsers = [("Edg(e|A|iOS)?/", "Edge"), ("OPR/|Opera", "Opera"), ("SamsungBrowser/", "Samsung Internet"), ("Firefox/|FxiOS/", "Firefox"),
                                   ("Chrome/|CriOS/", "Chrome"), ("Safari/", "Safari")]
    private static let systems = [("iPhone", "iPhone"), ("iPad", "iPad"), ("Android", "Android"), ("Macintosh|Mac OS X", "Mac"), ("Windows", "Windows"),
                                  ("CrOS", "ChromeOS"), ("Linux", "Linux")]

    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    /// "Safari on Mac", from what a browser calls itself; a program by its own name ("curl").
    static func browserName(_ agent: String) -> String {
        let system = systems.first { has(agent, $0.0) }?.1
        if let browser = browsers.first(where: { has(agent, $0.0) })?.1 { return system.map { "\(browser) on \($0)" } ?? browser }
        let own = agent.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        return own.isEmpty || own == "Mozilla" || own == agent ? "Unknown browser" : own
    }

    private static func browserShape(_ agent: String) -> Shape {
        if has(agent, "iPad") || (has(agent, "Android") && !has(agent, "Mobile")) { return .tablet }
        return has(agent, "iPhone|Android") ? .phone : .laptop
    }

    /// An app is paired with its device's model: "iPhone 17 Pro", "iPad Air", "MacBook Pro", "iMac"; "samsung SM-X710" on Android.
    private static func appShape(_ model: String) -> Shape { has(model, "^(Mac|iMac)") ? .laptop : has(model, #"^iPad|\b(Tablet|Pad|SM-[TX]\d)"#) ? .tablet : .phone }
}
