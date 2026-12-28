import SwiftUI

/// A public domain of a service, with what its DNS says (GET /services/{id}/domains).
struct ServiceDomain: Decodable, Sendable, Identifiable {
    struct DNS: Decodable, Sendable {
        let state: String?
        let detail: String?
        let found: [String]?
        let checkedAt: Date?
        let certExpiresAt: Date?
        let provider: String?
        let dnsHost: String?
    }
    struct Record: Decodable, Sendable, Hashable {
        let type: String
        let name: String
        let value: String
    }
    /// A record in Cloudflare's own words: what it is, where it leads, whether the proxy stands before it.
    struct ProxiedRecord: Decodable, Sendable, Hashable {
        let type: String
        let content: String
        let proxied: Bool
        var proxy: String { proxied ? "Proxied" : "DNS only" }
    }
    struct Cloudflare: Decodable, Sendable {
        let appliedAt: Date?
        let created: [ProxiedRecord]?
        let previous: [ProxiedRecord]?
        /// Cloudflare's proxy was on before, and goes back on once the domain is live.
        var proxy: Bool?
        /// Why it is not, though the domain is live.
        var proxyTrouble: String?
        /// It went off again because nobody was served through it, and stays off until a person turns it on.
        var proxyHeld: Bool?
        var isProxied: Bool { created?.contains(where: \.proxied) == true }
    }
    /// The visitors' limit (ADR 0063).
    struct Limit: Codable, Sendable, Hashable {
        let requests: Int
        let windowSeconds: Int

        static let windows: [(seconds: Int, label: String, short: String)] = [(1, "Second", "s"), (60, "Minute", "min"), (3600, "Hour", "hr")]

        var words: String {
            "\(Format.count(requests))/\(Self.windows.first { $0.seconds == windowSeconds }?.short ?? "\(windowSeconds)s")"
        }
    }

    let id: UUID
    let hostname: String
    let kind: String
    let targetPort: Int?
    let protected: Bool?
    let rateLimit: Limit?
    let records: [Record]?
    let dns: DNS?
    let cloudflare: Cloudflare?
    let cloudflareZone: String?
    /// Its name on the computer a private installation runs on (ADR 0099), until it is published.
    let localHostname: String?

    var state: String { dns?.state ?? "unchecked" }
    var isProtected: Bool { protected == true }
    var shown: String { localHostname ?? hostname }
    /// Every name under a wildcard is an address, it is none itself (ADR 0061).
    var isWildcard: Bool { hostname.hasPrefix("*.") }
    /// Its records are not there, or lead somewhere else.
    var toMake: Bool { ["missing", "elsewhere", "proxied"].contains(state) }
    /// It needs a hand, or some time.
    var isOff: Bool { !["live", "local", "unchecked"].contains(state) }

    /// It works. Local is as far as a domain comes whose certificate is not a public one.
    var isSettled: Bool { ["live", "local"].contains(state) }

    /// It works, and yet the proxy is not back on.
    var isProxyStuck: Bool { isSettled && cloudflare?.proxyTrouble?.isEmpty == false }

    /// How it is, in words: only live is the good state, and local is an address of this computer.
    var condition: (label: String, tone: Tone, busy: Bool) {
        switch state {
        case "live": ("Live", .success, false)
        case "local": ("On this computer only", .neutral, false)
        case "ready": (dns?.provider == "Cloudflare" ? "Waiting for Cloudflare" : "Waiting for certificate", .warning, true)
        case "proxied": ("Behind Cloudflare proxy", .warning, false)
        case "elsewhere": (dns?.provider.map { "Points to \($0)" } ?? "Points elsewhere", .warning, false)
        case "missing": ("No DNS record", .warning, false)
        case "error": ("Check failed", .danger, false)
        default: ("Checking…", .neutral, true)
        }
    }

    /// What is unusual about it: "team only · 100/min · port 3000".
    var facts: String {
        [isProtected ? "team only" : nil, rateLimit?.words, targetPort.map { "port \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    /// The zone its records are made in: "acme.dev" for "www.acme.dev" with the record "www".
    private var zone: String {
        guard let name = records?.first?.name, !name.isEmpty, name != "@", name != hostname else { return hostname }
        return String(hostname.dropFirst(name.count + 1))
    }

    /// What is to be done for it, or how it is when nothing is: one or two sentences.
    var advice: String {
        // The resolver's own words, without the addresses of its sockets.
        if let detail = dns?.detail, detail.hasPrefix("The DNS lookup failed") {
            return "\(detail.replacing(/\.$/, with: "").replacing(#/: .*: /#, with: ": ")). Servera asks again by itself."
        }
        // The row says already that there is none. On a network of its own nobody told Servera the address.
        if state == "missing", (records ?? []).isEmpty { return "Make an A record for \(hostname) with this server’s address." }
        guard let records, !records.isEmpty, ["missing", "elsewhere", "unchecked"].contains(state) else { return dns?.detail ?? "" }
        let many = records.count > 1, inCloudflare = dns?.dnsHost == "Cloudflare"
        let place = inCloudflare ? "in Cloudflare" : "where \(zone) is managed"
        let make = state == "elsewhere" ? "Change its DNS record to \(many ? "these" : "this one") \(place)" : "Make \(many ? "these DNS records" : "this DNS record") \(place)"
        // Behind the proxy its certificate cannot be issued.
        return "\(make)\(inCloudflare ? ", set to DNS only (grey cloud) until it is live" : ""). Servera looks for \(many ? "them" : "it") by itself."
    }

    /// What to make is known, and not where it leads: nobody told Servera the server's address.
    var isAddressUnknown: Bool { records?.contains { $0.value.contains(" ") } == true }

    /// What a lookup found, without the dots DNS ends its names with.
    var found: String? {
        guard let found = dns?.found, !found.isEmpty else { return nil }
        return found.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }.joined(separator: " · ")
    }
}

/// A port on the internet that leads to one of the service's (GET /services/{id}/tcp-proxies).
struct ServicePort: Decodable, Sendable, Identifiable {
    let id: UUID
    let domain: String
    let publicPort: Int
    let applicationPort: Int
    /// What a database speaks there; nothing for a plain port.
    let `protocol`: String?
    let requireTls: Bool?
    var address: String { "\(domain):\(publicPort)" }
}

/// The public addresses of a service. Each list has its own failure: one that cannot be read does
/// not hide the other.
@MainActor
@Observable
final class ServiceAddresses {
    private(set) var domains: [ServiceDomain]?
    private(set) var ports: [ServicePort]?
    private(set) var domainsFailure: String?
    private(set) var portsFailure: String?
    let settings: ServiceSettings

    init(_ settings: ServiceSettings) { self.settings = settings }

    var isRead: Bool { (domains != nil || domainsFailure != nil) && (ports != nil || portsFailure != nil) }
    func domain(_ id: UUID) -> ServiceDomain? { domains?.first { $0.id == id } }

    func load() async {
        // A database has no domains.
        if !settings.isDatabase { await loadDomains() }
        await loadPorts()
    }

    func loadDomains() async {
        do { domains = try await settings.client.get("\(settings.path)/domains", query: settings.query); domainsFailure = nil } catch is CancellationError {
        } catch { if domains == nil { domainsFailure = error.localizedDescription } }
    }

    func loadPorts() async {
        do { ports = try await settings.client.get("\(settings.path)/tcp-proxies", query: settings.query); portsFailure = nil } catch is CancellationError {
        } catch { if ports == nil { portsFailure = error.localizedDescription } }
    }

    /// Puts what the server answered into the list; the service's own address follows.
    func put(_ domain: ServiceDomain) {
        withAnimation(.panel) {
            if let i = domains?.firstIndex(where: { $0.id == domain.id }) { domains?[i] = domain } else { domains = (domains ?? []) + [domain] }
        }
        follow()
    }

    func put(_ port: ServicePort) {
        withAnimation(.panel) {
            if let i = ports?.firstIndex(where: { $0.id == port.id }) { ports?[i] = port } else { ports = (ports ?? []) + [port] }
        }
        follow()
    }

    func remove(_ id: UUID) {
        withAnimation(.leave) {
            domains?.removeAll { $0.id == id }
            ports?.removeAll { $0.id == id }
        }
        follow()
    }

    private func follow() { Task { await settings.project.loadServices() } }

    /// One change to a domain that answers with the domain as it is then.
    func change(_ id: UUID, _ method: String, _ path: String = "", _ body: JSONValue = .object([:])) async throws {
        put(try await settings.client.call(method, "/domains/\(id.uuidString)\(path)", body: body) as ServiceDomain)
    }
}
