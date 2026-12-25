import CryptoKit
import Foundation
import Security

/// The keys that open notifications (ADR 0077 in servera-build/servera). For each installation it
/// notifies, the app makes an X25519 key pair; the installation seals each notification to the
/// public half with HPKE, and the relay and Apple carry only ciphertext. The private half stays in
/// the Keychain, in a group the app shares with its notification service extension, which opens
/// what arrives.
enum PushBox {
    /// HPKE's info string; the server uses the same one.
    static let info = Data("servera push v1".utf8)
    static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly

    /// The Keychain group the app and its extension share, from Info.plist (it carries the team's
    /// prefix). Empty in a build without the entitlement: the app's own group then.
    static var accessGroup: String? {
        (Bundle.main.object(forInfoDictionaryKey: "ServeraKeychainGroup") as? String).flatMap { $0.isEmpty || $0.hasPrefix("$(") ? nil : $0 }
    }

    /// Where the keys and grants live. The iPhone shares `accessGroup` with its extensions for
    /// everything; the Mac shares a group only for these, in the data protection keychain its
    /// notification extension can read, and keeps its device tokens where they were.
    private static var keyGroup: String? {
        #if os(macOS)
        (Bundle.main.object(forInfoDictionaryKey: "ServeraPushKeychainGroup") as? String).flatMap { $0.isEmpty || $0.hasPrefix("$(") ? nil : $0 }
        #else
        accessGroup
        #endif
    }

    private static let keyService = "build.servera.push-key"
    private static let grantService = "build.servera.push-grant"

    // MARK: Keys

    /// A new key for the installation, replacing any it had; returns the public half.
    static func makeKey(for installation: UUID) throws -> Data {
        let key = Curve25519.KeyAgreement.PrivateKey()
        try store(key.rawRepresentation, service: keyService, account: installation)
        return key.publicKey.rawRepresentation
    }

    static func key(for installation: UUID) -> Curve25519.KeyAgreement.PrivateKey? {
        read(service: keyService, account: installation).flatMap { try? .init(rawRepresentation: $0) }
    }

    // MARK: Grants

    static func saveGrant(_ grant: String, for installation: UUID) throws {
        try store(Data(grant.utf8), service: grantService, account: installation)
    }

    static func grant(for installation: UUID) -> String? {
        read(service: grantService, account: installation).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Forgets the installation's key and grant: its notifications no longer open here.
    static func forget(_ installation: UUID) {
        remove(service: keyService, account: installation)
        remove(service: grantService, account: installation)
    }

    // MARK: Opening

    /// Opens a notification's payload: `e` the sealed bytes (encapsulated key, then ciphertext),
    /// `i` the installation whose key opens them. Nil when it is not one, or the key is gone.
    static func open(_ userInfo: [AnyHashable: Any]) -> PushPayload? {
        guard let sealedText = userInfo["e"] as? String, let sealed = Data(base64Encoded: sealedText), sealed.count > 32,
              let installationText = userInfo["i"] as? String, let installation = UUID(uuidString: installationText),
              let key = key(for: installation)
        else { return nil }
        do {
            var recipient = try HPKE.Recipient(privateKey: key, ciphersuite: suite, info: info, encapsulatedKey: sealed.prefix(32))
            let plain = try recipient.open(sealed.dropFirst(32))
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .custom { d in
                let text = try d.singleValueContainer().decode(String.self)
                let f = ISO8601DateFormatter()
                f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = f.date(from: text) { return date }
                f.formatOptions = [.withInternetDateTime]
                return f.date(from: text) ?? .now
            }
            let payload = try decoder.decode(PushPayload.self, from: plain)
            // What opened must say it is for the installation whose key opened it.
            return payload.installation == installation ? payload : nil
        } catch {
            return nil
        }
    }

    // MARK: Keychain

    private static func base(service: String, account: UUID) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.uuidString,
        ]
        if let keyGroup {
            q[kSecAttrAccessGroup as String] = keyGroup
            #if os(macOS)
            q[kSecUseDataProtectionKeychain as String] = true
            #endif
        }
        return q
    }

    private static func store(_ data: Data, service: String, account: UUID) throws {
        remove(service: service, account: account)
        var q = base(service: service, account: account)
        // After the first unlock: a notification arrives on a locked phone too. Never synced.
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        q[kSecValueData as String] = data
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw PushBoxError(status: status) }
    }

    private static func read(service: String, account: UUID) -> Data? {
        var q = base(service: service, account: account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    private static func remove(service: String, account: UUID) {
        SecItemDelete(base(service: service, account: account) as CFDictionary)
    }
}

struct PushBoxError: Error, LocalizedError {
    let status: OSStatus
    var errorDescription: String? { "The notification key could not be kept in the Keychain (\(status))." }
}

/// What a notification says, once opened: the server's phonePayload.
struct PushPayload: Decodable, Sendable {
    let v: Int
    let type: String
    let severity: String?
    let title: String
    let body: String
    let time: Date?
    let installation: UUID
    let project: UUID?
    let environment: UUID?
    let service: UUID?
    let node: String?
    /// A question of an agent, which a tap opens.
    let approval: UUID?

    /// The app's link to the place the notification is about (Destination in the app).
    var link: String {
        var c = URLComponents()
        c.scheme = "servera"
        c.host = "open"
        var items = [URLQueryItem(name: "installation", value: installation.uuidString)]
        if let approval {
            c.queryItems = items + [URLQueryItem(name: "at", value: "/approve/\(approval.uuidString.lowercased())")]
            return c.url?.absoluteString ?? ""
        }
        if let project { items.append(URLQueryItem(name: "project", value: project.uuidString)) }
        if let environment { items.append(URLQueryItem(name: "environment", value: environment.uuidString)) }
        if let service {
            items.append(URLQueryItem(name: "service", value: service.uuidString))
            if type.hasPrefix("deployment.") { items.append(URLQueryItem(name: "tab", value: "deployments")) }
            if type.hasPrefix("backup.") { items.append(URLQueryItem(name: "tab", value: "backups")) }
        } else if project == nil, let node {
            items.append(URLQueryItem(name: "at", value: "/servers/\(node)"))
        } else if type == "platform.administrators" {
            items.append(URLQueryItem(name: "at", value: "/settings/administrators"))
        }
        c.queryItems = items
        return c.url?.absoluteString ?? ""
    }
}

import UserNotifications

extension PushBox {
    /// Puts what an installation sealed into the notification the phone shows: its title and
    /// text, its thread, and the link a tap opens. False when it does not open here; the content
    /// keeps the relay's placeholder then. The notification service extension runs this on every
    /// notification that arrives.
    static func reveal(into content: UNMutableNotificationContent, from userInfo: [AnyHashable: Any]) -> Bool {
        guard let payload = open(userInfo) else { return false }
        let words = PushWords(type: payload.type, title: payload.title, body: payload.body, sent: payload.time)
        content.title = words.title
        content.body = words.body
        content.threadIdentifier = payload.project?.uuidString ?? "platform"
        content.userInfo = ["link": payload.link, "type": payload.type]
        content.relevanceScore = payload.severity == "critical" ? 1 : payload.severity == "warning" ? 0.6 : 0.2
        if payload.severity == "info" { content.sound = nil }
        return true
    }
}
