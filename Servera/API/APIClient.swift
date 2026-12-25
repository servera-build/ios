import Foundation

/// Servera's API (`/api/v1`), as one installation answers it. The contract is the OpenAPI
/// document each release publishes; this client reads only what the app shows.
struct APIClient: Sendable {
    let server: URL
    let token: String?

    static let jsonDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = ISO8601DateFormatter.withFraction.date(from: text) ?? ISO8601DateFormatter.plain.date(from: text) {
                return date
            }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a date: \(text)"))
        }
        return d
    }()

    func get<T: Decodable & Sendable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try await send("GET", path, query: query, body: Optional<Empty>.none)
    }

    func post<T: Decodable & Sendable, B: Encodable & Sendable>(_ path: String, body: B) async throws -> T {
        try await send("POST", path, body: body)
    }

    /// A POST with no body and no answer worth reading: an action such as redeploy or restart.
    func post(_ path: String, query: [String: String] = [:]) async throws {
        let _: Empty? = try await send("POST", path, query: query, body: Optional<Empty>.none)
    }

    /// A call with no body whose answer is read: an action that returns what it made.
    func call<T: Decodable & Sendable>(_ method: String, _ path: String, query: [String: String] = [:]) async throws -> T {
        try await send(method, path, query: query, body: Optional<Empty>.none)
    }

    /// Any call with a JSON body and a JSON answer: the screens' general way to the API.
    func call<T: Decodable & Sendable, B: Encodable & Sendable>(_ method: String, _ path: String, query: [String: String] = [:],
                                                                body: B) async throws -> T {
        try await send(method, path, query: query, body: body)
    }

    /// Deletes what may have databases: they are backed up once more before the answer comes, however long that takes.
    func deleteAfterBackup<B: Encodable & Sendable>(_ path: String, body: B) async throws {
        _ = try await ask("DELETE", path, query: [:], body: body, patience: 3 * 60 * 60)
    }

    /// Any call with a JSON body whose answer the caller does not need.
    func send<B: Encodable & Sendable>(_ method: String, _ path: String, query: [String: String] = [:], body: B) async throws {
        let _: Empty? = try await send(method, path, query: query, body: body)
    }

    /// A call with no body whose answer the caller does not need (a DELETE, an action).
    func send(_ method: String, _ path: String, query: [String: String] = [:]) async throws {
        let _: Empty? = try await send(method, path, query: query, body: Optional<Empty>.none)
    }

    /// Raw bytes up (a logo): the body as given, with its type.
    func upload(_ method: String, _ path: String, data: Data, type: String) async throws {
        var request = URLRequest(url: server.appending(path: "/api/v1" + path))
        request.httpMethod = method
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (body, response) = try await URLSession.shared.upload(for: request, from: data)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw APIError(status: status, message: (try? JSONDecoder().decode(ErrorBody.self, from: body))?.error)
        }
    }

    /// A file up, as large as it is, and the answer; `sent` hears how much of it is there, from 0 to 1.
    func upload<T: Decodable & Sendable>(_ path: String, query: [String: String] = [:], file: URL, type: String, headers: [String: String] = [:],
                                         sent: @escaping @Sendable (Double) -> Void) async throws -> T {
        var components = URLComponents(url: server.appending(path: "/api/v1" + path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        // A name may have a plus in it, which a server reads as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        // The answer waits until everything has been read.
        request.timeoutInterval = 600
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.upload(for: request, fromFile: file, delegate: Sending(sent: sent))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
            throw APIError(status: status, message: body?.error, code: body?.code)
        }
        return try data as? T ?? Self.jsonDecoder.decode(T.self, from: data)
    }

    private final class Sending: NSObject, URLSessionTaskDelegate, Sendable {
        let sent: @Sendable (Double) -> Void
        init(sent: @escaping @Sendable (Double) -> Void) { self.sent = sent }
        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            if totalBytesExpectedToSend > 0 { sent(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
        }
    }

    /// A PATCH whose answer the caller does not need.
    func patch<B: Encodable & Sendable>(_ path: String, body: B) async throws {
        let _: Empty? = try await send("PATCH", path, body: body)
    }

    func put(_ path: String) async throws {
        let _: Empty? = try await send("PUT", path, body: Optional<Empty>.none)
    }

    func delete(_ path: String) async throws {
        let _: Empty? = try await send("DELETE", path, body: Optional<Empty>.none)
    }

    /// Which state of a service's settings an answer has, and which one a save was made from.
    private static let settingsHeader = "X-Servera-Settings"

    /// Changes a service's settings. They are stored whole, so a change is made to what they are at that
    /// moment: when somebody else saves in between, the server refuses (412), and the same change is made
    /// to what is there then. An installation from before it named their state takes the save as it comes.
    @MainActor
    @discardableResult
    func changeConfig(of service: UUID, query: [String: String], _ change: @MainActor (inout JSONValue) -> Void) async throws -> JSONValue {
        let path = "/services/\(service.uuidString)/config"
        while true {
            let (data, answer) = try await ask("GET", path, query: query, body: Optional<Empty>.none)
            var config = try JSONDecoder().decode(JSONValue.self, from: data)
            change(&config)
            do {
                let state = answer?.value(forHTTPHeaderField: Self.settingsHeader)
                let saved = try await ask("PUT", path, query: query, body: config, headers: state.map { [Self.settingsHeader: $0] } ?? [:])
                return try JSONDecoder().decode(JSONValue.self, from: saved.0)
            } catch let error as APIError where error.status == 412 { try Task.checkCancellation() }
        }
    }

    /// The bytes at an address the installation gave, such as a project's logo.
    func data(at address: String) async throws -> Data {
        guard let request = request(at: address) else { throw APIError(status: 0, message: nil) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw APIError(status: status, message: nil) }
        return data
    }

    /// A picture may be somewhere else: only the installation itself gets the token.
    func request(at address: String) -> URLRequest? {
        guard let url = URL(string: address, relativeTo: server)?.absoluteURL else { return nil }
        var request = URLRequest(url: url)
        if let token, url.scheme == server.scheme, url.host() == server.host(), url.port == server.port {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// Asks, and gives the answer as it came; a refusal is thrown in the installation's own words.
    private func ask<B: Encodable>(_ method: String, _ path: String, query: [String: String], body: B?, headers: [String: String] = [:], patience: TimeInterval? = nil) async throws -> (Data, HTTPURLResponse?) {
        var components = URLComponents(url: server.appending(path: "/api/v1" + path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        if let patience { request.timeoutInterval = patience }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        #if DEBUG
        // -cookie "needs=many": the state a demo server of the main repository answers with.
        if let cookie = UserDefaults.standard.string(forKey: "cookie") {
            request.httpShouldHandleCookies = false
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        #endif
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            request.httpBody = try encoder.encode(body)
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if method == "GET" { return try await answer(to: request) }
        let what = [method, components.url!.absoluteString, token ?? "", headers.sorted { $0.key < $1.key }.map { "\($0): \($1)" }.joined()].map { Data($0.utf8) }
        return try await OnePress.shared.send(what + [request.httpBody ?? Data()]) { [request] in try await answer(to: request) }
    }

    private static func waits(_ request: URLRequest) -> Bool {
        request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.contains { $0.name == "wait" } == true
    }

    private func answer(to request: URLRequest) async throws -> (Data, HTTPURLResponse?) {
        let (data, response): (Data, URLResponse)
        // A question is answered at once; the system waits a minute before it calls that a silence.
        // One that waits for something to happen (`wait`) is silent for as long as it said.
        let late = request.httpMethod == "GET" && !Self.waits(request) ? Task { [server] in
            try await Task.sleep(for: .seconds(10))
            Silence.heard(from: server)
        } : nil
        defer { late?.cancel() }
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            Silence.heard(from: server)
            throw error
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if Silence.statuses.contains(status) { Silence.heard(from: server) }
        guard (200..<300).contains(status) else {
            let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
            throw APIError(status: status, message: body?.error, code: body?.code, body: data)
        }
        return (data, response as? HTTPURLResponse)
    }

    private func send<T: Decodable, B: Encodable>(_ method: String, _ path: String, query: [String: String] = [:], body: B?) async throws -> T {
        let (data, answer) = try await ask(method, path, query: query, body: body)
        // The answer as it came, for a page that reads it itself (LogRecord).
        if let data = data as? T { return data }
        if T.self == Empty.self || T.self == Optional<Empty>.self || data.isEmpty {
            return try Self.jsonDecoder.decode(T.self, from: Data("{}".utf8))
        }
        do {
            return try Self.jsonDecoder.decode(T.self, from: data)
        } catch let error as DecodingError {
            #if DEBUG
            print("\(method) \(path): \(error)")
            #endif
            throw APIError(status: answer?.statusCode ?? 0, message: APIError.apart)
        }
    }
}

/// A question that got no answer, told to whoever watches whether anybody answers.
enum Silence {
    /// Only what stands in front of Servera says these.
    static let statuses = [502, 503, 504]
    private static let name = Notification.Name("build.servera.silence")

    static func heard(from server: URL) {
        NotificationCenter.default.post(name: name, object: nil, userInfo: ["server": server, "at": Date.now])
    }

    /// When each of this server's questions stayed without an answer.
    static func times(of server: URL) -> AsyncCompactMapSequence<NotificationCenter.Notifications, Date> {
        NotificationCenter.default.notifications(named: name).compactMap { note in
            note.userInfo?["server"] as? URL == server ? note.userInfo?["at"] as? Date : nil
        }
    }
}

struct Empty: Codable, Sendable {}

private struct ErrorBody: Decodable { let error: String; let code: String? }

/// A failed request, in the installation's own words when it gave any.
struct APIError: Error, LocalizedError, Equatable {
    /// One of the two does not know what the other says.
    static let apart = "This app and the installation are too far apart in version. Update the older one."

    let status: Int
    let message: String?
    var code: String?
    /// The whole answer, where a page reads more of it.
    var body: Data?

    /// The device token was revoked (unpaired from the dashboard) or has expired.
    var signedOut: Bool { status == 401 }

    var errorDescription: String? {
        if let message, !message.isEmpty { return message.prefix(1).uppercased() + message.dropFirst() }
        return status == 0 ? "The server could not be reached." : "The server answered \(status)."
    }
}

extension ISO8601DateFormatter {
    nonisolated(unsafe) static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) static let plain = ISO8601DateFormatter()
}
