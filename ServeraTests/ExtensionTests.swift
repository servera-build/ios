import Foundation
import Testing
@testable import Servera

/// Extensions (ADR 0129 of the server): what an extension's page says, read and drawn from the server's own
/// cases (internal/extui/testdata/pages there, copied to ExtensionPages/).
struct ExtensionTests {
    private final class Here {}

    private static func file(_ name: String, _ type: String) throws -> Data {
        try Data(contentsOf: #require(Bundle(for: Here.self).url(forResource: name, withExtension: type)))
    }

    private func page(_ json: String) throws -> ExtUI.Page { try APIClient.decode(ExtUI.Page.self, from: json) }

    /// Everything the server says must be on the screen: the outline is made from the parts the page draws.
    @Test(arguments: ["empty", "error.e1", "home.costs", "home.errors", "home.status", "home.tripwire", "long"])
    func outline(name: String) throws {
        let view = try APIClient.jsonDecoder.decode(ExtUI.Page.self, from: Self.file("\(name).view", "json"))
        #expect(Outline.of(view) == String(decoding: try Self.file("\(name).outline", "txt"), as: UTF8.self))
    }

    /// No case is left out when more of them are copied.
    @Test func everyCase() throws {
        let views = try #require(Bundle(for: Here.self).urls(forResourcesWithExtension: "json", subdirectory: nil)).map(\.lastPathComponent).filter { $0.hasSuffix(".view.json") }
        #expect(views.count == 7)
    }

    // MARK: Reading

    /// One row, one block or one button this version cannot read costs nothing else.
    @Test func oneBadPart() throws {
        let view = try page("""
        {"page":"home","title":"X","state":{"tone":"purple","text":"All right"},"main":{"action":"go"},
         "menu":[{"label":"No action"},{"action":"b","label":"B","seen":"s"}],
         "blocks":[
          {"kind":"rows"},
          {"id":"map","kind":"map","title":"Where"},
          {"id":"r","kind":"rows","rows":[{"title":"No id"},7,{"id":"1","title":"One","value":{"at":5},"open":"?","state":[]},
            {"id":"2","title":"Two","value":{"text":"9","at":"yesterday"},"press":{"action":"p","label":"P","seen":"s","fields":[{"id":"f"}]}}]},
          {"id":"c","kind":"chart","step":"often","series":[{"name":"a","values":[1,null,2.5]},{"values":[]}]},
          {"id":"l","kind":"log","lines":["one",2,"three"]}]}
        """)
        #expect(view.state?.color == .neutral && view.state?.busy == false)
        #expect(view.main == nil && view.menu.map(\.label) == ["B"])
        #expect(view.blocks.map(\.id) == ["map", "r", "c", "l"])
        #expect(view.blocks[0].part == .unknown)
        let rows = view.blocks[1].rows
        #expect(rows.map(\.title) == ["One", "Two"])
        #expect(rows[0].value == nil && rows[0].open == nil && rows[0].state == nil)
        // A button that lost a field would ask for less than it needs.
        #expect(rows[1].value?.says() == "9" && rows[1].press == nil)
        #expect(view.blocks[2].series.map(\.values) == [[1, nil, 2.5]])
        #expect(view.blocks[3].lines == ["one", "three"])
    }

    @Test func installed() throws {
        let list = try APIClient.decode(Each<InstalledExtension>.self, from: """
        [{"id":"01a28400-1e55-7a10-8c3e-9b1f2f6f0f3f","name":"Errors","standing":{"reviewed":true,"from":"github.com/a/b"},"tone":"success","label":"Running","answers":true,"state":"installed","heardAt":null},
         {"name":"No id"},{"id":"01a28400-1e55-7a10-8c3e-9b1f2f6f0f40","name":"Bare","tone":"plaid"},{"id":"01a28400-1e55-7a10-8c3e-9b1f2f6f0f41","name":"Off","answers":true,"state":"leaving"}]
        """).items
        #expect(list.map(\.name) == ["Errors", "Bare", "Off"])
        // It still answers while it is removed, and takes no press.
        #expect(list.map(\.isLeaving) == [false, false, true])
        // What does not say that it was reviewed was not, and what does not say that it answers does not.
        #expect(list[0].standing.reviewed && !list[1].standing.reviewed && !list[1].answers && list[1].tone == .neutral)
    }

    /// The bar of a phone marks the pages under the first one. One that is being removed says it itself, on every page.
    @Test @MainActor func marked() throws {
        func ext(_ name: String, _ more: String) throws -> InstalledExtension {
            try APIClient.decode(InstalledExtension.self, from: #"{"id":"01a28400-1e55-7a10-8c3e-9b1f2f6f0f3f","name":"\#(name)"\#(more)}"#)
        }
        let route = Route()
        route.names(try ext("Bare", ""))
        #expect(route.unreviewed.count == 1 && route.names.values.first == "Bare")
        route.names(try ext("Bare", #","state":"leaving""#))
        #expect(route.unreviewed.isEmpty)
        route.names(try ext("Bare", ""))
        route.names(try ext("Read", #","standing":{"reviewed":true,"from":"github.com/a/b"}"#))
        #expect(route.unreviewed.isEmpty)
    }

    /// The link of a row leads into the browser; anything that is not one leads nowhere.
    @Test(arguments: [("{\"page\":\"a\"}", true), ("{\"url\":\"https://a.example\"}", true), ("{\"url\":\"javascript:alert(1)\"}", false), ("{\"url\":\"servera://open\"}", false), ("{}", false)])
    func ways(json: String, leads: Bool) throws {
        #expect((try APIClient.decode(ExtUI.Open.self, from: json).way != nil) == leads)
    }

    private final class Answers: URLProtocol {
        nonisolated(unsafe) static var page: (status: Int, body: String) = (404, #"{"error":"no such page"}"#)
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "extensions.test" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let url = request.url!
            let answer = url.path().contains("/pages/") ? Self.page : (200, #"{"id":"01a28400-1e55-7a10-8c3e-9b1f2f6f0f3f","name":"Errors","tone":"neutral","label":"Starting"}"#)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: answer.0, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.1.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    /// A page the extension has not sent yet, or took away, is not a failure of the app.
    @MainActor
    @Test func pageThatIsNotThere() async throws {
        URLProtocol.registerClass(Answers.self)
        defer { URLProtocol.unregisterClass(Answers.self) }
        let screen = try ExtensionScreen(#require(Self.errors), page: "home", client: APIClient(server: #require(URL(string: "https://extensions.test")), token: "t"))
        await screen.load()
        #expect(screen.isMissing && !screen.isGone && screen.failure == nil && screen.ext?.label == "Starting")
        Answers.page = (200, #"{"page":"home","title":"Errors"}"#)
        await screen.load()
        #expect(!screen.isMissing && screen.view?.title == "Errors")
        Answers.page = (404, #"{"error":"no such page"}"#)
        await screen.load()
        #expect(screen.isMissing && screen.view == nil)
    }

    // MARK: Places

    @MainActor
    @Test func pages() throws {
        let id = UUID()
        let url = try #require(URL(string: "https://example.com/settings/extensions/\(id.uuidString.lowercased())/error.e1"))
        var place = try #require(Place(address: url))
        #expect(place == Place(extensionID: id, page: "error.e1") && place.pane == .extensions)
        place.turn(to: "trace")
        #expect(place.extensionPages == ["error.e1", "trace"])
        // A page that is on the way already is gone back to.
        place.turn(to: "error.e1")
        #expect(place.extensionPages == ["error.e1"])
        let first = try #require(place.farther)
        #expect(first.extensionID == id && first.extensionPages == nil)
        let list = try #require(first.farther)
        #expect(list.extensionID == nil && list.pane == .extensions)
        let route = Route(place)
        route.open(settings: .extensions)
        #expect(route.place.extensionID == nil && route.place.extensionPages == nil)
        // A window kept by an earlier version knows of none.
        #expect(try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(place)) == place)
    }

    /// A page opened by its address goes back to the one it lies under, and that one to its own; one that somebody
    /// came to goes back to where they came from.
    @Test func under() {
        let id = UUID()
        var place = Place(extensionID: id, page: "error.e1.trace")
        place.lies("error.e1.trace", under: "error.e1")
        #expect(place.extensionPages == ["error.e1", "error.e1.trace"])
        // Read again, it says the same.
        place.lies("error.e1.trace", under: "error.e1")
        #expect(place.extensionPages == ["error.e1", "error.e1.trace"])
        place.closeExtension()
        place.lies("error.e1", under: "older")
        #expect(place.extensionPages == ["older", "error.e1"])
        place.closeExtension()
        place.lies("older", under: "home")
        #expect(place.extensionPages == ["older"])
        place.closeExtension()
        #expect(place == Place(extensionID: id, page: nil))

        place.turn(to: "incident.1")
        place.lies("incident.1", under: "past")
        #expect(place.extensionPages == ["incident.1"])
        #expect(place.farther == Place(extensionID: id, page: nil))
    }

    /// Two pages that lie under each other: the way back still ends.
    @Test func underEachOther() {
        let id = UUID()
        var place = Place(extensionID: id, page: "a")
        place.lies("a", under: "b")
        #expect(place.extensionPages == ["b", "a"])
        place.closeExtension()
        place.lies("b", under: "a")
        #expect(place.extensionPages == ["b"])
        place.closeExtension()
        #expect(place == Place(extensionID: id, page: nil))
    }

    /// Over months not every week has room for its day.
    @Test func monthsOfTicks() {
        let from = Date(timeIntervalSince1970: 1_782_000_000)
        for days in [90.0, 500, 3500] {
            let marks = TimeTicks.marks(from: from, until: from + days * 86400, width: 234) { _ in 33 }
            #expect(marks.count > 1 && zip(marks, marks.dropFirst()).allSatisfy { $1.x - $0.x > 40 }, "\(days)")
        }
    }

    #if os(iOS)
    @Test func steps() {
        let id = UUID()
        #expect(Step.steps(to: Place(extensionID: id, page: nil)) == [.pane(.extensions), .extensionHome])
        var place = Place(extensionID: id, page: "a")
        #expect(Step.steps(to: place) == [.pane(.extensions), .extensionHome, .extensionPage(0)])
        // The one it lies under goes between.
        place.lies("a", under: "list")
        #expect(Step.steps(to: place) == [.pane(.extensions), .extensionHome, .extensionPage(0), .extensionPage(1)])
        Step.extensionPage(1).leave(&place)
        #expect(place.extensionPages == ["list"])
        Step.extensionPage(0).leave(&place)
        Step.extensionHome.leave(&place)
        #expect(Step.steps(to: place) == [.pane(.extensions)])
    }
    #endif

    // MARK: Forms

    private func field(_ json: String) throws -> ExtUI.Field { try APIClient.decode(ExtUI.Field.self, from: json) }

    @Test func answers() throws {
        let number = try field(#"{"id":"n","kind":"number","label":"N","value":30,"least":5,"most":240,"required":true}"#)
        #expect(number.typed == "30" && number.answer("7,5") == .number(7.5) && number.answer("") == .null)
        #expect(["", "4", "241", "x", "5"].map(number.wants) == ["Required", "At least 5", "At most 240", "This is not a number", nil])
        let text = try field(#"{"id":"t","kind":"text","label":"T","max":3}"#)
        #expect(text.wants("") == nil && text.wants("abcd") == "At most 3 letters" && text.answer("  ") == .null && text.answer(" a") == .string(" a"))
        let on = try field(#"{"id":"s","kind":"switch","label":"S","value":true}"#)
        #expect(on.typed == "true" && on.answer("") == .bool(false))
        let choice = try field(#"{"id":"c","kind":"choice","label":"C","required":true,"value":"gone","options":[{"value":"a","label":"A"}]}"#)
        #expect(choice.typed == "" && choice.wants("") == "Required" && choice.answer("a") == .string("a"))
        // A form with something this version cannot ask is not sent where the answer is needed.
        #expect(try field(#"{"id":"d","kind":"date","label":"D","required":true}"#).wants("") != nil)
    }

    // MARK: Presses

    /// What the dialog of a row's button is about.
    @Test func aboutItsRow() throws {
        let view = try page("""
        {"page":"home","main":{"action":"go","label":"Go","seen":"s"},"blocks":[
          {"id":"a","kind":"rows","rows":[{"id":"1","title":"First","press":{"action":"x","block":"a","row":"1","label":"X","seen":"s"}}],"add":{"action":"add","block":"a","label":"Add","seen":"s"}},
          {"id":"b","kind":"rows","rows":[{"id":"1","title":"Other","menu":[{"action":"x","block":"b","row":"1","label":"X","seen":"s"}]}]}]}
        """)
        #expect(try view.row(of: #require(view.blocks[0].rows[0].press)) == "First")
        #expect(try view.row(of: #require(view.blocks[1].rows[0].menu.first)) == "Other")
        #expect(try view.row(of: #require(view.main)) == nil)
        #expect(try view.row(of: #require(view.blocks[0].add)) == nil)
    }

    /// An answer about something that is not asked has no field to stand at: it is said in words.
    @MainActor
    @Test func wrongElsewhere() async throws {
        let button = try APIClient.decode(ExtUI.Button.self, from: #"{"action":"a","label":"A","seen":"s","fields":[{"id":"name","kind":"text","label":"Name"}]}"#)
        func said(_ fields: [String: String]) async throws -> String? {
            let screen = try ExtensionScreen(#require(Self.errors), page: "home", client: Demo.installation.client(), pressing: pressing(Server(.success(Self.press("failed", fields: fields)))))
            screen.asking = button
            _ = await screen.press(button)
            return screen.said["/"]?.text
        }
        #expect(try await said(["name": "Taken"]) == nil)
        #expect(try await said(["name": "Taken", "zone": "No such zone"]) == "No such zone")
    }

    /// Whoever has gone on, or closed what was asked, stays where they are; why it failed is told there.
    @MainActor
    @Test func goneOn() async throws {
        let plain = try APIClient.decode(ExtUI.Button.self, from: #"{"action":"a","label":"A","seen":"s"}"#)
        let asks = try APIClient.decode(ExtUI.Button.self, from: #"{"action":"b","label":"B…","seen":"s","confirm":"Really?"}"#)
        func led(_ button: ExtUI.Button, _ press: ExtensionPress, inView: Bool = true, asking: Bool = false) async throws -> (went: Bool, notes: [String]) {
            let screen = try ExtensionScreen(#require(Self.errors), page: "home", client: Demo.installation.client(), pressing: pressing(Server(.success(press))))
            let toasts = Toasts()
            var went = false
            screen.isInView = inView
            if asking { screen.asking = button }
            await screen.run(button, toasts) { _ in went = true }
            for _ in 0..<20 where toasts.notes.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            return (went, toasts.notes.map(\.text))
        }
        let done = Self.press("done", open: "error.e1"), failed = Self.press("failed", say: "No such zone")
        #expect(try await led(plain, done).went)
        #expect(try await !led(plain, done, inView: false).went)
        #expect(try await led(asks, done, asking: true).went)
        #expect(try await !led(asks, done).went)
        #expect(try await led(plain, failed).notes == [])
        #expect(try await led(plain, failed, inView: false).notes == ["Errors: No such zone"])
    }

    private actor Server {
        var presses: [PressBody] = []
        var asked = 0
        var first: Result<ExtensionPress, any Error>
        var then: [Result<ExtensionPress, any Error>]
        init(_ first: Result<ExtensionPress, any Error>, then: [Result<ExtensionPress, any Error>] = []) { (self.first, self.then) = (first, then) }
        func send(_ body: PressBody) throws -> ExtensionPress { presses.append(body); return try first.get() }
        func ask() throws -> ExtensionPress { asked += 1; return try then.removeFirst().get() }
        func answers(_ next: Result<ExtensionPress, any Error>) { first = next }
    }

    private func pressing(_ server: Server) -> ExtensionPressing {
        ExtensionPressing(send: { try await server.send($0) }, ask: { _ in try await server.ask() }, pause: .milliseconds(1))
    }

    /// The demo's extension: a page is read again after a press, and WalkTests asks that the demo was never
    /// asked for what it does not have.
    private static let errors = UUID(uuidString: "01a28400-1e55-7a10-8c3e-9b1f2f6f0f3f")
    private static let body = PressBody(key: "k", page: "home", action: "a", block: nil, row: nil, seen: "s", input: nil)
    private static func press(_ state: String, say: String? = nil, open: String? = nil, fields: [String: String]? = nil) -> ExtensionPress {
        ExtensionPress(id: "1", state: state, say: say, open: open, fields: fields)
    }

    /// It is asked for until it is over, also across a connection that breaks, and is pressed once.
    @Test func waits() async {
        let server = Server(.success(Self.press("waiting")), then: [.success(Self.press("taken")), .failure(URLError(.networkConnectionLost)), .success(Self.press("done", say: "Resolved", open: "home"))])
        #expect(await pressing(server).run(Self.body) == .done(say: "Resolved", open: "home"))
        #expect(await server.presses.count == 1)
        #expect(await server.asked == 3)
    }

    @Test func ends() async {
        #expect(ExtensionPressing.end(Self.press("failed", say: "No such name", fields: ["name": "Taken"])) == .failed("No such name", fields: ["name": "Taken"]))
        #expect(ExtensionPressing.end(Self.press("not-taken")) == .failed("It is not answering. Nothing was done.", fields: [:]))
        #expect(ExtensionPressing.end(Self.press("unknown")) == .failed("It did not say whether it finished.", fields: [:]))
        // A state of a newer server is not taken for done.
        #expect(ExtensionPressing.end(Self.press("parked")) == .failed("It did not say whether it finished.", fields: [:]))
        let wrong = APIError(status: 422, message: "some answers are wrong", code: nil, body: Data(#"{"error":"some answers are wrong","fields":{"minutes":"At least 5"}}"#.utf8))
        #expect(await pressing(Server(.failure(wrong))).run(Self.body) == .failed("Some answers are wrong", fields: ["minutes": "At least 5"]))
        #expect(await pressing(Server(.failure(APIError(status: 409, message: "x", code: "changed")))).run(Self.body) == .changed)
    }

    /// Nobody answered: pressed again it is the same press, and with other answers another one.
    @MainActor
    @Test func sameKey() async throws {
        let button = try APIClient.decode(ExtUI.Button.self, from: #"{"action":"a","row":"1","block":"b","label":"A","seen":"s"}"#)
        let server = Server(.failure(URLError(.timedOut)))
        let screen = try ExtensionScreen(#require(Self.errors), page: "home", client: Demo.installation.client(), pressing: pressing(server))
        guard case .unheard? = await screen.press(button, input: ["x": .bool(true)]) else { Issue.record("it was heard"); return }
        #expect(screen.said["b/1"]?.tone == .danger)
        _ = await screen.press(button, input: ["x": .bool(true)])
        _ = await screen.press(button, input: ["x": .bool(false)])
        await server.answers(.success(Self.press("done")))
        #expect(await screen.press(button, input: ["x": .bool(false)]) == .done(say: nil, open: nil))
        #expect(screen.said["b/1"] == nil && screen.working.isEmpty)
        _ = await screen.press(button, input: ["x": .bool(false)])
        let keys = await server.presses.map(\.key)
        #expect(keys.count == 5 && keys[0] == keys[1] && keys[1] != keys[2] && keys[2] == keys[3] && keys[3] != keys[4])
    }

    /// After a while it says that it goes on, and goes on.
    @MainActor
    @Test func stillWorking() async throws {
        let button = try APIClient.decode(ExtUI.Button.self, from: #"{"action":"a","label":"A","seen":"s"}"#)
        let (hold, go) = AsyncStream<Void>.makeStream()
        let slow = ExtensionPressing(send: { _ in Self.press("waiting") }, ask: { _ in for await _ in hold {}; return Self.press("done") })
        let screen = try ExtensionScreen(#require(Self.errors), page: "home", client: Demo.installation.client(), pressing: slow, patience: .milliseconds(20))
        let press = Task { await screen.press(button) }
        for _ in 0..<200 where screen.said["/"] == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(screen.said["/"]?.text == "Still working on it" && screen.isWorking(button))
        // Another button of the same place asks something, and is closed again.
        let other = try APIClient.decode(ExtUI.Button.self, from: #"{"action":"b","label":"B…","seen":"s","confirm":"Really?"}"#)
        screen.forget(other)
        #expect(screen.said["/"]?.text == "Still working on it")
        // Pressed again meanwhile, nothing is sent.
        #expect(await screen.press(button) == nil)
        go.finish()
        #expect(await press.value == .done(say: nil, open: nil))
        #expect(screen.said["/"] == nil)
    }

    @Test func demo() async throws {
        let client = Demo.installation.client()
        let list = (try await client.get("/extensions") as Each<InstalledExtension>).items
        let errors = try #require(list.first)
        #expect(list.count == 1 && errors.standing.reviewed && errors.answers)
        #expect(abs(errors.heardAt?.timeIntervalSinceNow ?? 999) < 60)
        let home: ExtUI.Page = try await client.get("/extensions/\(errors.id.uuidString)/pages/home", query: ["level": "1"])
        // Every row leads to a page the demo has, and every service on those to one it has too.
        for row in home.blocks.flatMap(\.rows) {
            guard case .page(let page)? = row.open?.way else { Issue.record("\(row.title) leads nowhere"); continue }
            let view: ExtUI.Page = try await client.get("/extensions/\(errors.id.uuidString)/pages/\(page)", query: ["level": "1"])
            #expect(view.title == row.title)
            for case .place(let place)? in view.blocks.flatMap(\.rows).map({ $0.open?.way }) {
                let _: Data = try await client.get("/services/\(#require(place.service).uuidString)/deployments", query: ["environment": #require(place.environment).uuidString, "limit": "30"])
            }
        }
    }
}

/// The page as text, written from the same parts it is drawn from, in the shape of the server's
/// `extui.Outline`.
private enum Outline {
    static func of(_ page: ExtUI.Page) -> String {
        var out = ""
        func line(_ indent: String, _ parts: String?...) { out += indent + parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " | ") + "\n" }
        line("", "# " + page.title, page.under.map { "< " + $0 })
        if let state = page.state { line("", dot(state), state.text, state.note) }
        if page.main != nil || page.second != nil || !page.menu.isEmpty { line("", page.main.map { "[" + press($0) + "]" }, page.second.map(press), menu(page.menu)) }
        for block in page.blocks {
            line("", "## " + block.kind, block.title)
            switch block.part {
            case .rows(let rows, let empty, let add):
                for row in rows {
                    line("  ", row.state.map(dot), row.title, row.note.map { "~ " + $0 }, row.value.map { "= " + $0.text }, place(row.open), row.press.map(press), menu(row.menu))
                }
                if rows.isEmpty, let empty { line("  ", "~ " + empty) }
                if let add { line("  ", "+ " + add.label) }
            case .figures(let figures): for figure in figures { line("  ", figure.label, "= " + figure.value.text) }
            case .chart(let series):
                for one in series { line("  ", one.name, Format.plural(one.values.count, "value"), Format.plural(one.values.count { $0 == nil }, "gap")) }
            case .log(let lines): for one in lines { out += "  > \(one)\n" }
            case .unknown: line("  ", "?")
            }
        }
        return out
    }

    private static func dot(_ state: ExtUI.State) -> String { state.busy ? "(\(state.tone), busy)" : "(\(state.tone))" }
    private static func press(_ button: ExtUI.Button) -> String { "[\(button.label)]" + (button.danger ? "!" : "") }
    private static func menu(_ menu: [ExtUI.Button]) -> String? { menu.isEmpty ? nil : "... " + menu.map { $0.label + ($0.danger ? "!" : "") }.joined(separator: ", ") }

    private static func place(_ open: ExtUI.Open?) -> String? {
        switch open?.way {
        case .page(let page): "-> page \(page)"
        case .link(let url): "-> link \(url.absoluteString)"
        case .place(let place): place.deployment != nil ? "-> deployment" : place.service != nil ? "-> service" : "-> project"
        case nil: nil
        }
    }
}
