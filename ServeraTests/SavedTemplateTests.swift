import Foundation
import Testing
@testable import Servera

/// Projects saved as templates (the server's ADR 0124), as the dashboard has them
/// (web/src/features/project/settings/templateDraft.ts, web/src/features/add), and servers from before them.
@MainActor
@Suite(.serialized)
struct SavedTemplateTests {
    private func read<T: Decodable>(_ json: String) throws -> T { try APIClient.jsonDecoder.decode(T.self, from: Data(json.utf8)) }

    nonisolated private static let workspace = UUID(), template = UUID(), project = UUID()
    nonisolated private static func saved(asks: String = "") -> String {
        #"{"id":"\#(template)","name":"Shop","description":"","createdAt":"2026-12-20T14:05:00Z","services":[{"name":"web","kind":"app"},{"name":"db","kind":"database","template":"postgres"}],"asks":[\#(asks)]}"#
    }
    nonisolated private static let asks = #"{"id":"1","key":"LICENSE_KEY","secret":true,"for":[]},{"id":"2","key":"SHOP_NAME","secret":false,"for":["api","web"]}"#

    // MARK: A saved one

    @Test func isRead() throws {
        let one: SavedTemplate = try read(Self.saved(asks: Self.asks))
        #expect(one.about == "web, db" && one.asks.map(\.secret) == [true, false])
        #expect(one.asks.map(\.hint) == ["For every service", "For api, web"])
        #expect(one.listed.category == "Your Templates" && one.listed.saved == one)
    }

    /// The installation's own are read as before.
    @Test func anOrdinaryOneIsNotSaved() throws {
        let one: AddTemplate = try read(#"{"key":"ghost","name":"Ghost","description":"A blog","category":"Publishing"}"#)
        #expect(one.saved == nil)
    }

    @Test func everyAskIsAnswered() throws {
        let one: SavedTemplate = try read(Self.saved(asks: Self.asks)), key = "-----BEGIN KEY-----\nabc\n-----END KEY-----\n"
        #expect(one.answers([:]) == ["1": "", "2": ""])
        #expect(one.answers(["1": key, "gone": "x"]) == ["1": key, "2": ""])
        #expect(AskedValuesDialog.lines("a\r\nb\r\n") == "a\nb\n")
    }

    // MARK: Saving one

    private func draft() throws -> TemplateDraft {
        try read(#"""
        {"services":[],"values":[
          {"places":[{"service":"api","key":"JWT_SECRET"},{"service":"worker","key":"JWT_SECRET"}],"secret":true,"suggested":"generate"},
          {"places":[{"service":"","key":"STRIPE_KEY"}],"secret":true,"suggested":"ask"},
          {"places":[{"service":"api","key":"LOG_LEVEL"}],"value":"info","secret":false,"suggested":"keep"}]}
        """#)
    }

    @Test func whatCanBecomeOfAValue() throws {
        let values = try draft().values
        #expect(values.map { $0.uses.map(\.label) } == [["Generate New", "Ask Each Time"], ["Generate New", "Ask Each Time"], ["Keep", "Ask Each Time"]])
        #expect(values.map(\.name) == ["JWT_SECRET", "STRIPE_KEY", "LOG_LEVEL"] && values.map(\.note) == ["api, worker", "shared", "api · info"])
        // It was kept where it was no secret; here it is one.
        #expect(values[1].use([values[1].id: .keep]) == .ask && values[1].use([values[1].id: .generate]) == .generate)
        #expect(values[2].use([:]) == .keep && values[2].use([values[2].id: .generate]) == .keep)
    }

    /// Even if a server said it, a secret is not shown.
    @Test func aSecretIsNotShown() throws {
        let one: TemplateDraft.Value = try read(#"{"places":[{"service":"api","key":"TOKEN"}],"value":"hunter2","secret":true,"suggested":"ask"}"#)
        #expect(one.note == "api")
    }

    @Test func everyPlaceIsDecided() throws {
        let environment = UUID(), draft = try draft()
        let body = SaveTemplate(environment: environment, name: " Shop ", description: "  ", draft: draft, chosen: ["api.JWT_SECRET": .ask])
        #expect(body.values == [.init(service: "api", key: "JWT_SECRET", use: .ask), .init(service: "worker", key: "JWT_SECRET", use: .ask),
                                .init(service: "", key: "STRIPE_KEY", use: .ask), .init(service: "api", key: "LOG_LEVEL", use: .keep)])
        let sent = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any])
        #expect(sent["name"] as? String == "Shop" && sent["description"] == nil && sent["environmentId"] as? String == environment.uuidString)
    }

    // MARK: In Add

    private final class Answers: URLProtocol {
        nonisolated(unsafe) static var templates = (status: 200, body: "[]")
        nonisolated(unsafe) static var role = "admin"
        nonisolated(unsafe) static var asked: [String] = []
        nonisolated(unsafe) static var sent: Data?
        /// What a person does while a change is on its way, and whether the change is refused then.
        nonisolated(unsafe) static var meanwhile: (@MainActor () -> Void)?
        nonisolated(unsafe) static var refuses = false
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "templates.test" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let path = request.url!.path().replacing("/api/v1", with: ""), method = request.httpMethod ?? "GET"
            if method != "GET" {
                Self.asked.append("\(method) \(path)")
                Self.sent = request.httpBody ?? request.httpBodyStream.map { stream in
                    stream.open()
                    defer { stream.close() }
                    var all = Data(), some = [UInt8](repeating: 0, count: 4096)
                    while case let count = stream.read(&some, maxLength: some.count), count > 0 { all.append(contentsOf: some[..<count]) }
                    return all
                }
            }
            if method == "POST", let meanwhile = Self.meanwhile { DispatchQueue.main.sync { MainActor.assumeIsolated(meanwhile) } }
            let answer: (status: Int, body: String) = switch path {
            case _ where method == "POST" && Self.refuses: (500, #"{"error":"the database is away"}"#)
            case "/me": (200, #"{"user":{"id":"\#(UUID())","email":"a@b.c","name":"A","createdAt":"2026-12-20T14:05:00Z","admin":false},"workspaces":[{"id":"\#(workspace)","name":"Acme","slug":"acme","role":"\#(Self.role)"}],"invitations":[]}"#)
            case "/workspaces/\(workspace)/templates": Self.templates
            case "/stacks": (200, #"[{"key":"shopware","name":"Shopware","description":"A shop","category":"Business"},{"key":"ghost","name":"Ghost","description":"A blog","category":"Publishing"}]"#)
            case "/projects" where method == "POST":
                (200, #"{"project":{"id":"\#(project)","name":"Shop","workspaceId":"\#(workspace)","createdAt":"2026-12-20T14:05:00Z"},"environment":{"id":"\#(UUID())","name":"production","slug":"production","createdAt":"2026-12-20T14:05:00Z"}}"#)
            default: method == "DELETE" ? (204, "") : (200, "[]")
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func add(_ status: Int, _ body: String, role: String = "admin", known: Bool = true) async -> AddModel {
        (Answers.templates, Answers.role, Answers.asked, Answers.sent) = ((status, body), role, [], nil)
        (Answers.meanwhile, Answers.refuses) = (nil, false)
        let installation = Installation(id: UUID(), server: URL(string: "https://templates.test")!, deviceID: UUID(), userName: "", userEmail: "", version: "")
        let session = Session(installation: installation)
        if known { await session.load() }
        let add = AddModel(project: nil, session: session, model: InstallationModel(installation), route: Route(), toasts: Toasts()) {}
        await add.readAll()
        await add.shelf.readRepos(add.workspace?.id)
        add.begin("template")
        return add
    }

    private func serving(_ test: () async throws -> Void) async rethrows {
        URLProtocol.registerClass(Answers.self)
        defer { URLProtocol.unregisterClass(Answers.self) }
        try await test()
    }

    @Test func standsFirst() async throws {
        try await serving {
            let add = await add(200, "[\(Self.saved())]")
            #expect(add.view.items.map(\.name) == ["Shop", "Ghost", "Shopware"])
            #expect(add.view.items.map(\.heading) == ["Your Templates", "Publishing", "Business"])
            add.write("shop")
            #expect(add.view.items.map(\.name) == ["Shop", "Shopware"])
            add.back()
            add.back()
            add.write("shop")
            let first = try #require(add.view.items.first)
            #expect(first.name == "Shop" && first.verb == "Deploy" && first.hint == "web, db")
        }
    }

    /// The list waits for them, so that Return never takes what stood first a moment before.
    @Test func theListWaitsForThem() async throws {
        await serving {
            let add = await add(200, "[\(Self.saved())]", known: false)
            #expect(add.view.waiting && add.view.items.isEmpty)
            await add.session.load()
            #expect(add.view.waiting && add.view.items.isEmpty)
            await add.readAll()
            #expect(!add.view.waiting && add.view.items.first?.name == "Shop")
        }
    }

    @Test func anOlderServerHasNone() async throws {
        await serving {
            let add = await add(404, #"{"error":"not found"}"#)
            #expect(add.view.items.map(\.name) == ["Ghost", "Shopware"] && add.view.note == nil)
            #expect(add.problem == nil && add.shelf.savesTemplates == false && !add.shelf.offersTemplates(Self.workspace))
        }
    }

    /// Any other trouble is said beside what could be read, and Return still takes what was looked for.
    @Test func troubleIsSaid() async throws {
        await serving {
            let add = await add(500, #"{"error":"The database is away"}"#)
            #expect(add.view.note?.text == "The database is away" && add.view.note?.bad == true)
            #expect(add.view.items.map(\.name) == ["Try Again", "Ghost", "Shopware"] && add.view.items.map(\.heading) == [nil, "Publishing", "Business"])
            add.write("shop")
            #expect(add.view.items.map(\.name) == ["Shopware", "Try Again"] && add.view.note?.bad == true)
            // Nothing says that projects cannot be saved here, so that stays on offer.
            #expect(add.shelf.savesTemplates == nil && add.shelf.offersTemplates(Self.workspace) && !add.shelf.offersTemplates(UUID()))
            Answers.templates = (200, "[\(Self.saved())]")
            await add.readAll()
            #expect(add.view.items.map(\.name) == ["Shop", "Shopware"] && add.view.note == nil)
        }
    }

    @Test func asksBeforeItCreates() async throws {
        try await serving {
            let add = await add(200, "[\(Self.saved(asks: Self.asks))]")
            add.choose(try #require(add.view.items.first))
            #expect(add.asking?.asks.map(\.key) == ["LICENSE_KEY", "SHOP_NAME"] && Answers.asked == [])
            try await add.makeSaved(#require(add.asking), ["2": "Corner"])
            #expect(Answers.asked == ["POST /projects", "POST /projects/\(Self.project)/templates/\(Self.template)"])
            let sent = try JSONDecoder().decode([String: [String: String]].self, from: #require(Answers.sent))
            #expect(sent == ["answers": ["1": "", "2": "Corner"]])
            #expect(add.asking == nil)
        }
    }

    /// Who closed the dialog meanwhile stays where they are, and is told how it went.
    @Test(arguments: [false, true]) func whoCancelsIsOnlyTold(_ refused: Bool) async throws {
        try await serving {
            let add = await add(200, "[\(Self.saved(asks: Self.asks))]")
            var closed = 0
            add.done = { closed += 1 }
            add.choose(try #require(add.view.items.first))
            let template = try #require(add.asking)
            Answers.refuses = refused
            // Whoever waits reads in the dialog why not.
            if refused { await #expect(throws: APIError.self) { try await add.makeSaved(template) } }
            Answers.meanwhile = { add.asking = nil }
            try await add.makeSaved(template)
            for _ in 0..<100 where add.toasts.notes.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            #expect(closed == 0 && add.frame.step == .template)
            let note = try #require(add.toasts.notes.first)
            #expect(refused ? note.text == "Shop could not be created: The database is away" : note.actionTitle == "Open")
        }
    }

    @Test func anAdminDeletesIt() async throws {
        try await serving {
            let mine = await add(200, "[\(Self.saved())]", role: "member")
            #expect(mine.view.items.allSatisfy { $0.delete == nil })
            let add = await add(200, "[\(Self.saved())]")
            #expect(add.view.items.map { $0.delete != nil } == [true, false, false])
            add.view.items.first?.delete?()
            try await add.shelf.delete(#require(add.deleting), from: Self.workspace)
            #expect(Answers.asked == ["DELETE /workspaces/\(Self.workspace)/templates/\(Self.template)"])
            #expect(add.view.items.map(\.name) == ["Ghost", "Shopware"])
        }
    }

    // MARK: In the demo

    @Test func theDemoHasOne() throws {
        func answer<T: Decodable>(_ path: String) throws -> T {
            let body = try #require(DemoAnswers.shared.answer(URLRequest(url: URL(string: "https://demo.servera.build/api/v1\(path)")!))?.body)
            return try read(body)
        }
        let saved: [SavedTemplate] = try answer("/workspaces/01A2835F-8AB6-7120-A115-1B3C179D419F/templates")
        #expect(saved.map(\.name) == ["Shop"] && saved.first?.asks.map(\.secret) == [true, false])
        let draft: TemplateDraft = try answer("/projects/01A2835F-8ABB-71AE-BA42-734F77C3E087/template?environment=01A2835F-8ABB-71C3-90EE-8FAC8151CD1E")
        #expect(!draft.values.filter(\.secret).isEmpty && !draft.values.filter { !$0.secret }.isEmpty)
        #expect(draft.values.allSatisfy { $0.secret == ($0.value == nil) })
    }
}
