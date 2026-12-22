import Foundation

/// Signing in from the Mac (ADR 0075's pairing, done in one step): the person's email and
/// password start a session, as the dashboard's sign-in does; the session asks for a pairing code,
/// as Account → Phones → Connect does; the code becomes this Mac's device token; the session ends.
/// The password is never kept, and the session lives only in this exchange's own cookie jar.
enum MacSignIn {
    struct Challenge: Sendable {
        let server: URL
        let email: String
        fileprivate let id: String
        fileprivate let session: URLSession
    }

    enum Outcome: Sendable {
        case paired(PairingLink)
        case needsCode(Challenge)
    }

    /// The address typed, as the installation's URL: https unless it names a development host.
    static func server(from text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.contains("://") {
            let host = text.split(separator: "/").first.map(String.init) ?? text
            let local = host.hasSuffix("localhost") || host.hasPrefix("localhost") || host.hasPrefix("127.") || host.hasSuffix(".test")
            text = (local ? "http://" : "https://") + text
        }
        guard let url = URL(string: text), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host() != nil else { return nil }
        // Only the origin: the dashboard's address may be pasted with a path.
        var components = URLComponents()
        components.scheme = scheme
        components.host = url.host()
        components.port = url.port
        return components.url
    }

    private struct Login: Encodable { let email: String; let password: String }
    private struct TwoStep: Encodable { let challenge: String; let code: String }
    private struct LoginAnswer: Decodable { let challenge: String?; let twoStep: Bool? }
    private struct Pairing: Decodable { let link: String }
    private struct Failure: Decodable { let error: String? }

    static func start(server: URL, email: String, password: String) async throws -> Outcome {
        let session = URLSession(configuration: .ephemeral)
        let answer: LoginAnswer = try await call(session, server, "POST", "/auth/login", Login(email: email, password: password))
        if answer.twoStep == true, let id = answer.challenge {
            return .needsCode(Challenge(server: server, email: email, id: id, session: session))
        }
        return .paired(try await pair(session, server))
    }

    static func finish(_ challenge: Challenge, code: String) async throws -> PairingLink {
        let _: Empty = try await call(challenge.session, challenge.server, "POST", "/auth/login/two-step",
                                      TwoStep(challenge: challenge.id, code: code))
        return try await pair(challenge.session, challenge.server)
    }

    /// A pairing code from the session, then the session's end. The link names the installation's
    /// public address; the Mac keeps the address it reached it on.
    private static func pair(_ session: URLSession, _ server: URL) async throws -> PairingLink {
        defer { Task { let _: Empty? = try? await call(session, server, "POST", "/auth/logout", Optional<Empty>.none) } }
        let pairing: Pairing = try await call(session, server, "POST", "/account/devices/pairing", Optional<Empty>.none)
        guard let given = PairingLink(text: pairing.link) else {
            throw APIError(status: 0, message: "The installation answered with a link this app cannot read.")
        }
        var components = URLComponents(url: URL(string: pairing.link)!, resolvingAgainstBaseURL: false)!
        components.queryItems = components.queryItems?.map { $0.name == "url" ? URLQueryItem(name: "url", value: server.absoluteString) : $0 }
        var link = components.url.flatMap(PairingLink.init) ?? given
        link.publicURL = given.server
        return link
    }

    private struct Setup: Encodable { let email: String; let password: String; let setupToken: String }
    private struct SetupState: Decodable { let needsSetup: Bool }

    /// Whether an installation waits for its owner account.
    static func needsOwner(_ server: URL) async throws -> Bool {
        let state: SetupState = try await call(URLSession(configuration: .ephemeral), server, "GET", "/setup", Optional<Empty>.none)
        return state.needsSetup
    }

    /// Makes the owner account of a new installation, and pairs with the session that gives.
    static func createOwner(server: URL, token: String, email: String, password: String) async throws -> PairingLink {
        let session = URLSession(configuration: .ephemeral)
        let _: Empty = try await call(session, server, "POST", "/setup", Setup(email: email, password: password, setupToken: token))
        return try await pair(session, server)
    }

    private static func call<T: Decodable, B: Encodable>(_ session: URLSession, _ server: URL, _ method: String, _ path: String, _ body: B?) async throws -> T {
        var request = URLRequest(url: server.appending(path: "/api/v1" + path))
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            let own = ["127.0.0.1", "localhost"].contains(server.host() ?? "")
            switch (error as? URLError)?.code {
            case .notConnectedToInternet where !own: throw APIError(status: 0, message: "This Mac is offline.")
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
                throw APIError(status: 0, message: "The certificate of this address is not valid.")
            default: throw APIError(status: 0, message: "\(server.host() ?? "The installation") could not be reached.")
            }
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            if status == 404, message == nil { throw APIError(status: status, message: "No Servera installation answers at \(server.host() ?? "that address").") }
            throw APIError(status: status, message: message)
        }
        if data.isEmpty { return try JSONDecoder().decode(T.self, from: Data("{}".utf8)) }
        return try APIClient.jsonDecoder.decode(T.self, from: data)
    }
}
