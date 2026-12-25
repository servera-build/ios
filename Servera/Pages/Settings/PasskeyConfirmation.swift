import AuthenticationServices
import CryptoKit
import Foundation

/// A passkey confirms what the password does (ADR 0130 in the main repository). It belongs to the dashboard's
/// address, which no app can name as its own, so the dashboard asks for it in the system's web sheet and hands
/// back a code. Only who made the challenge can use that code (PKCE): one that comes from anywhere else is worth
/// nothing.
struct PasskeyConfirmation: Sendable {
    static let scheme = "servera"

    let verifier: String
    var challenge: String { Self.text(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    init(verifier: String = text(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })) { self.verifier = verifier }

    /// No passkey can be asked for from here: the password is.
    struct Unusable: LocalizedError { var errorDescription: String? { "Your passkey cannot be used from here." } }

    /// The code the dashboard's page gave the sheet, `servera://confirmed?code=…`.
    static func code(in link: URL) -> String? {
        guard isAnswer(link) else { return nil }
        return URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// One the system hands to the app itself is an answer nobody waits for: only the sheet's own counts.
    static func isAnswer(_ link: URL) -> Bool { link.scheme?.lowercased() == scheme && link.host()?.lowercased() == "confirmed" }

    /// Whether the sheet can ask at that address. Browsers use passkeys over HTTPS or on the computer itself,
    /// and a name under localhost is the server only for an app on the same computer.
    static func opens(_ page: URL, from server: URL) -> Bool {
        switch page.scheme {
        case "https": page.host() != nil && (!isLocal(page) || isLocal(server))
        case "http": isLocal(page) && isLocal(server)
        default: false
        }
    }

    private static func isLocal(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return host == "localhost" || host.hasSuffix(".localhost") || host.wholeMatch(of: /127(\.\d{1,3}){3}/) != nil || host == "::1"
    }

    private static func text(_ data: Data) -> String {
        data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}

extension APIClient {
    /// For ten minutes this device may do what asks who it is.
    func confirm(_ identity: Identity) async throws { try await send("POST", "/me/confirm", body: identity.trimmed) }

    /// The same with a passkey. `ask` opens the dashboard's page and gives the link it ended with.
    @MainActor
    func confirm(withPasskey ask: (URL) async throws -> URL) async throws {
        struct Page: Decodable, Sendable { let url: URL }
        let own = PasskeyConfirmation()
        let page: Page
        do { page = try await post("/me/confirm/browser", body: ["challenge": own.challenge]) } catch let error as APIError where [404, 409].contains(error.status) {
            // The last one was removed, or works at another address only.
            throw PasskeyConfirmation.Unusable()
        }
        guard PasskeyConfirmation.opens(page.url, from: server) else { throw PasskeyConfirmation.Unusable() }
        let link: URL
        do { link = try await ask(page.url) } catch let error as ASWebAuthenticationSessionError {
            throw error.code == .canceledLogin ? CancellationError() : PasskeyConfirmation.Unusable()
        }
        // Nobody waits for it any more.
        try Task.checkCancellation()
        guard let code = PasskeyConfirmation.code(in: link) else { throw PasskeyConfirmation.Unusable() }
        try await send("POST", "/me/confirm", body: ["browserCode": code, "verifier": own.verifier])
    }
}
