import SwiftUI
import Testing
@testable import Servera

/// A cron job that only sends a request (ADR 0118), held to the dashboard's own cases.
@MainActor
struct RequestTests {
    private func deployment(_ status: String, _ detail: String = "", source: String = "{}", config: String = #"{"source": {"type": "http"}}"#, more: String = "") throws -> Deployment {
        let text = try String(data: JSONEncoder().encode(detail), encoding: .utf8)!
        return try APIClient.jsonDecoder.decode(Deployment.self, from: Data("""
        {"id": "\(UUID().uuidString)", "status": "\(status)", "statusDetail": \(text), "createdAt": "2026-12-20T10:00:00Z", "source": \(source), "config": \(config)\(more.isEmpty ? "" : ", " + more)}
        """.utf8))
    }

    private func service(_ saved: String, deployment: String = "null") throws -> CanvasService {
        try APIClient.jsonDecoder.decode(CanvasService.self, from: Data("""
        {"service": {"id": "\(UUID().uuidString)", "name": "api", "kind": "app"}, "state": {"is": "online"}, "config": {"source": {"type": "\(saved)"}}, "deployment": \(deployment)}
        """.utf8))
    }

    private func config(_ request: [String: JSONValue]?, type: String = "http") -> JSONValue {
        var source: [String: JSONValue] = ["type": .string(type), "autoDeploy": .bool(false)]
        if let request { source["request"] = .object(request) }
        return .object(["source": .object(source), "deploy": .object([:])])
    }

    private func x(_ n: Int) -> String { String(repeating: "x", count: n) }

    // MARK: Its settings

    /// It takes a request as the server does.
    @Test func checks() {
        for url in ["https://api.example.com/jobs", "http://api.servera.internal:8080", "${{URL}}/jobs", "https://a.dev/${{ KEY }}"] { #expect(SettingCheck.requestURL(url) == nil, "\(url)") }
        for wrong in ["", "api.example.com", "ftp://a.dev", "https://", "https://a.dev/a b", "https://a.dev/a b/${{KEY}}"] { #expect(SettingCheck.requestURL(wrong) != nil, "\(wrong)") }
        #expect(SettingCheck.headers([]) == nil && SettingCheck.headers(["Authorization: Bearer ${{TOKEN}}", "X-Key:1"]) == nil)
        #expect(SettingCheck.headers(["X-Key: 1", "Bearer abc"]) == "Write “Bearer abc” as Name: value.")
        #expect(SettingCheck.headers(["X-Key:"]) != nil)
        #expect(SettingCheck.headers([String(repeating: "a", count: 900)])!.count < 80)
        #expect(SettingCheck.requestSize(.object(["url": .string("https://a.dev"), "body": .string(x(60_000))])) == nil)
        // Bytes, not letters.
        #expect(SettingCheck.requestSize(.object(["url": .string("https://a.dev"), "headers": .array([.string("X-Key: 1")]), "body": .string(String(repeating: "ü", count: 33_000))])) != nil)
        #expect(RequestSource.lines("  X-Key: 1 \n\n\tAccept: text/plain\r\n") == ["X-Key: 1", "Accept: text/plain"])
    }

    /// GET and 30 seconds are what none says, and no request is made where there was none.
    @Test func defaults() {
        let get = config(["url": .string("https://a.dev"), "method": .string("GET")]), none = config(["url": .string("https://a.dev")]), post = config(["url": .string("https://a.dev"), "method": .string("POST")])
        #expect(SettingRules.same(get, none, "source.request.method") && !SettingRules.same(post, none, "source.request.method"))
        var back = get
        SettingRules.putBack(&back, deployed: none)
        #expect(back == none)
        var image = config(nil, type: "image")
        SettingRules.putBack(&image, deployed: config(nil, type: "image"))
        #expect(image["source"].object?["request"] == nil)
        #expect(!SettingRules.isSet(config(["timeoutSeconds": .number(30)]), "source.request.timeoutSeconds"))
        // It goes with its source.
        var kept = post, left = config(["url": .string("https://a.dev")], type: "image")
        SettingRules.clean(&kept)
        SettingRules.clean(&left)
        #expect(kept["source.request.method"].string == "POST" && left["source.request"].isNull)
    }

    @Test func onlySends() throws {
        let request = config(nil)
        #expect(SettingRules.onlySends(request, nil))
        #expect(try SettingRules.onlySends(request, deployment("active")))
        #expect(try !SettingRules.onlySends(request, deployment("active", source: #"{"upload": "u1"}"#)))
        #expect(!SettingRules.onlySends(config(nil, type: "image"), nil))
    }

    // MARK: Its deployments

    /// What it is sent with is pulled; a directory deployed over it is built.
    @Test func pulled() throws {
        let item = try service("http"), more = #""buildStartedAt": "2026-12-20T10:00:01Z""#
        let sent = try deployment("building", more: more), built = try deployment("building", source: #"{"upload": "u1"}"#, more: more)
        #expect(sent.word(in: item).label == "Deploying" && sent.steps([]).first?.label == "Pull")
        #expect(built.word(in: item).label == "Building" && built.steps([]).first?.label == "Build")
    }

    /// A request in a preview waits for a person. What runs counts, not what is saved.
    @Test func previews() throws {
        func runs(_ type: String, _ source: String = "{}", status: String = "active") -> String {
            #"{"id": "\#(UUID().uuidString)", "status": "\#(status)", "createdAt": "2026-12-20T10:00:00Z", "source": \#(source), "config": {"source": {"type": "\#(type)"}}}"#
        }
        #expect(try service("http", deployment: runs("http")).onlyByHand(preview: true))
        #expect(try service("http").onlyByHand(preview: true))
        #expect(try !service("http", deployment: runs("http")).onlyByHand(preview: false))
        #expect(try !service("http", deployment: runs("http", #"{"upload": "u1"}"#)).onlyByHand(preview: true))
        #expect(try !service("http", deployment: runs("repo")).onlyByHand(preview: true))
        #expect(try service("repo", deployment: runs("http")).sendsRequest)
    }

    /// The sentences of the server's requestCommand and wrongURL: they lead to its variables.
    @Test(arguments: [
        "the header Authorization uses ${{TOKEN}}, which has a line break in it: a header is one line",
        "the request uses ${{NOPE}}, which is not a variable of this service: add one under Variables and write ${{NAME}}",
        "the request uses ${{KEY}} in its URL, with a space or a line break in the value: a URL has none",
        "the request uses ${{BASE}} and ${{PATH}} in its URL, which is no http:// or https:// address once filled in",
        "the request is too long once its variables are filled in: 140 KiB, and at most 127 KiB can be sent (each ' in it counts as four characters)",
        "the header X-Key is empty once its variables are filled in",
    ])
    func cannotBeSent(_ why: String) throws {
        let problem = try #require(try deployment("failed", why).problem)
        #expect(problem.title == "The request cannot be sent" && problem.fix?.label == "Edit Variables")
        #expect(problem.detail == "T\(why.dropFirst()).")
    }

    /// The image it is sent with is named nowhere in its settings.
    @Test func image() throws {
        let why = "pull image: curlimages/curl:8 is private or does not exist"
        #expect(try deployment("failed", why).problem?.fix == nil)
        #expect(try deployment("failed", why, config: #"{"source": {"type": "image", "image": "curlimages/curl:8"}}"#).problem?.fix != nil)
    }

    /// A body as long as a file is not listed whole.
    @Test func settingsUsed() throws {
        func ran(_ body: String) throws -> Deployment { try deployment("active", config: #"{"source": {"type": "http", "request": {"url": "https://a.dev", "headers": ["A: 1", "B: 2"], "timeoutSeconds": 60, "body": "\#(body)"}}}"#) }
        let body = try ran(x(5000)), longer = try ran(x(5000) + "y")
        func said(_ name: String, _ list: [DeploySetting]) -> DeploySetting? { list.first { $0.name == name } }
        #expect(said("Body", body.settings(nil))?.value.count == 301)
        #expect(said("Body", longer.settings(body.config)) == DeploySetting(name: "Body", value: "…\(x(20))y", now: "…\(x(20))", lang: .value))
        #expect(said("Headers", body.settings(nil)) == DeploySetting(name: "Headers", value: "A: 1, B: 2", lang: .headerList))
        #expect(said("URL", body.settings(nil))?.lang == .value && said("Timeout", body.settings(nil))?.value == "60 s")
        let command = String(repeating: "echo a && ", count: 50)
        #expect(try said("Start command", deployment("active", config: #"{"deploy": {"startCommand": "\#(command)"}}"#).settings(nil))?.value == command)
    }

    // MARK: Its runs

    /// Only the end of a long answer is kept: from a line's beginning, or from within a long one.
    @Test func printed() throws {
        func run(_ output: String?) throws -> CronRuns.Run {
            let text = try String(data: JSONEncoder().encode(output), encoding: .utf8)!
            return try APIClient.jsonDecoder.decode(CronRuns.Run.self, from: Data(#"{"id": "\#(UUID().uuidString)", "trigger": "schedule", "status": "succeeded", "output": \#(text), "startedAt": "2026-12-20T10:00:00Z"}"#.utf8))
        }
        #expect(try run("ok\n\nHTTP 200 in 0.1 s").printed == ("ok\n\nHTTP 200 in 0.1 s", false))
        #expect(try run("…\nlast line\n").printed == ("last line\n", true))
        #expect(try run("…end of it\n\nHTTP 200 in 0.1 s").printed == ("…end of it\n\nHTTP 200 in 0.1 s", true))
        #expect(try run(nil).printed == ("", false))
    }

    // MARK: Its changes

    @Test func words() {
        #expect(ChangeWords.value("source.type", .string("http")) == "Request")
        #expect(["url", "method", "headers", "body", "retries", "timeoutSeconds"].map { ChangeWords.label("source.request.\($0)") } == ["URL", "Method", "Headers", "Body", "Retries", "Timeout"])
        #expect(["method", "headers", "body", "retries", "timeoutSeconds"].map { ChangeWords.unset("source.request.\($0)") } == ["GET", "None", "None", "0", "30 s"])
        #expect(ChangeWords.value("source.request.timeoutSeconds", .number(60)) == "60 s")
    }

    /// A row has one line: a body of several stands in it whole, with the colours it has in its field.
    @Test func inOneLine() {
        let body = "{\n  \"a\": \"x  y\", // no\r\n\n\t\"b\": 1\n}", flat = "{ \"a\": \"x  y\", // no \"b\": 1 }"
        #expect(body.flat == flat)
        #expect("a  b".flat == "a  b")
        for ground in [Ground.page, .over] {
            let coloured = Syntax.coloured(body, .json, on: ground), one = coloured.flat
            #expect(String(one.characters) == flat)
            func ink(_ text: AttributedString, _ part: String) -> Color? { text.range(of: part).flatMap { text[$0].foregroundColor } }
            #expect(ink(one, "\"b\"") != nil)
            for part in ["\"a\"", "\"x  y\"", "\"b\"", "1"] { #expect(ink(one, part) == ink(coloured, part)) }
        }
        #expect(String(AttributedString("no end\n").flat.characters) == "no end ")
    }

    /// The end of a job's deployment is not announced: what is under way is looked at as often as without announcements.
    @Test func followed() {
        #expect(LiveChanges.pace(3, busy: true) == 3)
        #expect(LiveChanges.pace(3, busy: false) == 60)
        #expect(LiveChanges.pace(30, busy: false) == 120)
    }

    /// A long one is cut, and beside another it begins shortly before they differ.
    @Test func brief() {
        let path = "source.request.body"
        #expect(ChangeWords.value(path, .string(x(5000))) == x(300) + "…")
        #expect(ChangeWords.value("source.request.headers", .array([.string("X-Key: 1"), .string(x(5000))]))?.count == 301)
        #expect(ChangeWords.value("deploy.startCommand", .string(x(5000))) == x(5000))
        func body(_ n: Int) -> JSONValue { .string(x(500) + "\(n)" + String(repeating: "y", count: 500)) }
        func said(_ from: JSONValue?, _ to: JSONValue?) -> [String?] {
            let (was, now) = ChangeWords.values(path, from, to)
            return [was, now]
        }
        let rest = String(repeating: "y", count: 279)
        #expect(said(body(1), body(2)) == ["…\(x(20))1\(rest)…", "…\(x(20))2\(rest)…"])
        #expect(said(.string(x(280)), .string(x(400))) == ["…\(x(20))", "…\(x(140))"])
        #expect(said(.string("1" + x(400)), .string("2" + x(400))) == ["1\(x(299))…", "2\(x(299))…"])
        #expect(said(nil, body(1)) == [nil, x(300) + "…"])
        // No half of a letter.
        #expect(ChangeWords.value(path, .string(x(299) + "😀" + x(9))) == x(299) + "😀…")
    }
}
