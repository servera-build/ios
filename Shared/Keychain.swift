import Foundation
import Security

/// Device tokens live in the Keychain, one per installation, never in UserDefaults; they stay
/// on this iPhone (no iCloud sync) and are readable only after the first unlock. They are kept in
/// the group the app shares with its extensions (PushBox.accessGroup), so the widgets can ask the
/// installation how it is doing; so is the list of installations, which holds no secret.
enum Keychain {
    private static let service = "build.servera.device-token"
    private static let directoryService = "build.servera.installations"

    static func save(_ token: String, for installation: UUID) throws {
        delete(for: installation)
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: installation.uuidString,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(token.utf8),
        ]
        if let group = PushBox.accessGroup { query[kSecAttrAccessGroup as String] = group }
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    /// The installation's token, from whichever group holds it.
    static func token(for installation: UUID) -> String? {
        read(service: service, account: installation.uuidString, group: nil).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func delete(for installation: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: installation.uuidString,
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// Moves a token kept by an earlier build in the app's own group into the shared one, where the
    /// widgets find it.
    static func share(_ installation: UUID) {
        guard let group = PushBox.accessGroup,
              read(service: service, account: installation.uuidString, group: group) == nil,
              let token = token(for: installation)
        else { return }
        try? save(token, for: installation)
    }

    private static func read(service: String, account: String, group: String?) -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    // MARK: This Mac's own installation

    private static let recoveryService = "build.servera.recovery"

    /// The keys of the installation this Mac runs itself (ADR 0099), kept apart from its disk: its
    /// backups cannot be read without them.
    static func saveRecovery(_ file: Data, for installation: UUID) {
        deleteRecovery(for: installation)
        SecItemAdd([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: recoveryService,
            kSecAttrAccount as String: installation.uuidString,
            kSecAttrLabel as String: "Servera on this Mac: recovery keys",
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: file,
        ] as CFDictionary, nil)
    }

    static func hasRecovery(for installation: UUID) -> Bool {
        read(service: recoveryService, account: installation.uuidString, group: nil) != nil
    }

    static func deleteRecovery(for installation: UUID) {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: recoveryService,
            kSecAttrAccount as String: installation.uuidString,
        ] as CFDictionary)
    }

    // MARK: The installations, for the widgets

    /// What a widget needs to reach an installation: its address, and which one the app shows.
    struct Directory: Codable, Sendable {
        struct Entry: Codable, Sendable, Identifiable {
            let id: UUID
            let server: URL
            var title: String { server.host() ?? server.absoluteString }
        }
        var installations: [Entry]
        var current: UUID?

        var shown: Entry? { installations.first { $0.id == current } ?? installations.first }
    }

    static func saveDirectory(_ directory: Directory) {
        guard let data = try? JSONEncoder().encode(directory) else { return }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: directoryService,
            kSecAttrAccount as String: "list",
        ]
        SecItemDelete(query as CFDictionary)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        query[kSecValueData as String] = data
        if let group = PushBox.accessGroup { query[kSecAttrAccessGroup as String] = group }
        SecItemAdd(query as CFDictionary, nil)
    }

    static func directory() -> Directory {
        read(service: directoryService, account: "list", group: nil)
            .flatMap { try? JSONDecoder().decode(Directory.self, from: $0) } ?? Directory(installations: [], current: nil)
    }
}

struct KeychainError: Error, LocalizedError {
    let status: OSStatus
    var errorDescription: String? { "The token could not be kept in the Keychain (\(status))." }
}
