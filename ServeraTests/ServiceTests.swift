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
        ("deployment failed: not healthy before timeout: port 8080 is not accepting connections; it listens on 9000; it last printed: Ready", "Nothing answers on port 8080", "Nothing answers on port 8080. It listens on 9000.", "Use Port 9000"),
        ("deployment failed: container exited with code 127; it last printed: exec: \"/bin/sh\": stat /bin/sh: no such file or directory", "This image has no shell, so it cannot run a start command", nil, "Change Start Command"),
        ("pre-deploy command exited with code 127; it last printed: exec: \"sh\": executable file not found in $PATH", "This image has no shell, so it cannot run a pre-deploy command", nil, "Change Pre-Deploy Command"),
        ("the server's disk is full. Make room on it, then deploy again", "The server's disk is full", "The server's disk is full. Make room on it, then deploy again.", "Servers"),
        ("deployment failed: container exited with code 0; it last printed: done", "It finished at once", "It finished at once. Nothing in it keeps running.", "Set Start Command"),
    ] as [(String, String, String?, String?)])
    func reasons(_ detail: String, _ title: String, _ row: String?, _ fix: String?) throws {
        let d = try deployment("failed", detail), problem = try #require(d.problem)
        #expect(problem.title == title)
        #expect(problem.fix?.label == fix)
        if let row { #expect(d.reason == row) } else { #expect(d.reason?.hasPrefix(title) == true, "what it printed says nothing of this: \(d.reason ?? "")") }
    }

    /// The one a person stopped the service with is started; one that served before the newest is put back,
    /// also one that a person had stopped once and that was followed by another.
    @Test func stoppedAndPast() throws {
        let live = #""startedAt": "2026-12-20T10:01:00Z", "liveAt": "2026-12-20T10:01:00Z""#
        let stopped = try deployment("removed", "stopped by user", live), replaced = try deployment("removed", "replaced by a newer deployment", live)
        func holds(_ d: Deployment) throws -> CanvasService { try service(#""state": {"is": "none"}, "deployment": {"id": "\#(d.id.uuidString)", "status": "\#(d.status.rawValue)", "createdAt": "2026-12-20T10:00:00Z"}"#) }
        let item = try holds(stopped), since = try holds(deployment("active", "", live))
        #expect(stopped.againLabel(item) == "Start" && !stopped.isPast(item) && stopped.word(in: item).label == "Stopped")
        #expect(replaced.againLabel(item) == "Redeploy" && replaced.isPast(item))
        #expect(stopped.isPast(since) && stopped.word(in: since).label == "Removed")
        #expect(try !deployment("failed").isPast(since) && !deployment("active", "", live).isPast(since))
    }

    /// What ends at once is mended where it says what to run: in its code, its command, or its image.
    @Test func finishedAtOnce() throws {
        func problem(_ config: String) throws -> DeployProblem? { try deployment("failed", "deployment failed: container exited with code 0", #""config": \#(config)"#).problem }
        #expect(try problem(#"{"source": {"type": "code"}}"#)?.fix?.label == "Edit Code")
        #expect(try problem(#"{"source": {"type": "image", "image": "alpine"}}"#)?.detail == "Nothing in this image keeps running.")
        #expect(try problem(#"{"source": {"type": "image", "image": "alpine"}, "deploy": {"startCommand": "true"}}"#)?.fix?.label == "Change Start Command")
        let listed = try problem(#"{"source": {"type": "image", "image": "alpine"}, "deploy": {"startArgs": ["/tool", "version"]}}"#)
        #expect(listed?.fix?.label == "Change Start Command" && listed?.detail == "Nothing in it keeps running.")
    }

    /// One that ended without an error is told to start again where that is set; a serverless function has no such row.
    @Test func endedWithoutAnError() throws {
        func problem(_ config: String, _ detail: String = "exited with code 0") throws -> DeployProblem? { try deployment("crashed", detail, #""config": \#(config)"#).problem }
        let ended = try problem(#"{"source": {"type": "repo"}}"#)
        #expect(ended?.title == "It stopped by itself" && ended?.detail == "It ended without an error, so it was not started again.")
        #expect(ended?.fix == .place("Change Restart Policy", .settings, section: "deploy", target: "deploy.restartPolicy"))
        #expect(try problem(#"{"source": {"type": "code"}}"#)?.fix?.label == "Change Restart Policy")
        #expect(try problem(#"{"source": {"type": "code"}, "deploy": {"scale": {}}}"#)?.fix == nil)
        #expect(try problem(#"{"source": {"type": "repo"}}"#, "exited with code 143")?.detail == "Exit code 143.")
    }

    /// A deployment is called after what it brought, one that brought nothing after how it came about, and
    /// one that puts an older one back after that one, however often it was put back already.
    @Test func titles() throws {
        func changed(_ setting: String) throws -> String {
            try deployment("active", "", #""trigger": "manual", "changes": {"settings": [\#(setting)], "variables": [], "code": false}"#).title(nil)
        }
        #expect(try changed(#"{"path": "deploy.replicas", "from": 3, "to": null}"#) == "Replicas 1")
        #expect(try changed(#"{"path": "deploy.startCommand", "from": "node a.js", "to": null}"#) == "Start command removed")
        #expect(try changed(#"{"path": "deploy.startCommand", "from": null, "to": ["/app", "two words"]}"#) == "Start command: /app 'two words'")
        #expect(try changed(#"{"path": "deploy.restartPolicy", "from": "always", "to": "never"}"#) == "Restart policy: Never")
        let nothing = #""trigger": "redeploy", "changes": {"settings": [], "variables": [], "code": false}"#
        #expect(try deployment("active", "", nothing).title("Ada") == "Redeploy by Ada")
        #expect(try deployment("active", "", nothing).title(nil) == "Redeploy")
        let first = try deployment("removed", "", #""trigger": "push", "source": {"message": "Take cards"}"#)
        let second = try deployment("removed", "", #""trigger": "rollback", "source": {"putBack": "\#(first.id.uuidString)", "message": "Take cards"}"#)
        let third = try deployment("active", "", #""trigger": "rollback", "source": {"putBack": "\#(second.id.uuidString)", "message": "Take cards"}"#)
        #expect(third.title(nil, among: [third, second, first]) == "Put back: Take cards")
        #expect(try deployment("active", "", #""trigger": "manual""#).byWhom(nil) == nil && deployment("active", "", #""trigger": "manual""#).byWhom("Ada") == "Deployed by Ada")
    }

    /// Files sent without a word are called after what they changed, which is no name for putting them back;
    /// what a person wrote is.
    @Test(arguments: [("server.js changed", true), ("Dockerfile added", true), ("price list.csv deleted", true), ("3 files changed", true), ("Uploaded shop", true), ("Uploaded", true),
                      ("Fix the price", false), ("The price changed", false)])
    func putBackUploads(_ message: String, _ byServera: Bool) throws {
        let sent = try deployment("removed", "", #""trigger": "manual", "source": {"upload": "a1", "message": "\#(message)"}"#)
        let back = try deployment("active", "", #""trigger": "rollback", "source": {"putBack": "\#(sent.id.uuidString)", "upload": "a1", "message": "\#(message)"}"#)
        #expect(sent.title(nil) == message)
        #expect(back.title(nil, among: [back, sent]) == "Put back: \(byServera ? Format.dayTime(sent.createdAt) : message)")
        let pushed = try deployment("removed", "", #""trigger": "push", "source": {"message": "\#(message)"}"#)
        let again = try deployment("active", "", #""trigger": "rollback", "source": {"putBack": "\#(pushed.id.uuidString)", "message": "\#(message)"}"#)
        #expect(again.title(nil, among: [again, pushed]) == "Put back: \(message)", "a commit's words are a person's")
    }

    /// Its steps say that it starts, and once it is checked that is over.
    @Test(arguments: [("starting containers", nil), ("port 9999 is not accepting connections", "Port 9999 does not answer"), ("health check /up returned 503", "/up answers 503"), ("waiting for the volume", "Waiting for the volume")])
    func waitsFor(_ detail: String, _ says: String?) throws { #expect(try deployment("deploying", detail).waitsFor == says) }

    /// Only a deployment of what the service is now takes what waits along; an older one deployed again
    /// takes some of it, and one that is put back leaves nothing waiting.
    @Test(arguments: [("manual", 0), ("rollback", 0), ("redeploy", 2)])
    func whatWaits(_ trigger: String, _ left: Int) throws {
        let item = try service(#""state": {"is": "online"}, "changes": 2, "deployment": {"id": "\#(UUID().uuidString)", "status": "active", "createdAt": "2026-12-20T10:00:00Z"}"#)
        #expect(try item.with(started: deployment("queued", "", #""trigger": "\#(trigger)""#)).changes == left)
    }

    /// Of a first deployment that failed there is something to try again; one that crashed can be stopped.
    @Test func downAndActs() throws {
        let failed = try service(#""config": {"source": {"type": "image", "image": "nginx"}}, "state": {"is": "down", "lastFailed": true}, "failed": {"id": "\#(UUID().uuidString)", "status": "failed", "createdAt": "2026-12-20T10:00:00Z"}"#)
        #expect(ServiceAction.of(failed, admin: true) == [.redeploy, .delete])
        let crashed = try service(#""config": {"source": {"type": "image", "image": "nginx"}}, "state": {"is": "down"}, "deployment": {"id": "\#(UUID().uuidString)", "status": "crashed", "createdAt": "2026-12-20T10:00:00Z"}"#)
        #expect(ServiceAction.of(crashed, admin: false).contains(.stop))
    }

    /// An image is pulled, not built; files sent from a computer are built, though its source is an image.
    @Test func pulled() throws {
        let item = try service(#""state": {"is": "none"}"#), image = #""config": {"source": {"type": "image", "image": "nginx:1.27"}}"#
        #expect(try deployment("building", "", #""source": {"image": "nginx:1.27"}, \#(image)"#).word(in: item).label == "Deploying")
        #expect(try deployment("building", "", #""source": {"upload": "a1"}, \#(image)"#).word(in: item).label == "Building")
        #expect(try deployment("building", "", #""config": {"source": {"type": "repo", "repo": "acme/shop"}}"#).word(in: item).label == "Building")
    }

    @Test func cards() throws {
        func line(_ detail: String) throws -> String? { CardFace.reason(try deployment("failed", detail)) }
        #expect(try line("deployment failed: the container could not start: permission denied") == "The container could not start")
        #expect(try line("deployment failed: not healthy before timeout: port 9999 is not accepting connections; it last printed: Listening on :80") == "Nothing answers on port 9999")
        #expect(try line("pull image: there is no image ghcr.io/acme/web:9: manifest unknown") == "There is no web:9")
        #expect(try line("deployment failed: container exited with code 1; it last printed: Missing PORT") == "Missing PORT")
        #expect(try line("the server's disk is full. Make room on it, then deploy again") == "The server's disk is full")
        #expect(try line("deployment failed: container exited with code 127; it last printed: exec: \"sh\": executable file not found in $PATH") == "This image has no shell, so it cannot run a start command")
        let waits = try service(#""state": {"is": "none", "doing": "queued"}, "deployment": {"id": "\#(UUID().uuidString)", "status": "queued", "statusDetail": "Waiting for Postgres", "createdAt": "2026-12-20T10:00:00Z"}"#)
        #expect(CardFace.line(of: waits, installation: nil)?.text == "Waiting for Postgres")
    }

    /// What is broken for good comes after what is under way and before a deployment that failed.
    @Test(arguments: [
        (#"{"is": "online"}"#, "14 tables disappeared"), (#"{"is": "online", "lastFailed": true}"#, "14 tables disappeared"),
        (#"{"is": "unknown"}"#, "14 tables disappeared"), (#"{"is": "down"}"#, "Down"), (#"{"is": "online", "doing": "queued"}"#, "Queued"),
    ])
    func lostOnACard(_ state: String, _ says: String) throws {
        let item = try service(#""state": \#(state), "attention": [{"kind": "port", "title": "Nothing answers on port 80", "tab": "settings"}, {"kind": "tables", "title": "14 tables disappeared", "tab": "overview", "broken": true}]"#)
        let line = try #require(CardFace.line(of: item, installation: nil))
        #expect(line.text == says && (line.tone == .danger) == (says != "Queued"))
    }

    /// Without the server's word that it is broken, as from an older one, it is something to see to.
    @Test func needsOnACard() throws {
        let item = try service(#""state": {"is": "online"}, "attention": [{"kind": "secret", "title": "Shows everybody a secret", "tab": "deployments", "target": "\#(UUID().uuidString)"}]"#)
        #expect(CardFace.line(of: item, installation: nil) == .init(text: "Shows everybody a secret", tone: .warning))
        #expect(item.attention?.first?.place == "Deployment")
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
        #expect(ChangeWords.unset("deploy.replicas") == "1" && ChangeWords.unset("deploy.resources.memoryMB") == "No limit" && ChangeWords.unset("deploy.nothing") == "Not set")
    }

    /// A variable that leads to another place says where; the same place written in another way was only edited.
    @Test func whereVariablesLead() throws {
        func says(_ from: String, _ to: String) throws -> Review.Change.Say? {
            let text = #"{"services": [{"service": {"id": "\#(UUID().uuidString)", "name": "api"}, "changes": {"variables": [{"key": "DATABASE_URL", "change": "edited", "from": "\#(from)", "to": "\#(to)"}]}}]}"#
            return Review(try APIClient.jsonDecoder.decode(WaitingList.self, from: Data(text.utf8)).services ?? []).services.first?.changes.first?.say
        }
        #expect(try says("${{Postgres.DATABASE_URL}}", "${{Replica.DATABASE_URL}}") == .values(now: "Postgres", next: "Replica", code: false))
        #expect(try says("${{Postgres.DATABASE_URL}}", "${{shared.DB}}") == .values(now: "Postgres DATABASE_URL", next: "Shared DB", code: false))
        #expect(try says("${{Postgres.DATABASE_URL}}", "${{ Postgres.DATABASE_URL }}") == .word("Edited"))
    }

    /// Two people write one function: what they changed in different files goes together, a file both changed is looked at.
    @Test func functionOfTwo() {
        func code(_ bundle: String, _ a: String, _ b: String) -> FnCode {
            FnCode(runtime: "bun", runtimeVersion: "1.3", bundle: bundle, files: [FnFile(path: "index.ts", content: a), FnFile(path: "lib.ts", content: b)])
        }
        let desk = FnDesk.of(UUID(), nil)
        desk.follow(code("1", "a", "b"))
        desk.edits["index.ts"] = .text("mine")
        let other = code("2", "a", "theirs"), same = code("3", "theirs", "theirs")
        #expect(desk.clashes(other).isEmpty && desk.clashes(same) == ["index.ts"])
        desk.follow(other)
        #expect(desk.base?.bundle == "2" && desk.edits.count == 1)
        desk.follow(same)
        #expect(desk.base?.bundle == "2", "it is not settled before somebody chose")
        #expect(DiffLine.between("a\nb\nc\nd\ne\nf\ng", "a\nb\nc\nd\ne\nf\nG").map(\.text) == ["e", "f", "g", "G"])
        #expect(DiffLine.between("x\n1\n2\n3\n4\n5\n6\ny", "X\n1\n2\n3\n4\n5\n6\nY").map(\.kind) == [.theirs, .mine, .same, .same, .gap, .same, .same, .theirs, .mine])
    }
}

/// Settings are stored whole: somebody else's change that was saved in between has to stay.
@MainActor
@Suite(.serialized)
struct SettingsSaveTests {
    /// An installation of one service's settings, which another person changes once while they are read.
    final class Installation: URLProtocol {
        struct State { var refuses: String?; var bodies: [String] = []; var config: JSONValue = .object([:]); var turn = 0; var names = true; var others = 0; var saves = 0; var sent: [String?] = [] }
        nonisolated(unsafe) static var now = State()

        override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "settings.test" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            var status = 200, body = Data()
            let state = "\"\(Self.now.turn)\""
            if request.url?.path().hasSuffix("/code") == true {
                let sent = String(decoding: read(), as: UTF8.self)
                Self.now.bodies.append(sent)
                let refused = Self.now.refuses.map { sent.contains("\"\($0)\"") } == true
                status = refused ? 422 : 200
                body = Data((refused ? #"{"error": "invalid request body: json: unknown field \"base\""}"# : #"{"runtime": "bun", "runtimeVersion": "1.3", "files": []}"#).utf8)
            } else if request.httpMethod == "PUT" {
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

    /// It has a bundle for its code, and does not know the word for the one that new code was made from.
    @Test(arguments: [(nil, 1), ("base", 2)] as [(String?, Int)])
    func codeOfAnOlderInstallation(_ refuses: String?, _ sent: Int) async throws {
        URLProtocol.registerClass(Installation.self)
        defer { URLProtocol.unregisterClass(Installation.self) }
        Installation.now = .init(refuses: refuses)
        let client = APIClient(server: URL(string: "https://settings.test")!, token: nil)
        _ = try await client.save(code: [FnFile(path: "index.ts", content: "a")], base: "b1", of: UUID(), query: [:])
        #expect(Installation.now.bodies.count == sent && Installation.now.bodies.first?.contains(#""base":"b1""#) == true)
        #expect(Installation.now.bodies.last?.contains("base") == (refuses == nil))
    }
}
