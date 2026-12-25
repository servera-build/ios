import Foundation
import Synchronization

/// The demo: an installation that is not there (docs/demo.md). Its address answers from answers
/// recorded on a real installation, bundled with the app (`Demo/demo.json`), so every screen shows
/// what it would show; anything that would change something says it is a demo. It needs no
/// network, no account and no server: App Review and anyone curious can look around.
enum Demo {
    static let host = "demo.servera.build"
    static let server = URL(string: "https://\(host)")!
    static let installationID = UUID(uuidString: "00000000-0000-4000-8000-000000000de0")!

    static var installation: Installation {
        Installation(id: installationID, server: server, deviceID: UUID(uuidString: "00000000-0000-4000-8000-000000000de1")!,
                     userName: "Alex Morgan", userEmail: "alex@acme.example", version: DemoAnswers.shared.version)
    }

    /// Answers the demo's address; registered once, at launch, for the app's shared session.
    static func register() { URLProtocol.registerClass(DemoProtocol.self) }

    static let refusal = "This is a demo: nothing in it changes. Connect your own installation to deploy."
}

extension Installation {
    var isDemo: Bool { id == Demo.installationID }
}

/// The recorded answers, keyed as the recorder keyed them: method, path, and the query sorted. Ids
/// match in capitals or not, as they do on a real installation.
final class DemoAnswers: @unchecked Sendable {
    struct Answer: Decodable {
        let status: Int
        let contentType: String
        let body: String?
        let base64: String?
        let stream: Bool?
        /// How far it is in the past, where it is not as old as the recording.
        fileprivate(set) var shift: TimeInterval?

        private enum CodingKeys: CodingKey { case status, contentType, body, base64, stream }
    }

    static let shared = DemoAnswers()

    private let answers: [String: Answer]
    /// Each path's answers with their query, for one the recording did not see (another time range).
    private let byPath: [String: [(query: Set<String>, answer: Answer)]]
    /// How far the recording is in the past: every time in an answer moves forward by it.
    private let shift: TimeInterval

    private init() {
        struct File: Decodable {
            let recordedAt: Date
            let answers: [String: Answer]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = Bundle.main.url(forResource: "demo", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? decoder.decode(File.self, from: $0) }
        answers = Dictionary((file?.answers ?? [:]).map { ($0.key.lowercased(), $0.value) }) { first, _ in first }.merging(Self.written(decoder)) { _, written in written }
        var byPath: [String: [(query: Set<String>, answer: Answer)]] = [:]
        for (key, answer) in answers.sorted(by: { $0.key < $1.key }) where answer.status == 200 {
            let parts = key.split(separator: "?", maxSplits: 1)
            byPath[String(parts[0]), default: []].append((Set(parts.dropFirst().joined().components(separatedBy: "&")), answer))
        }
        self.byPath = byPath
        shift = file.map { Date().timeIntervalSince($0.recordedAt) } ?? 0
    }

    /// What no installation could be recorded with: its extension, written by hand by path.
    private static func written(_ decoder: JSONDecoder) -> [String: Answer] {
        struct File: Decodable {
            let recordedAt: Date
            let answers: [String: JSONValue]
        }
        guard let url = Bundle.main.url(forResource: "demo-extensions", withExtension: "json"), let data = try? Data(contentsOf: url),
              let file = try? decoder.decode(File.self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: file.answers.compactMap { path, value in
            guard let body = try? JSONEncoder().encode(value) else { return nil }
            var answer = Answer(status: 200, contentType: "application/json", body: String(decoding: body, as: UTF8.self), base64: nil, stream: nil)
            answer.shift = Date().timeIntervalSince(file.recordedAt)
            return ("get /api/v1\(path)?", answer)
        })
    }

    var version: String {
        guard let body = answers["get /api/v1/system/version?"]?.body, let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return "" }
        return object["version"] as? String ?? ""
    }

    #if DEBUG
    /// What pages asked for and the recording does not hold: for the test that walks through all of them.
    private let missed = Mutex<Set<String>>([])
    var missing: [String] { missed.withLock { $0.sorted() } }
    #endif

    func answer(_ request: URLRequest) -> Answer? {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let query = (components.queryItems ?? []).sorted { $0.name < $1.name }.map { "\($0.name)=\($0.value ?? "")".lowercased() }
        let path = "\(request.httpMethod ?? "GET") \(components.path)".lowercased()
        var answer = answers["\(path)?\(query.joined(separator: "&"))"] ?? closest(path, Set(query))
        if path.contains("/projects/"), path.hasSuffix("/logs") { answer = answer.map { Self.lines($0, of: query) } }
        #if DEBUG
        if answer == nil { missed.withLock { _ = $0.insert("\(path)?\(query.joined(separator: "&"))") } }
        #endif
        return answer
    }

    /// A project's logs as they are asked for: the lines of some services or with some words, and none
    /// before or after what was recorded.
    private static func lines(_ answer: Answer, of query: [String]) -> Answer {
        guard let body = answer.body, var page = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              var entries = page["entries"] as? [[String: Any]] else { return answer }
        if let services = query.first(where: { $0.hasPrefix("services=") })?.dropFirst(9).split(separator: ",").map(String.init) {
            entries.removeAll { !services.contains(($0["serviceId"] as? String ?? "").lowercased()) }
        }
        for word in query.first(where: { $0.hasPrefix("q=") })?.dropFirst(2).split(separator: " ") ?? [] {
            entries.removeAll { line in
                if word.hasPrefix("@level:") { return (line["level"] as? String ?? "") != word.dropFirst(7) }
                return !(line["message"] as? String ?? "").lowercased().contains(word)
            }
        }
        if query.contains(where: { $0.hasPrefix("after=") || $0.hasPrefix("before=") }) { entries = []; page["hasMore"] = false }
        page["entries"] = entries
        guard let data = try? JSONSerialization.data(withJSONObject: page) else { return answer }
        return Answer(status: answer.status, contentType: answer.contentType, body: String(decoding: data, as: UTF8.self), base64: nil, stream: nil)
    }

    /// The path's answer that differs least from what is asked, such as another time range.
    private func closest(_ path: String, _ query: Set<String>) -> Answer? {
        byPath[path]?.min { $0.query.symmetricDifference(query).count < $1.query.symmetricDifference(query).count }?.answer
    }

    /// The answer's text with every time in it moved to now: a deploy recorded "2 minutes ago"
    /// stays two minutes ago, and a chart of the last hour has its points.
    func shifted(_ text: String, by shift: TimeInterval? = nil) -> String {
        let shift = shift ?? self.shift
        guard abs(shift) > 60 else { return text }
        let pattern = #/\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})/#
        let plain = ISO8601DateFormatter()
        let fraction = ISO8601DateFormatter()
        fraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return text.replacing(pattern) { match in
            let stamp = String(match.output.0)
            guard let date = (match.output.1 == nil ? plain : fraction).date(from: stamp) else { return stamp }
            let moved = date.addingTimeInterval(shift)
            return (match.output.1 == nil ? plain : fraction).string(from: moved)
        }
    }
}

/// Serves the demo's address from the recorded answers.
final class DemoProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == Demo.host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let method = request.httpMethod ?? "GET"
        guard method == "GET" || method == "HEAD" else {
            respond(url, status: 403, type: "application/json",
                    body: Data(#"{"error":"\#(Demo.refusal)"}"#.utf8), finish: true)
            return
        }
        guard let answer = DemoAnswers.shared.answer(request) else {
            respond(url, status: 404, type: "application/json", body: Data(#"{"error":"not in the demo"}"#.utf8), finish: true)
            return
        }
        let body: Data
        if let text = answer.body {
            body = Data(DemoAnswers.shared.shifted(text, by: answer.shift).utf8)
        } else {
            body = answer.base64.flatMap { Data(base64Encoded: $0) } ?? Data()
        }
        // A stream (live logs) plays what was recorded and stays open, as a quiet one would.
        respond(url, status: answer.status, type: answer.contentType, body: body, finish: answer.stream != true)
    }

    override func stopLoading() {}

    private func respond(_ url: URL, status: Int, type: String, body: Data, finish: Bool) {
        var headers = ["Content-Type": type]
        if finish { headers["Content-Length"] = "\(body.count)" }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        if finish { client?.urlProtocolDidFinishLoading(self) }
    }
}
