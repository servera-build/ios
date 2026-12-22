import Foundation

/// One message of a server-sent event stream: its event name and data.
struct ServerEvent: Sendable {
    let name: String
    let data: String
}

extension APIClient {
    /// Follows a server-sent event stream (the log routes, the change stream): each message as it
    /// arrives, until the server ends the stream or the task is cancelled. `onOpen` hears when the
    /// server has accepted the stream, before any message.
    func events(_ path: String, query: [String: String] = [:],
                onOpen: (@Sendable () -> Void)? = nil) -> AsyncThrowingStream<ServerEvent, Error> {
        var components = URLComponents(url: server.appending(path: "/api/v1" + path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        // The server sends a keep-alive every 15 seconds; a quiet minute means the connection is gone.
        request.timeoutInterval = 60
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        #if DEBUG
        // The state a demo server of the main repository answers with, as for every other call.
        if let cookie = UserDefaults.standard.string(forKey: "cookie") {
            request.httpShouldHandleCookies = false
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        #endif
        let finalRequest = request
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: finalRequest)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard (200..<300).contains(status) else { throw APIError(status: status, message: nil) }
                    onOpen?()
                    var name = "message"
                    var data: [String] = []
                    for try await line in bytes.lines {
                        if line.isEmpty {
                            if !data.isEmpty { continuation.yield(ServerEvent(name: name, data: data.joined(separator: "\n"))) }
                            name = "message"
                            data = []
                        } else if line.hasPrefix(":") {
                            continue
                        } else if line.hasPrefix("event:") {
                            // AsyncLineSequence drops the blank line between messages, so a new event name
                            // also ends the message before it.
                            if !data.isEmpty {
                                continuation.yield(ServerEvent(name: name, data: data.joined(separator: "\n")))
                                data = []
                            }
                            name = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            var value = line.dropFirst(5)
                            if value.hasPrefix(" ") { value = value.dropFirst() }
                            data.append(String(value))
                            // Servera sends each message's data on one line: deliver it at once.
                            continuation.yield(ServerEvent(name: name, data: data.joined(separator: "\n")))
                            data = []
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Decodes JSON the way the API's other answers are decoded.
    static func decode<T: Decodable>(_ type: T.Type, from text: String) throws -> T {
        try jsonDecoder.decode(T.self, from: Data(text.utf8))
    }
}
