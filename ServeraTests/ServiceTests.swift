import Foundation
import Testing
@testable import Servera

/// How a service and its deployments are told of: what failed and why, what can be done, and what a card says.
@MainActor
struct ServiceTests {
    private func deployment(_ status: String, _ detail: String = "", _ more: String = "") throws -> Deployment {
        let text = try String(data: JSONEncoder().encode(detail), encoding: .utf8)!
        return try APIClient.jsonDecoder.decode(Deployment.self, from: Data("""
        {"id": "\(UUID().uuidString)", "status": "\(status)", "statusDetail": \(text), "createdAt": "2026-12-20T10:00:00Z"\(more.isEmpty ? "" : ", " + more)}
        """.utf8))
    }

    private func service(_ json: String) throws -> CanvasService {
        try APIClient.jsonDecoder.decode(CanvasService.self, from: Data("""
        {"service": {"id": "\(UUID().uuidString)", "name": "api", "kind": "app"}, \(json)}
        """.utf8))
    }

    /// Each of the server's sentences: its heading, what a row says, and where it is mended.
    @Test(arguments: [
        ("deployment failed: the container could not start: exec: \"serve\": executable file not found in $PATH", "The container could not start", nil, nil),
        ("deployment failed: not healthy before timeout: port 9999 is not accepting connections; it last printed: Listening on :80", "Nothing answers on port 9999", nil, "Change Port"),
        ("deployment failed: not healthy before timeout: health check /up returned 500; it last printed: Ready", "It never passed its health check", "It never passed its health check. /up answered 500.", "Change Health Check"),
        ("deployment failed: container exited with code 1; it last printed: Error: DATABASE_URL is not set", "It stopped while starting", "Error: DATABASE_URL is not set", "Edit Variables"),
        ("deployment failed: out of memory", "It ran out of memory", "It ran out of memory", "Raise Memory"),
    ] as [(String, String, String?, String?)])
    func reasons(_ detail: String, _ title: String, _ row: String?, _ fix: String?) throws {
        let d = try deployment("failed", detail), problem = try #require(d.problem)
        #expect(problem.title == title)
        #expect(problem.fix?.label == fix)
        if let row { #expect(d.reason == row) } else { #expect(d.reason?.hasPrefix(title) == true, "what it printed says nothing of this: \(d.reason ?? "")") }
    }

    /// One a person stopped is started; one that served before the newest is put back.
    @Test func stoppedAndPast() throws {
        let live = #""startedAt": "2026-12-20T10:01:00Z", "liveAt": "2026-12-20T10:01:00Z""#
        let stopped = try deployment("removed", "stopped by user", live)
        #expect(stopped.againLabel == "Start" && !stopped.isPast)
        let replaced = try deployment("removed", "replaced by a newer deployment", live)
        #expect(replaced.againLabel == "Redeploy" && replaced.isPast)
        #expect(try !deployment("failed").isPast && !deployment("active", "", live).isPast)
    }

    /// An image is pulled, not built.
    @Test func pulled() throws {
        #expect(try deployment("building", "", #""source": {"image": "nginx:1.27"}, "config": {"source": {"type": "image", "image": "nginx:1.27"}}"#).word.label == "Deploying")
        #expect(try deployment("building", "", #""config": {"source": {"type": "repo", "repo": "acme/shop"}}"#).word.label == "Building")
    }

    @Test func cards() throws {
        func line(_ detail: String) throws -> String? { CardFace.reason(try deployment("failed", detail)) }
        #expect(try line("deployment failed: the container could not start: permission denied") == "The container could not start")
        #expect(try line("deployment failed: not healthy before timeout: port 9999 is not accepting connections; it last printed: Listening on :80") == "Nothing answers on port 9999")
        #expect(try line("pull image: there is no image ghcr.io/acme/web:9: manifest unknown") == "There is no web:9")
        #expect(try line("deployment failed: container exited with code 1; it last printed: Missing PORT") == "Missing PORT")
        let waits = try service(#""state": {"is": "none", "doing": "queued"}, "deployment": {"id": "\#(UUID().uuidString)", "status": "queued", "statusDetail": "Waiting for Postgres", "createdAt": "2026-12-20T10:00:00Z"}"#)
        #expect(CardFace.line(of: waits, installation: nil)?.text == "Waiting for Postgres")
    }

    /// The button of a job whose run goes on stops it, rather than offer a second one that is refused.
    @Test func runs() throws {
        let job = try service(#""config": {"source": {"type": "image", "image": "busybox"}, "deploy": {"cronSchedule": "0 3 * * *"}}, "state": {"is": "scheduled"}, "deployment": {"id": "\#(UUID().uuidString)", "status": "active", "createdAt": "2026-12-20T10:00:00Z"}"#)
        let rests = ServiceAction.of(job, admin: true), goes = ServiceAction.of(job, admin: true, running: true)
        #expect(rests.contains(.run) && !rests.contains(.stopRun))
        #expect(goes.contains(.stopRun) && !goes.contains(.run))
        #expect(!ServiceAction.of(job, admin: false, viewer: true, running: true).contains(.stopRun))
        #expect(ServiceAction.stopRun.label(job) == "Stop Run")
        func run(_ status: String, _ more: String) throws -> CronRuns.Run {
            try APIClient.jsonDecoder.decode(CronRuns.Run.self, from: Data(#"{"id": "\#(UUID().uuidString)", "trigger": "manual", "status": "\#(status)", "startedAt": "2026-12-20T10:00:00Z", "finishedAt": "2026-12-20T10:00:12Z"\#(more)}"#.utf8))
        }
        #expect(try run("stopped", #", "exitCode": 137"#).words == ("Stopped after 12 s", nil), "a person stopped it: it did not fail")
        #expect(try run("failed", #", "exitCode": 137"#).words.note == "It was killed, usually for lack of memory")
    }

    /// What a changed setting is, in the words of the place it is set.
    @Test func changes() {
        #expect(ChangeWords.value("deploy.restartPolicy", .string("on-failure")) == "On failure")
        #expect(ChangeWords.value("deploy.resources.memoryMB", .number(1536)) == "1.5 GB")
        #expect(ChangeWords.value("deploy.scale.minInstances", .number(0)) == "on")
        #expect(ChangeWords.value("deploy.scale.minInstances", nil) == "off")
    }
}

/// Settings are stored whole: somebody else's change that was saved in between has to stay.
@MainActor
@Suite(.serialized)
struct SettingsSaveTests {
    /// An installation of one service's settings, which another person changes once while they are read.
    final class Installation: URLProtocol {
        struct State { var config: JSONValue = .object([:]); var turn = 0; var names = true; var others = 0; var saves = 0; var sent: [String?] = [] }
        nonisolated(unsafe) static var now = State()

        override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "settings.test" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            var status = 200, body = Data()
            let state = "\"\(Self.now.turn)\""
            if request.httpMethod == "PUT" {
                let from = request.value(forHTTPHeaderField: "X-Servera-Settings")
                Self.now.sent.append(from)
                if Self.now.names, from != state {
                    status = 412
                    body = Data(#"{"error": "the settings were changed by somebody else"}"#.utf8)
                } else {
                    Self.now.config = try! JSONDecoder().decode(JSONValue.self, from: read())
                    Self.now.turn += 1
                    Self.now.saves += 1
                }
            }
            if body.isEmpty { body = try! JSONEncoder().encode(Self.now.config) }
            let answer = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: Self.now.names ? ["X-Servera-Settings": "\"\(Self.now.turn)\""] : [:])!
            if request.httpMethod == "GET", Self.now.others > 0 {
                Self.now.others -= 1
                Self.now.turn += 1
                Self.now.config["deploy.startCommand"] = .string("theirs \(Self.now.turn)")
            }
            client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }

        private func read() -> Data {
            if let body = request.httpBody { return body }
            guard let stream = request.httpBodyStream else { return Data() }
            stream.open()
            defer { stream.close() }
            var all = Data(), part = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&part, maxLength: part.count), n > 0 { all.append(contentsOf: part[0..<n]) }
            return all
        }
    }

    private func save(others: Int, names: Bool = true) async throws -> JSONValue {
        URLProtocol.registerClass(Installation.self)
        defer { URLProtocol.unregisterClass(Installation.self) }
        Installation.now = .init(config: .object(["deploy": .object(["replicas": .number(1)])]), names: names, others: others)
        let client = APIClient(server: URL(string: "https://settings.test")!, token: nil)
        return try await client.changeConfig(of: UUID(), query: [:]) { $0["deploy.replicas"] = .number(3) }
    }

    @Test func keepsWhatOthersSaved() async throws {
        let saved = try await save(others: 2)
        #expect(saved["deploy.replicas"].double == 3 && saved["deploy.startCommand"].string == "theirs 2")
        #expect(Installation.now.sent.count == 3 && Installation.now.saves == 1, "refused twice, saved once")
    }

    @Test func oneWriteWhenNobodyElseDoes() async throws {
        _ = try await save(others: 0)
        #expect(Installation.now.sent == ["\"0\""])
    }

    /// An installation from before that names no state, and gets none.
    @Test func olderInstallation() async throws {
        let saved = try await save(others: 0, names: false)
        #expect(saved["deploy.replicas"].double == 3 && Installation.now.sent == [nil])
    }
}
