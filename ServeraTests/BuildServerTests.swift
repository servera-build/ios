import Foundation
import Testing
@testable import Servera

/// Build servers (ADR 0120), as the dashboard shows them (web/src/features/nodes/node.test.ts, contents.test.ts and
/// web/src/features/service/deployment.test.ts), and servers that have never heard of them.
@MainActor
struct BuildServerTests {
    private func read<T: Decodable>(_ json: String) throws -> T { try APIClient.jsonDecoder.decode(T.self, from: Data(json.utf8)) }

    private func node(_ name: String, online: Bool = true, schedulable: Bool = true, _ more: String = "") throws -> ServerNode {
        try read(#"{"id":"\#(UUID())","name":"\#(name)","status":"online","schedulable":\#(schedulable),"online":\#(online)\#(more.isEmpty ? "" : ",\(more)")}"#)
    }

    private func builder(_ name: String, online: Bool = true, canBuild: Bool = true, _ more: String = "") throws -> ServerNode {
        try node(name, online: online, schedulable: false, #""buildServer":true,"canBuild":\#(canBuild)\#(more.isEmpty ? "" : ",\(more)")"#)
    }

    private func contents(_ services: Int = 0, reported: Bool = true, _ more: String = "") throws -> ServerContents {
        let service = #"{"serviceId":"\#(UUID())","serviceName":"web","serviceKind":"app","projectId":"\#(UUID())","projectName":"shop","environmentId":"\#(UUID())","environmentName":"production","containers":1,"healthy":1,"state":"healthy","cpuPercent":1,"memoryBytes":1,"restarts":0}"#
        return try read(#"{"reported":\#(reported),"services":[\#(Array(repeating: service, count: services).joined(separator: ","))],"volumes":[],"others":[]\#(more.isEmpty ? "" : ",\(more)")}"#)
    }

    private let nobody = ServersTold()

    // MARK: How it is

    @Test func standing() throws {
        let one = try builder("a").standing(nobody)
        #expect(one.word == "Build server" && one.tone == .success)
        #expect(try node("a", schedulable: false).standing(nobody).word == "Takes no new services")
        let alone = try builder("a", canBuild: false, #""capacity":{"arch":"arm64"}"#)
        #expect(alone.standing(nobody).word == "No other server runs what it builds" && alone.standing(nobody).tone == .warning)
        #expect(alone.troubles(nobody).map(\.detail) == ["It is arm64."])
        #expect(try builder("a", canBuild: false).troubles(nobody).map(\.detail) == [nil])
        // That it could not build for another one is no trouble of a server that is not asked to.
        #expect(try node("a", #""buildServer":false,"canBuild":false"#).troubles(nobody).isEmpty)
    }

    @Test func standsAmongTheOthers() throws {
        let list = try [node("fsn1-10"), node("fsn1-2"), builder("fsn1-3"), node("quiet", schedulable: false), builder("stuck", canBuild: false)]
        #expect(list.inOrder(nobody).map(\.name) == ["stuck", "quiet", "fsn1-2", "fsn1-3", "fsn1-10"])
    }

    @Test func away() throws {
        let one = try builder("a", online: false), asked = #""building":[],"buildsFor":["api"]"#, stuck = "What is built on it cannot be deployed until it is back."
        #expect(try one.meanwhile(contents(0, asked), canMove: true, servers: [one]) == stuck)
        // Known also when Servera restarted since.
        #expect(try one.meanwhile(contents(reported: false, asked), canMove: true, servers: [one]) == stuck)
        #expect(try one.meanwhile(contents(1, asked), canMove: true, servers: [one]) == "Its services start on your other servers. \(stuck)")
        // Another one builds instead, unless it is away too.
        #expect(try one.meanwhile(contents(0, asked), canMove: true, servers: [one, builder("b")]) == "Nothing waits for it.")
        #expect(try one.meanwhile(contents(0, asked), canMove: true, servers: [one, builder("b", online: false)]) == stuck)
        #expect(try one.meanwhile(contents(0, #""buildsFor":[]"#), canMove: true, servers: [one]) == "Nothing waits for it.")
        #expect(try one.meanwhile(contents(reported: false), canMove: true, servers: [one]) == nil)
    }

    // MARK: Its menu

    @Test func menu() throws {
        func labels(_ node: ServerNode, several: Bool = true, lost: String? = nil) -> [String] { node.uses(several: several, lost: lost).map(\.label) }
        let fits = #""buildServer":false,"canBuild":true"#
        #expect(try labels(node("a", fits)) == ["Stop Taking New Services", "Use as Build Server"])
        #expect(try labels(node("a", schedulable: false, fits)) == ["Take New Services", "Use as Build Server"])
        #expect(try labels(node("a", #""buildServer":false,"canBuild":false"#)) == ["Stop Taking New Services"])
        // The only server builds for nobody.
        #expect(try labels(node("a", fits), several: false) == [])
        #expect(try labels(node("a", schedulable: false, fits), several: false) == ["Take New Services"])
        // One item stands for both on a build server, also when it is the only server left.
        #expect(try labels(builder("a")) == ["Stop Using as Build Server"])
        #expect(try labels(builder("a", canBuild: false), several: false, lost: "api is built on it.") == ["Stop Using as Build Server…"])
    }

    @Test func whatEndsWithTheLastOne() throws {
        let one = try builder("a"), other = try node("b")
        func lost(_ names: [String], _ servers: [ServerNode]? = nil) throws -> String? {
            try one.buildsLost(servers ?? [one, other], contents(0, #""buildsFor":[\#(names.map { "\"\($0)\"" }.joined(separator: ","))]"#))
        }
        #expect(try lost(["api"]) == "api is built on it. It cannot be deployed until there is another build server.")
        #expect(try lost(["api", "web"]) == "api and web are built on it. They cannot be deployed until there is another build server.")
        #expect(try lost(["api", "web", "worker", "site"]) == "api, web, worker and site are built on it. They cannot be deployed until there is another build server.")
        #expect(try lost(["api", "web", "worker", "site", "docs"]) == "api, web, worker and 2 others are built on it. They cannot be deployed until there is another build server.")
        #expect(try lost([]) == nil && lost(["api"], [one, builder("b")]) == nil)
        #expect(try other.buildsLost([one, other], contents(0, #""buildsFor":["api"]"#)) == nil)
        // Which they are could not be read: it asks all the same.
        #expect(try one.buildsLost([one, other], nil) == "What is built on it cannot be deployed until there is another build server.")
        #expect(try one.buildsLost([one, builder("b")], nil) == nil && other.buildsLost([one, other], nil) == nil)
    }

    @Test func isNoHomeAndNotEmptied() throws {
        let home = SystemHome(nodeId: UUID(), name: "home"), id = UUID()
        let gone = #""emptying":{"toId":"\#(id)","toName":"b","state":"done","total":1,"moved":1}"#
        #expect(try node("a").canBeHome(home) && !builder("a").canBeHome(home))
        #expect(try node("a", schedulable: false).emptied(contents(0, gone)) != nil && builder("a").emptied(contents(0, gone)) == nil)
    }

    // MARK: What it builds

    @Test func building() throws {
        let deployment = UUID(), service = UUID(), project = UUID(), environment = UUID()
        func build(_ environmentName: String) throws -> ServerContents.Build {
            let contents = try contents(0, """
            "buildsFor":["api"],"building":[{"deploymentId":"\(deployment)","startedAt":"2026-12-24T10:00:00.5Z","projectId":"\(project)","projectName":"shop","environmentId":"\(environment)",
            "environmentName":"\(environmentName)","serviceId":"\(service)","serviceName":"api","serviceKind":"app","serviceTemplate":"","serviceIcon":"","sourceType":"repo","repo":"acme/shop"}]
            """)
            return try #require(contents.building?.first)
        }
        #expect(try build("production").of == "shop" && build("staging").of == "shop · staging")
        var place = Place(home: .servers, server: UUID())
        try build("production").open(&place)
        #expect(place.project == project && place.environment == environment && place.service == service && place.servicePlace == .deployments && place.deployment == deployment)
        #expect(try contents(0, #""buildsFor":["api"]"#).buildsNothing == "Nothing is building")
        #expect(try contents(0, #""buildsFor":[]"#).buildsNothing == "Turn on “Build on a build server” in a service’s Source settings")
    }

    /// An installation whose server is made a build server, and what it is asked in turn.
    private final class Answers: URLProtocol {
        nonisolated(unsafe) static var asked: [String] = []
        nonisolated(unsafe) static var builds = false
        static let id = UUID()
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "builds.test" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let path = request.url!.path()
            Self.asked.append("\(request.httpMethod ?? "") \(path.split(separator: "/").last ?? "")")
            if request.httpMethod == "PATCH" { Self.builds.toggle() }
            let body = path.hasSuffix("/services") ? #"{"reported":true,"services":[],"volumes":[],"others":[],"building":[],"buildsFor":[\#(Self.builds ? #""api""# : "")]}"#
                : path.hasSuffix("/nodes") ? #"[{"id":"\#(Self.id)","name":"a","status":"online","schedulable":\#(!Self.builds),"online":true,"buildServer":\#(Self.builds)}]"# : "{}"
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    /// What it builds and for whom is known before the list says that it builds.
    @Test func isKnownBeforeItShows() async throws {
        URLProtocol.registerClass(Answers.self)
        defer { URLProtocol.unregisterClass(Answers.self) }
        let servers = ServersModel.of(Installation(id: UUID(), server: URL(string: "https://builds.test")!, deviceID: UUID(), userName: "", userEmail: "", version: ""))
        await servers.load()
        let one = try #require(servers.list?.first)
        await servers.loadContents(one.id)
        #expect(!one.builds && servers.contents[one.id]?.buildsFor == [])
        Answers.asked = []
        try await servers.build(one, on: true)
        #expect(Answers.asked == ["PATCH \(one.id)", "GET nodes", "GET services"])
        #expect(servers.list?.first?.builds == true && servers.contents[one.id]?.buildsFor == ["api"])
        // Only when it becomes one, and not to end it: the question closes with the list.
        Answers.asked = []
        await servers.load()
        try await servers.build(one, on: false)
        #expect(Answers.asked == ["GET nodes", "PATCH \(one.id)", "GET nodes"])
        #expect(servers.list?.first?.builds == false)
    }

    // MARK: An older installation

    @Test func olderInstallation() throws {
        let one = try node("a"), closed = try node("b", schedulable: false), what = try contents()
        #expect(!one.builds && one.troubles(nobody).isEmpty && one.standing(nobody).word == nil && closed.standing(nobody).word == "Takes no new services")
        #expect(one.uses(several: true, lost: one.buildsLost([one, closed], what)).map(\.label) == ["Stop Taking New Services"])
        #expect(closed.uses(several: true, lost: nil).map(\.label) == ["Take New Services"])
        #expect(what.building == nil && what.buildsFor == nil)
        #expect(try node("c", online: false).meanwhile(what, canMove: true, servers: [one, closed]) == "Nothing waits for it.")
    }

    // MARK: A service's settings

    private func choice(_ more: String) throws -> ServerChoice { try read(#"{"id":"\#(UUID())","name":"a"\#(more)}"#) }

    @Test func offered() throws {
        let set = JSONValue.object(["build": .object(["buildServer": .bool(true)])]), ordinary = try choice(#","buildServer":false"#)
        #expect(try !SettingRules.offersBuildServer(.object([:]), []) && !SettingRules.offersBuildServer(.object([:]), [ordinary, choice("")]))
        #expect(try SettingRules.offersBuildServer(.object([:]), [ordinary, choice(#","buildServer":true"#)]))
        #expect(SettingRules.offersBuildServer(set, []))
        #expect(SettingRules.offersBuildServer(.object([:]), [], added: true))
        #expect(SettingRules.build.contains { SettingRules.isSet(set, $0) })
        #expect(!SettingRules.isSet(.object(["build": .object(["buildServer": .bool(false)])]), "build.buildServer"))
    }

    @Test func hasARowOfItsOwn() {
        for section in ["source", "build"] {
            let (part, row) = SettingPart.of("app", section, target: "build.buildServer")
            #expect(part == .source && row == "build.buildServer")
        }
        #expect(SettingRules.labels["build.buildServer"] == "Build on a build server")
    }

    /// It goes with the other settings of the build when nothing is built any more; a directory that was sent is.
    @Test(arguments: [("repo", true), ("", true), ("image", false), ("code", false), ("http", false)])
    func kept(_ type: String, _ stays: Bool) {
        var config = JSONValue.object(["source": .object(["type": .string(type)]), "build": .object(["buildServer": .bool(true)])])
        SettingRules.clean(&config)
        #expect(config["build.buildServer"] == (stays ? .bool(true) : .null))
    }

    @Test func hints() throws {
        let builds = try choice(#","online":true,"public":true,"schedulable":false,"buildServer":true"#), closed = try choice(#","online":true,"public":true,"schedulable":false"#)
        #expect(builds.about(admin: true) == ("Build server", false) && closed.about(admin: true) == ("Takes no new services", false))
        #expect(builds.about(admin: false) == ("Takes no new services", true))
    }

    @Test func reviewed() {
        #expect(ChangeWords.label("build.buildServer") == "Build on a build server")
        #expect(ChangeWords.value("build.buildServer", .bool(true)) == "on" && ChangeWords.value("build.buildServer", .null) == "off")
    }

    // MARK: Deployments

    private func deployment(_ status: String, _ detail: String, source: String? = "repo", _ more: String = "") throws -> Deployment {
        let config = source.map { #","config":{"source":{"type":"\#($0)"}}"# } ?? ""
        return try read(#"{"id":"\#(UUID())","status":"\#(status)","statusDetail":"\#(detail)","createdAt":"2026-12-24T10:00:00Z"\#(config)\#(more)}"#)
    }

    /// The server's sentence, the heading, the sentence under it, the button, and what a card says.
    @Test(arguments: [
        ("there is no build server: turn off Build on a build server, or make a server one in Servers", "There is no build server", nil, "Build on Its Own Server"),
        ("no build server is online: deploy again when one is back", "No build server is online", "Deploy again when one is back.", "Build Settings"),
        ("no build server has the processor of hel1 (amd64): turn off Build on a build server, or add one that has it", "No build server fits hel1", "hel1 is amd64.", "Build on Its Own Server"),
        ("fsn1 needs an update before it can build for other servers: update Servera on it (Settings → Updates → Update Servers), then deploy again", "The build server needs an update first", nil, "Updates"),
        ("fsn1 does not reach hel1: the firewall of hel1 has to let in UDP 51820", "fsn1 does not reach hel1", "The firewall of hel1 has to let in UDP 51820.", nil),
        ("copy the image from fsn1: the server it runs on is offline", "The image could not be copied from fsn1", "The server it runs on is offline.", nil),
        ("copy the image from fsn1: it was removed. Deploy again", "The image could not be copied from fsn1", "It was removed. Deploy again.", nil),
        ("the disk of fsn1 is full. Make room on it, then deploy again", "The disk of fsn1 is full", "Make room on it, then deploy again.", "Servers"),
        ("the disk of the build server cx33-1 is full: choose a larger kind on the page of its extension, then deploy again", "The disk of cx33-1 is full", "Choose a larger kind on the page of its extension, then deploy again.", nil),
        ("Temporary Build Servers adds no build server: no cx33 is free in nbg1", "Temporary Build Servers adds no build server", "No cx33 is free in nbg1.", "Build on Its Own Server"),
        ("Temporary Build Servers did not add a build server within 5 minutes", "Temporary Build Servers did not add a build server", nil, "Build on Its Own Server"),
        ("the build server of Temporary Build Servers did not connect within 10 minutes", "The build server of Temporary Build Servers did not connect", nil, "Build on Its Own Server"),
        ("fsn1: the server is offline", "fsn1 does not answer", nil, nil),
        ("fsn1: the agent restarted", "fsn1 does not answer", nil, nil),
    ] as [(String, String, String?, String?)])
    func failures(_ detail: String, _ title: String, _ more: String?, _ fix: String?) throws {
        let d = try deployment("failed", detail), problem = try #require(d.problem)
        #expect(problem.title == title && problem.detail == more && problem.fix?.label == fix)
        #expect(CardFace.reason(d) == title)
    }

    /// A directory that was sent has that row too; over an image it has none.
    @Test func leadsToTheSetting() throws {
        func fix(_ source: String) throws -> DeployProblem.Fix? { try deployment("failed", "no build server is online: deploy again when one is back", source: source).problem?.fix }
        let row = DeployProblem.Fix.place("Build Settings", .settings, section: "source", target: "build.buildServer")
        #expect(try fix("repo") == row && fix("") == row && fix("image") == nil)
        // The rest of the build's settings are still a repository's alone.
        #expect(try deployment("failed", "railpack: exit status 1", source: "").problem?.fix == nil)
    }

    @Test func waits() throws {
        let item: CanvasService = try read(#"{"service":{"id":"\#(UUID())","name":"api","kind":"app"},"state":{"is":"none"}}"#)
        func says(_ detail: String) throws -> [String?] {
            let d = try deployment("building", detail)
            return [d.word(in: item).label, d.waitsFor]
        }
        #expect(try says("Waiting for a build server") == ["Queued", "Waiting for a build server"])
        #expect(try says("Waiting for a server to come online") == ["Queued", "Waiting for a server to come online"])
        #expect(try says("Copying the image to hel1") == ["Building", "Copying the image to hel1"])
        #expect(try says("") == ["Building", nil])
    }

    @Test func settingsItRanWith() throws {
        let d = try deployment("active", "", source: nil, #","config":{"source":{"type":"repo"},"build":{"buildServer":true}}"#)
        #expect(d.settings(nil) == [DeploySetting(name: "Build on a build server", value: "On")])
        #expect(d.settings(.object(["source": .object(["type": .string("repo")])])).first?.now == "not set")
    }

    // MARK: Activity

    @Test(arguments: [
        (#"{"buildServer":true}"#, "made hel1 a build server"), (#"{"buildServer":false}"#, "made hel1 an ordinary server"),
        (#"{"schedulable":false}"#, "closed hel1 to new services"), (#"{"schedulable":true}"#, "opened hel1 to new services"),
        (#"{"schedulable":true,"buildServer":false}"#, "opened hel1 to new services"),
    ])
    func activity(_ data: String, _ says: String) throws {
        let entry: LogEntry = try read(#"{"id":"\#(UUID())","at":"2026-01-02T03:04:05Z","actor":{"kind":"user","name":"Ada"},"action":"node.update","targetKind":"node","targetName":"hel1","data":\#(data)}"#)
        #expect(LogWords.sentence(entry) == says)
        #expect(LogWords.details(entry).facts.isEmpty)
    }

    @Test(arguments: [
        ("extension.install", #"{"version":"0.1.0"}"#, "installed the extension Builders 0.1.0"), ("extension.update", #"{"version":"0.2.0"}"#, "updated the extension Builders to 0.2.0"),
        ("extension.back", "{}", "went back to the version before of the extension Builders"), ("extension.remove", "{}", "removed the extension Builders"),
        ("extension.press", #"{"button":"Resolve","row":"TypeError"}"#, "pressed Resolve on TypeError in Builders"),
        ("extension.server.add", #"{"server":"cx33-1"}"#, "added the build server cx33-1 for Builders"), ("extension.server.remove", #"{"server":"cx33-1"}"#, "removed the build server cx33-1 of Builders"),
    ])
    func extensions(_ action: String, _ data: String, _ says: String) throws {
        let entry: LogEntry = try read(#"{"id":"\#(UUID())","at":"2026-01-02T03:04:05Z","actor":{"kind":"user","name":"Ada"},"action":"\#(action)","targetKind":"extension","targetName":"Builders","data":\#(data)}"#)
        #expect(LogWords.sentence(entry) == says)
    }
}
