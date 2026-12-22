import SwiftUI

/// How people sign in here besides a password (`GET /settings/sign-in`).
struct SignInSettings: Decodable, Sendable {
    struct Policy: Decodable, Sendable { let providersOnly: Bool }
    let providers: [SignInProvider]
    let policy: Policy
    let redirectUri: String
    let samlEntityId: String?
    let samlAcsUrl: String?
}

struct GroupMapping: Codable, Sendable, Equatable {
    var group: String
    var workspaceId: UUID
    var role: String
}

struct SignInProvider: Decodable, Sendable, Identifiable, Equatable {
    let id: UUID
    let kind: String
    let name: String
    let issuer: String?
    let clientId: String?
    let hasSecret: Bool?
    let samlMetadataUrl: String?
    let hasSamlMetadata: Bool?
    let allowedDomains: [String]
    let trustEmail: Bool?
    let joinWorkspaceId: UUID?
    let joinRole: String
    let groupsClaim: String?
    let groupMappings: [GroupMapping]
    let requireGroup: Bool?
    let scim: Bool
}

/// What is saved: a whole provider, except its secret and its metadata, which stay when left out.
struct SaveProvider: Encodable, Sendable {
    var kind: String
    var name: String
    var issuer: String?
    var clientId: String?
    var clientSecret: String?
    var samlMetadataUrl: String?
    var samlMetadata: String?
    var allowedDomains: [String]
    var trustEmail: Bool
    var joinWorkspaceId: UUID?
    var joinRole: String
    var groupsClaim: String?
    var groupMappings: [GroupMapping]
    var requireGroup: Bool

    /// As it is saved now, to change one thing of it.
    init(_ p: SignInProvider) {
        kind = p.kind
        name = p.name
        issuer = p.issuer
        clientId = p.clientId
        allowedDomains = p.allowedDomains
        trustEmail = p.trustEmail == true
        joinWorkspaceId = p.joinWorkspaceId
        joinRole = p.joinRole
        groupsClaim = p.groupsClaim
        groupMappings = p.groupMappings
        requireGroup = p.requireGroup == true
    }

    init(_ preset: ProviderPreset, _ f: ProviderForm, of p: SignInProvider?) {
        func filled(_ text: String) -> String? { text.trimmed.isEmpty ? nil : text.trimmed }
        kind = preset == .github || preset == .saml ? preset.rawValue : "oidc"
        name = f.name.trimmed
        if kind == "oidc" {
            issuer = f.issuer(for: preset)
            clientId = f.clientId.trimmed
            clientSecret = filled(f.secret)
        }
        if kind == "saml" {
            if f.pasted { samlMetadata = filled(f.metadata) } else { samlMetadataUrl = filled(f.metadataUrl) }
        }
        allowedDomains = f.domainList
        // Entra never says that an address was checked; the addresses of one tenant are the tenant's own.
        trustEmail = preset == .microsoft || (preset == .oidc && f.trust)
        // Only people of a domain can come without an invitation.
        joinWorkspaceId = f.domainList.isEmpty ? nil : f.join
        joinRole = f.role
        groupsClaim = p?.groupsClaim
        groupMappings = p?.groupMappings ?? []
        requireGroup = p?.requireGroup ?? false
    }
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    fileprivate func match(_ pattern: String) -> [String]? {
        guard let expression = try? NSRegularExpression(pattern: pattern), let found = expression.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<found.numberOfRanges).map { Range(found.range(at: $0), in: self).map { String(self[$0]) } ?? "" }
    }
}

/// The providers the dialog knows by name: each asks for what that provider calls it (a tenant, an
/// Okta domain, a Keycloak realm) and makes the issuer from it. Any other is a plain OpenID Connect
/// issuer, or SAML metadata.
enum ProviderPreset: String, CaseIterable, Identifiable {
    case google, microsoft, okta, keycloak, github, oidc, saml
    var id: Self { self }

    var label: String {
        switch self {
        case .google: "Google"
        case .microsoft: "Microsoft Entra ID"
        case .okta: "Okta"
        case .keycloak: "Keycloak"
        case .github: "GitHub"
        case .oidc: "Another with OpenID Connect"
        case .saml: "Another with SAML"
        }
    }

    /// What it is called once it is picked.
    var short: String { self == .oidc ? "OpenID Connect" : self == .saml ? "SAML" : label }

    fileprivate static let googleIssuer = "https://accounts.google.com"
    fileprivate static let microsoftIssuer = #"^https://login\.microsoftonline\.com/([^/]+)/v2\.0/?$"#
    fileprivate static let keycloakIssuer = #"^(https?://.+)/realms/([^/]+)/?$"#
    fileprivate static let oktaIssuer = #"^https://([^/]+\.(?:okta|oktapreview|okta-emea)\.com)/?$"#

    /// What a saved provider was made as, read back from its issuer.
    init(of p: SignInProvider) {
        let issuer = p.issuer ?? ""
        self = if p.kind == "github" { .github } else if p.kind == "saml" { .saml }
            else if issuer == Self.googleIssuer || issuer == Self.googleIssuer + "/" { .google }
            else if issuer.match(Self.microsoftIssuer) != nil { .microsoft }
            else if issuer.match(Self.oktaIssuer) != nil { .okta }
            else if issuer.match(Self.keycloakIssuer) != nil { .keycloak } else { .oidc }
    }
}

/// What the dialog asks for; the secret of a saved provider is never read back.
struct ProviderForm {
    var name: String
    var tenant = "", okta = "", keycloak = "", realm = "", issuer: String
    var clientId: String, secret = ""
    var metadataUrl: String, metadata = ""
    /// The metadata is pasted, not fetched from its URL.
    var pasted: Bool
    var domains: String
    var trust: Bool
    /// The workspace that people of the domains join by themselves; nil: only with an invitation.
    var join: UUID?
    var role: String

    init(_ preset: ProviderPreset, _ p: SignInProvider?) {
        let saved = p?.issuer ?? ""
        name = p?.name ?? (preset == .oidc || preset == .saml ? "" : preset == .microsoft ? "Microsoft" : preset.label)
        issuer = saved
        tenant = saved.match(ProviderPreset.microsoftIssuer)?[1] ?? ""
        okta = saved.match(ProviderPreset.oktaIssuer)?[1] ?? ""
        let found = saved.match(ProviderPreset.keycloakIssuer)
        keycloak = found?[1] ?? ""
        realm = found?[2] ?? ""
        clientId = p?.clientId ?? ""
        metadataUrl = p?.samlMetadataUrl ?? ""
        pasted = p?.hasSamlMetadata == true && metadataUrl.isEmpty
        domains = (p?.allowedDomains ?? []).joined(separator: ", ")
        trust = p?.trustEmail ?? false
        join = p?.joinWorkspaceId
        role = p?.joinRole ?? "member"
    }

    var domainList: [String] {
        var seen = Set<String>()
        return domains.lowercased().split { " ,;\n\t".contains($0) }.map { $0.hasPrefix("@") ? String($0.dropFirst()) : String($0) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// A tenant that anyone with a Microsoft account is in would let everyone in.
    var sharedTenant: Bool { ["common", "organizations", "consumers"].contains(tenant.trimmed.lowercased()) }

    /// The address the provider answers OpenID Connect on.
    func issuer(for preset: ProviderPreset) -> String {
        func bare(_ text: String) -> String { text.trimmed.replacing(#/^https?:\/\//#, with: "").replacing(#/\/+$/#, with: "") }
        switch preset {
        case .google: return ProviderPreset.googleIssuer
        case .microsoft: return "https://login.microsoftonline.com/\(tenant.trimmed)/v2.0"
        case .okta: return "https://\(bare(okta))"
        case .keycloak: return "\(keycloak.trimmed.hasPrefix("http://") ? "http" : "https")://\(bare(keycloak))/realms/\(realm.trimmed)"
        default: return issuer.trimmed
        }
    }

    /// Whether everything the provider needs is there.
    func complete(_ preset: ProviderPreset, saved: SignInProvider?) -> Bool {
        func has(_ fields: String...) -> Bool { fields.allSatisfy { !$0.trimmed.isEmpty } }
        guard has(name) else { return false }
        let client = has(clientId) && (saved != nil || has(secret))
        return switch preset {
        case .google: client
        case .microsoft: client && has(tenant)
        case .okta: client && has(okta)
        case .keycloak: client && has(keycloak, realm)
        case .github: true
        case .oidc: client && has(issuer)
        case .saml: pasted ? saved?.hasSamlMetadata == true || has(metadata) : has(metadataUrl)
        }
    }
}

extension SignInProvider {
    /// Where it is, for telling two of a kind apart: "acme.okta.com".
    var place: String {
        if kind == "github" { return "This Servera’s GitHub App" }
        guard let address = kind == "saml" ? samlMetadataUrl : issuer, !address.isEmpty else { return "SAML, from pasted metadata" }
        return URL(string: address)?.host() ?? address
    }

    /// Whom it is for, when it is not for everyone.
    var people: String? {
        guard let first = allowedDomains.first else { return nil }
        return "@\(first)\(allowedDomains.count > 1 ? " and \(allowedDomains.count - 1) more" : "")"
    }
}

/// A provider's mark in the text's colour; a key or a shield for one Servera does not know by name.
struct ProviderMark: View {
    let preset: ProviderPreset
    var size: CGFloat = 20

    // Google's and Keycloak's from Simple Icons (CC0-1.0), Microsoft's squares and Okta's ring drawn.
    private static let paths: [ProviderPreset: String] = [
        .google: "M12.48 10.92v3.28h7.84c-.24 1.84-.853 3.187-1.787 4.133-1.147 1.147-2.933 2.4-6.053 2.4-4.827 0-8.6-3.893-8.6-8.72s3.773-8.72 8.6-8.72c2.6 0 4.507 1.027 5.907 2.347l2.307-2.307C18.747 1.44 16.133 0 12.48 0 5.867 0 .307 5.387.307 12s5.56 12 12.173 12c3.573 0 6.267-1.173 8.373-3.36 2.16-2.16 2.84-5.213 2.84-7.667 0-.76-.053-1.467-.173-2.053H12.48z",
        .microsoft: "M1 1h10.4v10.4H1zM12.6 1H23v10.4H12.6zM1 12.6h10.4V23H1zM12.6 12.6H23V23H12.6z",
        .okta: "M12 1a11 11 0 1 0 0 22 11 11 0 0 0 0-22zm0 16.5a5.5 5.5 0 1 1 0-11 5.5 5.5 0 0 1 0 11z",
        .keycloak: "m18.742 1.182-12.493.002C4.155 4.784 2.079 8.393 0 12.002c2.071 3.612 4.162 7.214 6.252 10.816l12.49-.004 3.089-5.404h2.158v-.002H24L23.996 6.59h-2.168zM8.327 4.792h2.081l1.04 1.8-3.12 5.413 3.117 5.403-1.035 1.81H8.327a2047.566 2047.566 0 0 1-4.168-7.204C5.547 9.606 6.937 7.2 8.327 4.792Zm6.241 0 2.086.003c1.393 2.405 2.78 4.813 4.166 7.222l-4.167 7.2h-2.08c-.382-.562-1.038-1.808-1.038-1.808l3.123-5.405-3.124-5.413z",
    ]

    var body: some View {
        Group {
            if preset == .github {
                Image("logo-github").renderingMode(.template).resizable().scaledToFit().foregroundStyle(.fg)
            } else if let path = Self.paths[preset] {
                Drawn(path: DSSVGPath.parse(path)).fill(.fg, style: FillStyle(eoFill: true))
            } else {
                Icon(preset == .saml ? .shieldCheck : .keyRound, size: size).foregroundStyle(.fgMuted)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct Drawn: Shape {
        let path: Path
        func path(in rect: CGRect) -> Path { path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24)) }
    }
}
