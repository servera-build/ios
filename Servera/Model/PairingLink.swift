import Foundation

/// What the dashboard's QR code holds: `servera://pair?url=…&id=…&code=…` (ADR 0075 in
/// servera-build/servera). The installation's address, its id, and a code that works once,
/// for two minutes.
struct PairingLink: Equatable, Sendable {
    let server: URL
    let installationID: UUID
    let code: String
    /// The address the installation calls itself, when the link was asked for at another one.
    var publicURL: URL?

    init?(_ link: URL) {
        guard link.scheme == "servera", link.host() == "pair",
              let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let address = value("url"), let server = URL(string: address),
              server.scheme == "https" || server.scheme == "http",
              let id = value("id").flatMap(UUID.init(uuidString:)),
              let code = value("code"), !code.isEmpty
        else { return nil }
        self.server = server
        self.installationID = id
        self.code = code
    }

    /// A link pasted as text, as copied from anywhere.
    init?(text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url)
    }
}

extension PairingLink: Identifiable {
    var id: String { code }
}
