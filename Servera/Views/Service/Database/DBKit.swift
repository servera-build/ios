import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

private struct DBErrorBody: Decodable { let error: String; let code: String? }

extension CharacterSet {
    /// A query value's characters left as they are: everything a query may hold except its own
    /// separators and "+", which a server reads as a space.
    fileprivate static let dbQueryValue = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "+&=?#"))
}

extension APIClient {
    /// A call whose answer is returned as bytes: documents and query results are read with their
    /// fields in order (DBJSON), and query values such as a filter are encoded whole.
    func dbRaw(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil) async throws -> Data {
        var components = URLComponents(url: server.appending(path: "/api/v1" + path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.percentEncodedQueryItems = query.sorted { $0.key < $1.key }.map {
                URLQueryItem(name: $0.key, value: $0.value.addingPercentEncoding(withAllowedCharacters: .dbQueryValue))
            }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        #if DEBUG
        if let cookie = UserDefaults.standard.string(forKey: "cookie") {
            request.httpShouldHandleCookies = false
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        #endif
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let said = try? JSONDecoder().decode(DBErrorBody.self, from: data)
            throw APIError(status: status, message: said?.error, code: said?.code, body: data)
        }
        return data
    }

    /// A GET with any query values, decoded.
    func dbGet<T: Decodable & Sendable>(_ path: String, query: [String: String]) async throws -> T {
        try APIClient.jsonDecoder.decode(T.self, from: try await dbRaw("GET", path, query: query))
    }
}

/// A request left behind (the screen closed, a newer one replaced it): not worth a word.
func dbCancelled(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let url = error as? URLError, url.code == .cancelled { return true }
    return false
}

/// A time a database wrote as text (Postgres's "+00:00" offsets included).
enum DBFormat {
    static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let d = ISO8601DateFormatter.withFraction.date(from: text) ?? ISO8601DateFormatter.plain.date(from: text) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX"] {
            f.dateFormat = format
            if let d = f.date(from: text) { return d }
        }
        return nil
    }
}
