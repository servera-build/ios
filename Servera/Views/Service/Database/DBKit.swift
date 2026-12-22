import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// What the database and backup screens share: a way to the API that keeps an answer as it came,
// the dashboard's number and time words (features/database/format.ts), and a few small views.

private struct DBErrorBody: Decodable { let error: String }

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
            throw APIError(status: status, message: (try? JSONDecoder().decode(DBErrorBody.self, from: data))?.error)
        }
        return data
    }

    /// A GET with any query values, decoded.
    func dbGet<T: Decodable & Sendable>(_ path: String, query: [String: String]) async throws -> T {
        try APIClient.jsonDecoder.decode(T.self, from: try await dbRaw("GET", path, query: query))
    }
}

extension ServiceContext {
    var dbPath: String { "/services/\(service.id.uuidString)" }
}

/// A request left behind (the screen closed, a newer one replaced it): not worth a word.
func dbCancelled(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let url = error as? URLError, url.code == .cancelled { return true }
    return false
}

/// The dashboard's number and time words for databases.
enum DBFormat {
    private static let grouping: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    static func count(_ n: Int64) -> String { grouping.string(from: NSNumber(value: n)) ?? "\(n)" }
    static func count(_ n: Int) -> String { count(Int64(n)) }

    /// A compact count: 36.0M, 6.3K.
    static func compact(_ n: Int64) -> String {
        let v = Double(n)
        if abs(v) >= 1e9 { return String(format: "%.1fB", v / 1e9) }
        if abs(v) >= 1e6 { return String(format: "%.1fM", v / 1e6) }
        if abs(v) >= 1e4 { return String(format: "%.1fK", v / 1e3) }
        return count(n)
    }

    /// As lib/format.ts writes bytes: one decimal past bytes ("8.0 KB").
    static func bytes(_ n: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(n)
        var i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        return i == 0 ? "\(Int(v)) B" : String(format: "%.1f %@", v, units[i])
    }

    /// How long until a key expires, in words: "Never", "45 s", "3 h", "85 days".
    static func ttl(_ ms: Int64) -> String {
        if ms < 0 { return "Never" }
        let s = Int((Double(ms) / 1000).rounded())
        if s < 90 { return "\(s) s" }
        let m = Int((Double(s) / 60).rounded())
        if m < 90 { return "\(m) min" }
        let h = Int((Double(m) / 60).rounded())
        if h < 48 { return "\(h) h" }
        return "\(Int((Double(h) / 24).rounded())) days"
    }

    /// A value's JSON, indented, when the text is a JSON object or array.
    static func prettyJSON(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (t.hasPrefix("{") && t.hasSuffix("}")) || (t.hasPrefix("[") && t.hasSuffix("]")) else { return nil }
        return (try? DBJSON.parse(t))?.text(pretty: true)
    }

    /// Postgres's numeric types and MySQL's.
    static func isNumeric(_ type: String?) -> Bool {
        guard let type else { return false }
        return type.range(of: #"^(smallint|integer|bigint|numeric|real|double precision|decimal|money|int|tinyint|mediumint|float|double)\b"#,
                          options: .regularExpression) != nil
    }

    /// "30 Apr 2034" from "2034-04-30", the same day wherever it is read.
    static func day(_ iso: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: String(iso.prefix(10))) else { return iso }
        return date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "UTC")!).day().month(.abbreviated).year())
    }

    /// A time the server wrote as text (Postgres's "+00:00" offsets included).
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

    static func plural(_ n: Int64, _ one: String, _ many: String) -> String { "\(count(n)) \(n == 1 ? one : many)" }
}

/// An info button whose words open in a popover: the dashboard's tooltip, on a touch screen.
struct DBInfoButton: View {
    let text: String
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "info.circle").font(.ui.footnote).foregroundStyle(Theme.fgSubtle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About")
        .popover(isPresented: $shown) {
            Text(text)
                .font(.ui.footnote)
                .foregroundStyle(Theme.fg)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .frame(idealWidth: 300)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// A failure where the result would be: the reason, and Try Again when there is a way to retry.
struct DBErrorBox: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.danger)
                Text(message).font(.ui.subheadline).foregroundStyle(Theme.fg).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let retry {
                SmallButton(title: "Try Again", systemImage: "arrow.clockwise", action: retry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.danger.opacity(0.1), in: .rect(cornerRadius: Theme.card))
    }
}

/// The dashboard's input look: a field's ground with a hairline.
struct DBFieldStyle: ViewModifier {
    var mono = false
    var highlight: Color?

    func body(content: Content) -> some View {
        content
            .font(mono ? .callout.monospaced() : .callout)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .foregroundStyle(Theme.fg)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(Theme.field, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(highlight ?? Theme.border, lineWidth: highlight == nil ? 1 : 1.5))
    }
}

extension View {
    func dbField(mono: Bool = false, highlight: Color? = nil) -> some View { modifier(DBFieldStyle(mono: mono, highlight: highlight)) }
}

/// The service's database facts (GET /services/{id}), which the canvas's copy of it leaves out.
@MainActor
@Observable
final class DBServiceModel {
    var support: DBSupport?
    var loaded = false
    var failure: String?

    func load(_ context: ServiceContext) async {
        do {
            let info: DBServiceInfo = try await context.client.get(context.dbPath)
            support = info.database
            loaded = true
            failure = nil
        } catch {
            if dbCancelled(error) { return }
            if !loaded { failure = error.localizedDescription }
        }
    }
}

