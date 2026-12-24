import Foundation
import Testing
@testable import Servera

/// The steps of a move from Dokploy, as the dashboard reads them (web/src/features/project/migration.test.ts),
/// and what an installation from before its data could be copied says.
@MainActor
@Suite(.serialized)
struct MoveTests {
    nonisolated private static let web = UUID(uuidString: "00000000-0000-4000-8000-00000000000A")!, db = UUID(uuidString: "00000000-0000-4000-8000-00000000000B")!
    nonisolated private static let place = UUID()

    private func service(_ name: String, state: String = "online", volumes: [String] = [], domain: String? = nil) throws -> CanvasService {
        let mounts = volumes.map { #"{"mountPath":"\#($0)"}"# }.joined(separator: ",")
        let domains = domain.map { #"{"id":"\#(UUID())","hostname":"\#($0)","kind":"custom","dns":{"state":"elsewhere"}}"# } ?? ""
        return try APIClient.jsonDecoder.decode(CanvasService.self, from: Data("""
        {"service":{"id":"\(name == "web" ? Self.web : Self.db)","name":"\(name)","kind":"\(name == "web" ? "app" : "database")"},
         "state":{"is":"\(state)"},"volumes":[\(mounts)],"domains":[\(domains)]}
        """.utf8))
    }

    private func copy(_ name: String, _ state: String = "done", path: String? = nil, at: String = "2026-12-22T10:02:00Z", counts: String = "", warnings: String? = nil) -> String {
        #"{"serviceId":"\#(name == "web" ? Self.web : Self.db)","state":"\#(state)","startedAt":"2026-12-22T10:00:00Z","counts":[\#(counts)]"#
            + (path.map { #","path":"\#($0)""# } ?? "") + (state == "running" ? "" : #","finishedAt":"\#(at)""#)
            + (state == "failed" ? #","error":"x""# : "") + (warnings.map { #","warnings":["\#($0)"]"# } ?? "") + "}"
    }

    nonisolated private static let services = #"{"sourceId":"r2","serviceId":"\#(db)","name":"db","kind":"database","engine":"postgres","container":"shop-db"},"#
        + #"{"sourceId":"r1","serviceId":"\#(web)","name":"web","kind":"app","volumes":["/data","/uploads"],"container":"shop-web"}"#
    nonisolated private static let command = #"{"madeAt":"2026-12-22T10:20:00Z","expiresAt":"2026-12-22T11:20:00Z"}"#
    private static let now = Date(timeIntervalSince1970: 1_797_935_400) // 2026-12-22T10:30:00Z

    private func environment(_ copies: [String], services: String = Self.services, command: String? = nil) throws -> MoveEnvironment {
        try APIClient.jsonDecoder.decode(MoveEnvironment.self, from: Data("""
        {"sourceId":"e","name":"production","environmentId":"\(Self.place)","services":[\(services)],"copies":[\(copies.joined(separator: ","))]\(command.map { ",\"command\":\($0)" } ?? "")}
        """.utf8))
    }

    private func read(_ copies: [String], services: String = Self.services, command: String? = nil, on canvas: [CanvasService]? = nil, from: MoveSource = .dokploy, now: Date = Self.now) throws -> Move {
        let canvas = try canvas ?? [service("web", volumes: ["/data/", "/uploads"]), service("db")]
        return try #require(Move(environment(copies, services: services, command: command), canvas, from: from, now: now))
    }

    private func how(_ m: Move) -> String {
        "\(m.current.id) \(m.tone.map { "\($0)" } ?? "calm") \(m.waiting ? "waiting " : "")\(m.data.map(\.state).joined(separator: ","))"
    }

    private var all: [String] { [copy("db"), copy("web", path: "/data"), copy("web", path: "/uploads")] }
    private func orders(_ source: Int, _ target: Int) -> String { #"{"name":"public.orders","source":\#(source),"target":\#(target)}"# }

    // MARK: From Dokploy

    @Test func copiesVolumesTooAndTellsOfDifferencesRightAway() throws {
        #expect(Self.now == (try Date("2026-12-22T10:30:00Z", strategy: .iso8601)))
        let data = [copy("db", counts: orders(5, 3)), all[1]]
        let part = try read(data)
        #expect(part.current.id == .data && part.data.map(\.name) == ["db", "web /data", "web /uploads"])
        #expect(try read(data + [copy("web", "failed", path: "/uploads")]).tone == .danger)
        let whole = try read(data + [all[2]])
        #expect(whole.steps.map(\.id) == [.bring, .data, .services, .finish])
        let result = try #require(whole.steps[1].result)
        #expect(result.text == "orders differs" && result.warns && result.detail == ["orders: 5 on Dokploy, 3 here"])
    }

    @Test func isTheSameOnlyWithoutAWarning() throws {
        let same = copy("db", counts: orders(5, 5)), changed = copy("web", path: "/data", warnings: "/data: 2 of its files changed")
        let fine = try #require(try read([same, all[1], all[2]]).steps[1].result)
        #expect(fine.text == "Same as on Dokploy" && !fine.warns && fine.detail == ["db: 5 rows in 1 table"])
        let warned = try #require(try read([same, changed, all[2]]).steps[1].result)
        #expect(warned.text == "1 warning" && warned.warns && warned.detail == ["web: /data: 2 of its files changed"])
        let both = try #require(try read([copy("db", counts: orders(5, 3)), changed, all[2]]).steps[1].result)
        #expect(both.text == "orders differs" && both.detail == ["orders: 5 on Dokploy, 3 here", "web: /data: 2 of its files changed"])
    }

    /// Until it has sent everything, or is too old.
    @Test func waitsForACommandThatIsOut() throws {
        #expect(try how(read([])) == "data calm none,none,none")
        #expect(try how(read([], command: Self.command)) == "data warning waiting none,none,none")
        #expect(try how(read([], command: Self.command, now: Self.now + 50 * 60)) == "data calm none,none,none")
        // Between two of them, and when all is copied again.
        #expect(try how(read([all[0]], command: Self.command)) == "data warning waiting done,none,none")
        #expect(try how(read(all, command: Self.command)) == "data warning waiting done,done,done")
        #expect(try read(all).current.id == .finish)
        #expect(try how(read([copy("db", "running")], command: Self.command)) == "data warning waiting running,none,none")
    }

    /// The panel looks again soon for as long as something of it may come.
    @Test func isReadOftenWhileACommandIsOut() throws {
        let soon = (Date.now + 600).ISO8601Format(), past = (Date.now - 600).ISO8601Format()
        #expect(try environment([], command: #"{"madeAt":"\#(past)","expiresAt":"\#(soon)"}"#).isBusy)
        #expect(try !environment([], command: #"{"madeAt":"\#(past)","expiresAt":"\#(past)"}"#).isBusy)
        #expect(try !environment([]).isBusy)
    }

    /// What failed before the command was made, or by its being made.
    @Test(arguments: [("2026-12-22T10:02:00Z", "data warning waiting none,none,none"), ("2026-12-22T10:20:01Z", "data warning waiting none,none,none"),
                      ("2026-12-22T10:25:00Z", "data danger waiting failed,none,none")])
    func waitsAnewForWhatFailed(_ at: String, _ said: String) throws {
        let move = try read([copy("db", "failed", at: at)], command: Self.command)
        #expect(how(move) == said && move.data[0].error == (said.contains("failed") ? "x" : nil))
    }

    @Test func aNewCommandIsForWhatIsMissingOrForAllOfIt() throws {
        func names(_ copies: [String]) throws -> [String] { try read(copies).missing.map(\.name) }
        #expect(try names([copy("db", "failed")]) == ["db", "web /data", "web /uploads"])
        // A service is copied as a whole.
        #expect(try names([all[0], all[1]]) == ["web /data", "web /uploads"])
        #expect(try names([copy("db", "running"), all[1], all[2]]) == ["db"])
        #expect(try names(all) == ["db", "web /data", "web /uploads"])
    }

    @Test func leavesOutWhatWasDeletedHere() throws {
        let failed = [copy("db", "failed"), all[1], copy("web", "failed", path: "/uploads")]
        #expect(try how(read(failed, on: [service("web", volumes: ["/data"])])) == "finish calm done")
    }

    @Test func knowsWhatAnImportBeforeCopiesLeftEmpty() throws {
        func names(container: String = "", volumes: [String] = ["/data"], from: MoveSource = .dokploy) throws -> [String] {
            let old = #"{"serviceId":"\#(Self.web)","name":"web","kind":"app"\#(container)},{"serviceId":"\#(Self.db)","name":"db","kind":"database"\#(container)}"#
            let move = try read([], services: old, on: [service("web", volumes: volumes), service("db")], from: from)
            #expect(move.data.isEmpty && !move.steps.contains { $0.id == .data }, "there is nothing to copy")
            return move.startedEmpty.map(\.service.name)
        }
        #expect(try names() == ["web", "db"])
        #expect(try names(volumes: []) == ["db"])
        #expect(try names(container: #","container":"shop-a1b2c3""#) == [])
        #expect(try names(from: .railway) == [])
    }

    // MARK: From Railway, as before

    @Test func railwayWaitsForNoCommand() throws {
        let railway = #"{"railwayId":"r1","serviceId":"\#(Self.web)","name":"web"},{"railwayId":"r2","serviceId":"\#(Self.db)","name":"db","engine":"postgres"}"#
        func result(_ counts: String) throws -> Move.Result? {
            try read([copy("db", counts: counts)], services: railway, on: [service("web", domain: "shop.example.test"), service("db")], from: .railway).steps[1].result
        }
        let move = try read([], services: railway, command: Self.command, from: .railway)
        #expect(how(move) == "data calm none" && move.steps.map(\.id) == [.bring, .data, .services, .switch, .finish])
        #expect(try result(orders(1200, 1200))?.text == "Same as on Railway")
        // Railway goes on writing, so a difference means nothing until its apps were switched.
        let differs = try #require(try result(orders(5, 3)))
        #expect(differs.text == nil && differs.at != nil && differs.detail == ["db: 3 rows in 1 table"])
        #expect(try read([copy("db", "failed")], services: railway, from: .railway).tone == .danger)
    }

    // MARK: What is asked of the installation

    private final class Answers: URLProtocol {
        /// Each has an address of its own: a request that an earlier test left behind is not counted in this one.
        struct State { let host = "\(UUID().uuidString.lowercased()).moves.test"; var asked: [String] = []; var bodies: [String] = []; var services = MoveTests.services; var knows = true }
        nonisolated(unsafe) static var now = State()
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host()?.hasSuffix(".moves.test") == true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let method = request.httpMethod ?? "", last = request.url!.path().split(separator: "/").last ?? ""
            guard request.url?.host() == Self.now.host else { return client?.urlProtocol(self, didFailWithError: URLError(.cancelled)) ?? () }
            Self.now.asked.append("\(method) \(last)")
            var status = 200, body = "{}"
            switch (method, last) {
            case ("GET", "migration"):
                body = #"{"source":"dokploy","sourceUrl":"https://dokploy.example.com","sourceProjectId":"p","sourceProjectName":"shop","hasToken":false,"#
                    + #""environments":[{"environmentId":"\#(MoveTests.place)","services":[\#(Self.now.services)],"copies":[]}]}"#
            case ("GET", "command"): (status, body) = (Self.now.knows ? 405 : 404, #"{"error":"no"}"#)
            case ("GET", "switch"): (status, body) = (404, "")
            case ("POST", "command"):
                Self.now.bodies.append(sent())
                (status, body) = (201, #"{"command":"curl example | bash","expiresAt":"2026-12-22T11:20:00Z"}"#)
            default: (status, body) = (409, #"{"error":"not here"}"#)
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        private func sent() -> String {
            guard let stream = request.httpBodyStream else { return String(decoding: request.httpBody ?? Data(), as: UTF8.self) }
            stream.open()
            defer { stream.close() }
            var all = Data(), part = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&part, maxLength: part.count), n > 0 { all.append(contentsOf: part[0..<n]) }
            return String(decoding: all, as: UTF8.self)
        }
    }

    private func follow() -> MoveFollow {
        let one = Installation(id: UUID(), server: URL(string: "https://\(Answers.now.host)")!, deviceID: UUID(), userName: "", userEmail: "", version: "")
        return MoveFollow.of(ProjectModel(one, id: UUID(), environment: Self.place))
    }

    /// Reads it once, as the panel does when it appears.
    private func once(_ follow: MoveFollow) async throws {
        let run = Task { await follow.run(nil) }
        defer { run.cancel() }
        for _ in 0..<200 where follow.migration == nil { try await Task.sleep(for: .milliseconds(10)) }
        try #require(follow.migration != nil)
    }

    @Test func aCommandNamesItsServicesAndNoToken() async throws {
        URLProtocol.registerClass(Answers.self)
        defer { URLProtocol.unregisterClass(Answers.self) }
        Answers.now = .init()
        let made = try await follow().command(for: [Self.db, Self.web])
        #expect(made.command == "curl example | bash")
        #expect(Answers.now.bodies == [#"{"serviceIds":["\#(Self.db)","\#(Self.web)"]}"#])
        #expect(!Answers.now.asked.contains("POST copy"))
    }

    /// One from before the copy answers as it did, and is told apart from an import from before it.
    @Test(arguments: [(true, true, true, ["GET switch"]), (false, true, true, ["GET command", "GET switch"]), (false, false, false, ["GET command"])] as [(Bool, Bool, Bool, [String])])
    func knowsWhetherItCopies(_ says: Bool, _ knows: Bool, _ copies: Bool, _ asked: [String]) async throws {
        URLProtocol.registerClass(Answers.self)
        defer { URLProtocol.unregisterClass(Answers.self) }
        Answers.now = .init(services: says ? Self.services : #"{"serviceId":"\#(Self.db)","name":"db","kind":"database"}"#, knows: knows)
        let follow = follow()
        try await once(follow)
        #expect(follow.copiesDokploy == copies && follow.switchesDokploy == false && Answers.now.asked == ["GET migration"] + asked)
    }
}
