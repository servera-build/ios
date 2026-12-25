import Foundation
import Testing
@testable import Servera

/// The installation's settings: what its rows say, and what they leave out.
@MainActor
struct InstallationSettingsTests {
    private func read<T: Decodable>(_ json: String) throws -> T { try APIClient.jsonDecoder.decode(T.self, from: Data(json.utf8)) }

    // MARK: Sources and channels

    @Test func serverAddress() {
        #expect(CodeSource.typed(server: " git.acme.dev/ ") == "https://git.acme.dev")
        #expect(CodeSource.typed(server: "HTTP://git.acme.dev//") == "http://git.acme.dev")
        #expect(CodeSource.typed(server: "") == "")
        #expect(CodeSource.tokenHint("gitlab", at: "https://git.acme.dev").hasPrefix("[Create one](https://git.acme.dev/-/user_settings/"))
        #expect(CodeSource.tokenHint("gitea", at: "").hasPrefix("Create one there with repository"))
    }

    @Test func emailServerInUse() throws {
        func channel(_ kind: String, _ name: String) -> SetChannel {
            SetChannel(id: name, name: name, kind: kind, target: "", events: [], enabled: true, lastDeliveryAt: nil, lastError: "", lastProblem: nil, chatId: nil, chatName: nil)
        }
        #expect([channel("slack", "ops")].stillSending == nil)
        #expect([channel("slack", "ops"), channel("email", "On call")].stillSending == "On call sends its emails through it. Delete that channel first.")
        #expect([channel("email", "On call"), channel("email", "Alex")].stillSending == "On call and Alex send their emails through it. Delete those channels first.")
    }

    // MARK: Backups of its own

    /// A page that comes back while one is made shows it; one that is over is asked about once.
    @Test func ownBackupUnderWay() {
        let began = Date(timeIntervalSince1970: 1_000)
        #expect(OwnBackup.next(making: nil, asking: false, running: began) == .runs(began))
        #expect(OwnBackup.next(making: began, asking: true, running: nil) == .none)
        #expect(OwnBackup.next(making: began, asking: false, running: nil) == .ended)
        #expect(OwnBackup.next(making: nil, asking: false, running: nil) == .none)
    }

    // MARK: Updates

    private func upgrade(done: String) throws -> SetUpgrade {
        try read("""
        {"available":true,"stale":false,"runningDeploys":0,"nodes":[],"nodesRunning":true,"nodesDone":[\(done)]}
        """)
    }

    @Test func serverThatStayedBehind() throws {
        let away = try upgrade(done: #"{"node":"a","ok":true},{"node":"b","ok":false,"detail":"b is offline"}"#).leftBehind
        #expect(away?.why == "b was offline." && away?.tone == .warning)
        let failed = try upgrade(done: #"{"node":"b","ok":false,"detail":"b is offline"},{"node":"c","ok":false,"detail":"no space left"}"#).leftBehind
        #expect(failed?.why == "b was offline. c: No space left." && failed?.tone == .danger)
        #expect(try upgrade(done: #"{"node":"a","ok":true}"#).leftBehind == nil)
    }

    @Test func updateWindow() {
        #expect(AutoHours().words == "Every day, 02:00–05:00 UTC")
        #expect(AutoHours(days: [1, 2, 3, 4, 5], startHour: 0, endHour: 0).words == "Weekdays")
        #expect(AutoHours(days: [1, 3, 5], startHour: 22, endHour: 2).words == "Mon, Wed, Fri, 22:00–02:00 UTC")
    }

    // MARK: Agents and tokens

    private func token(_ name: String, role: String? = nil, projects: [UUID]? = nil, asks: Bool? = nil, made: TimeInterval = 0, ends: Date? = nil) -> SetToken {
        SetToken(id: UUID(), name: name, prefix: "srv_1", role: role, projects: projects, createdAt: Date(timeIntervalSince1970: made), lastUsedAt: nil, expiresAt: ends, asks: asks)
    }

    /// Every sign-in from one computer is one row; one that is for a project alone is another.
    @Test func signInsAreOneRow() {
        let shop = UUID()
        let rows = AccountKey.all([token("CLI on studio.local", made: 1), token("CLI on studio", made: 2), token("CLI on studio", projects: [shop], made: 3), token("ci", role: "member", made: 4)])
        #expect(rows.map(\.name) == ["ci", "CLI on studio", "CLI on studio"])
        #expect(rows.map(\.tokens.count) == [1, 1, 2])
        #expect(rows[1].facts { _ in "shop" }.first == "Only shop")
    }

    @Test func tokensThatDoNotAsk() {
        #expect(token("ci", role: "member", asks: false).doesNotAsk)
        #expect(!token("ci", role: "viewer", asks: false).doesNotAsk)
        #expect(!token("ci", role: "member").doesNotAsk)
        #expect(TokenRules.note(.live, ends: nil, doesNotAsk: true) == "Does Not Ask")
        #expect(TokenRules.note(.expired, ends: .now, doesNotAsk: true) == nil)
    }

    @Test func tokenAccess() {
        #expect(TokenRules.named([UUID(uuidString: "01A2835F-8ABB-71AE-BA42-734F77C3E087")!]) == ["01a2835f-8abb-71ae-ba42-734f77c3e087"])
        #expect(TokenRules.access(for: ["owner"], inProject: false).map(\.role) == ["member", "viewer", "admin", ""])
        #expect(TokenRules.access(for: ["member"], inProject: true).map(\.role) == ["member", "viewer"])
        #expect(TokenRules.access(for: [], inProject: false).map(\.role) == ["viewer"])
        #expect(TokenRules.use("t", at: "https://a.test", .terminal) == "export SERVERA_URL=https://a.test\nexport SERVERA_TOKEN=t\nservera status")
    }

    @Test func terminalSignIn() throws {
        #expect(ApproveSignInDialog.neat("abcd 1234x") == "ABCD-1234")
        #expect(ApproveSignInDialog.neat("ab") == "AB")
    }

    // MARK: Servers

    @Test func whatGoesWithAServer() throws {
        func lost(_ rest: String) throws -> String? { (try read(#"{"reported":true,"services":[],"volumes":[],"others":[]\#(rest)}"#) as ServerContents).lost }
        #expect(try lost("") == nil)
        #expect(try lost(#","deleted":[],"onlyBackups":0"#) == nil)
        #expect(try lost(#","deleted":["api","db"],"onlyBackups":1"#) == "1 backup without a copy elsewhere goes with it, and api and db can no longer be put back.")
        #expect(try lost(#","deleted":["a","b","c","d"],"onlyBackups":0"#) == "4 deleted things can no longer be put back.")
    }

    @Test func meterTone() {
        let full = [ServerTrouble(kind: .diskSoon, tone: .warning, title: "")]
        #expect(full.tone(of: .disk) == .warning && full.tone(of: .memory) == nil)
        #expect([ServerTrouble(kind: .failingDisk, tone: .danger, title: "")].tone(of: .disk) == nil)
    }

    // MARK: Activity

    @Test func entries() throws {
        func entry(_ action: String, _ kind: String, _ name: String) throws -> LogEntry {
            try read(#"{"id":"\#(UUID())","at":"2026-01-02T03:04:05Z","actor":{"kind":"user","name":"Ada"},"action":"\#(action)","targetKind":"\#(kind)","targetName":"\#(name)"}"#)
        }
        #expect(LogWords.sentence(try entry("widget.create", "widget", "x")) == "created the widget x")
        #expect(LogWords.alone(try entry("widget.create", "widget", "x")) == "Created the widget x")
    }

    @Test func administratorEntries() throws {
        let ada = UUID(), bob = UUID()
        func says(_ action: String, _ whom: UUID, _ person: String) throws -> String {
            LogWords.sentence(try read(#"{"id":"\#(UUID())","at":"2026-01-02T03:04:05Z","actor":{"id":"\#(ada)","kind":"user","name":"Ada"},"action":"signin.administrator.\#(action)","targetKind":"user","targetId":"\#(whom)","person":"\#(person)"}"#))
        }
        #expect(try says("add", bob, "Bob") == "made Bob an administrator of the installation")
        #expect(try says("add", bob, "") == "made someone an administrator of the installation")
        #expect(try says("remove", bob, "Bob") == "removed Bob as an administrator of the installation")
        #expect(try says("remove", ada, "Ada") == "stopped being an administrator of the installation")
    }

    // MARK: Administrators

    /// One who has to stay says why.
    @Test func administrators() throws {
        func person(_ name: String, _ more: String = "") -> String { #"{"userId":"\#(UUID())","name":"\#(name)","email":"\#(name.lowercased())@example.com"\#(more)}"# }
        let all: SetAdministrators = try read("{\"administrators\":[\(person("Ada", #","needed":true"#)),\(person("Bob", #","disabled":true"#))],\"people\":[\(person(""))]}")
        #expect(all.administrators.map { PeopleRules.kept($0, of: 2) } == ["Nobody else has a password or a passkey", nil])
        #expect(PeopleRules.kept(all.administrators[0], of: 1) == "The only administrator")
        #expect(all.administrators[1].disabled == true && all.people[0].who == "@example.com")
    }

    /// The demo has two of them, and somebody who could be one.
    @Test func demoAdministrators() throws {
        let body = try #require(DemoAnswers.shared.answer(URLRequest(url: Demo.server.appending(path: "/api/v1/settings/administrators")))?.body)
        let all: SetAdministrators = try read(body)
        #expect(all.administrators.count == 2 && all.people.count == 1)
        #expect(all.administrators.contains { $0.email == Demo.installation.userEmail })
    }

    /// The role comes and goes elsewhere: who this is is asked for again, though not with every connection.
    @Test @MainActor func sessionGrowsOld() async {
        let session = Session(installation: Demo.installation)
        #expect(session.isOld(after: 60))
        await session.load()
        #expect(session.isAdmin && session.knowsAdministrators == true && session.knowsExtensions == true)
        #expect(!session.isOld(after: 60) && !session.isOld(after: 2) && session.isOld(after: -1))
    }

    /// Two readings at once, as when the app comes back while something is being done: the later one counts,
    /// whichever is answered first.
    @Test @MainActor func laterReadingCounts() async {
        URLProtocol.registerClass(SlowFirst.self)
        defer { URLProtocol.unregisterClass(SlowFirst.self) }
        let session = Session(installation: Installation(id: UUID(), server: URL(string: "https://slowfirst.test")!, deviceID: UUID(), userName: "", userEmail: "", version: ""))
        async let first: Void = session.load()
        try? await Task.sleep(for: .milliseconds(100))
        async let second: Void = session.load()
        _ = await (first, second)
        #expect(session.user?.name == "Second")
        #expect(session.failure == nil)
    }

    /// Answers /me slowly the first time, at once the second, and nothing else.
    private final class SlowFirst: URLProtocol {
        nonisolated(unsafe) static var turns = 0
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "slowfirst.test" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let me = request.url!.path().hasSuffix("/me")
            if me { Self.turns += 1 }
            let first = me && Self.turns == 1
            let answer = HTTPURLResponse(url: request.url!, statusCode: me ? 200 : 404, httpVersion: nil, headerFields: [:])!
            let body = Data((me ? #"{"user":{"id":"\#(UUID())","email":"a@b.c","name":"\#(first ? "First" : "Second")"}}"# : "{}").utf8)
            nonisolated(unsafe) let own = self
            // On another thread: the second is not to wait for the first.
            DispatchQueue.global().asyncAfter(deadline: .now() + (first ? 0.6 : 0)) {
                own.client?.urlProtocol(own, didReceive: answer, cacheStoragePolicy: .notAllowed)
                own.client?.urlProtocol(own, didLoad: body)
                own.client?.urlProtocolDidFinishLoading(own)
            }
        }
    }

    @Test func passkeyEntries() throws {
        func entry(_ action: String, _ data: String) throws -> LogEntry {
            try read(#"{"id":"\#(UUID())","at":"2026-01-02T03:04:05Z","actor":{"kind":"user","name":"Ada"},"action":"\#(action)","targetKind":"user","data":\#(data)}"#)
        }
        #expect(LogWords.sentence(try entry("template.save", #"{"name":"Shop"}"#)) == "saved the project as the template Shop")
        #expect(LogWords.sentence(try entry("auth.login", #"{"passkey":"iPhone"}"#)) == "signed in with a passkey")
        #expect(LogWords.sentence(try entry("database.tables_gone", #"{"title":"The table users disappeared from postgres"}"#)) == "noticed that the table users disappeared from postgres")
        #expect(LogWords.sentence(try entry("database.tables_gone", #"{"title":"4 tables disappeared from postgres"}"#)) == "noticed that 4 tables disappeared from postgres")
        #expect(LogWords.sentence(try entry("auth.login", "{}")) == "signed in")
        #expect(LogWords.sentence(try entry("auth.passkey.rename", #"{"was":"iPhone","passkey":"Phone"}"#)) == "renamed the passkey iPhone to Phone")
        #expect(LogWords.sentence(try entry("approval.allow", #"{"asker":"Bot","what":"delete the service api"}"#)) == "allowed Bot to delete the service api")
        #expect(LogWords.details(try entry("approval.ask", #"{"asker":"Bot","what":"restart api"}"#)).facts.isEmpty)
        #expect(LogWords.details(try entry("approval.ask", #"{"facts":["Storefront","Production"]}"#)).facts.map(\.1) == ["Storefront · Production"])
        #expect(LogWords.sentence(try entry("service.public_variable", #"{"name":"SITE_KEY","public":true}"#)).hasPrefix("said that SITE_KEY of "))
        #expect(LogWords.sentence(try entry("service.public_variable", #"{"public":false}"#)).hasSuffix(" is a secret again"))
    }

    // MARK: Passkeys

    @Test func passkeys() throws {
        func key(_ name: String, _ usable: Bool) -> String { #"{"id":"\#(UUID())","name":"\#(name)","host":"a.example.com","usable":\#(usable),"createdAt":"2026-01-02T03:04:05Z"}"# }
        let none: AccountPasskeys = try read(#"{"passkeys":[]}"#)
        #expect(!none.shown)
        #expect((try read(#"{"origin":"https://a.example.com","passkeys":[]}"#) as AccountPasskeys).shown)
        #expect((try read("{\"passkeys\":[\(key("a", true)),\(key("b", true))]}") as AccountPasskeys).count == "2")
        let half: AccountPasskeys = try read("{\"passkeys\":[\(key("a", true)),\(key("b", false))]}")
        #expect(half.shown && half.count == "1 of 2 work here")
        #expect(half.passkeys[1].note == "Made at a.example.com. It does not work here." && half.passkeys[0].note == nil)
    }

    // MARK: Without an answer

    @Test func saidWithoutAnAnswer() {
        #expect((URLError(.networkConnectionLost) as Error).said == "Cannot reach Servera. Try again in a moment.")
        #expect((URLError(.notConnectedToInternet) as Error).said == "This device is offline")
        #expect((APIError(status: 502, message: nil) as Error).said == "Cannot reach Servera. Try again in a moment.")
        #expect((APIError(status: 503, message: "hz-2 does not answer") as Error).said == "Hz-2 does not answer")
        #expect((APIError(status: 403, message: "the password is not right") as Error).said == "The password is not right")
    }

    // MARK: What a dialog still wants

    @Test @MainActor func wants() {
        let wants = Wants(), name = Wants.Want(field: "Name", words: "Enter a name"), token = Wants.Want(field: "Token", words: "Enter the token")
        #expect(!wants.isMissing() && wants.asked == nil)
        wants.now([name, token])
        #expect(wants.asked == nil, "nothing is wrong before the button was pressed")
        #expect(wants.isMissing() && wants.asked == name && wants.times == 1)
        wants.now([token])
        #expect(wants.asked == nil, "what was asked for is there now")
        #expect(wants.isMissing() && wants.asked == token)
        wants.forget()
        #expect(wants.asked == nil && wants.isMissing() && wants.times == 3)
        wants.now([])
        #expect(!wants.isMissing())
    }
}
