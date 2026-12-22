import Foundation
import Testing
@testable import Servera

/// The dashboard's cases of what a folder asks and what Deploy sends (web/src/features/add/drop/values.test.ts).
struct FolderAnswersTests {
    private typealias Variable = FolderPlan.Variable
    private static let db1 = UUID(), cache = UUID()

    private func person(_ name: String, apps: [String] = ["shop"], from: String = "person", of: String? = nil, own: Bool? = nil, optional: Bool? = nil) -> Variable {
        Variable(name: name, apps: apps, from: from, of: of, own: own, optional: optional)
    }

    /// As the server answers it.
    private func planned(_ variables: [Variable], apps: String = #"[{"name":"shop","dir":"","stack":"Node.js","answers":true}]"#, databases: String = "null",
                         there: String = "null", ask: [String]? = nil) throws -> PlannedFolder {
        let said = variables.map { v in
            var one: [String: Any] = ["name": v.name, "apps": v.apps, "from": v.from]
            one["of"] = v.of; one["own"] = v.own; one["optional"] = v.optional
            return one
        }
        let list = String(decoding: try JSONSerialization.data(withJSONObject: said), as: UTF8.self)
        let update = try ask.map { #","update":{"projectId":"\#(UUID())","project":"shop","environmentId":"\#(UUID())","environment":"production","services":{"shop":"\#(UUID())"},"ask":\#(String(decoding: try JSONEncoder().encode($0), as: UTF8.self))}"# } ?? ""
        return try JSONDecoder().decode(PlannedFolder.self, from: Data(#"{"id":"\#(UUID())","expiresAt":"","address":true,"databases":\#(there),"plan":{"kind":"app","name":"shop","summary":"","apps":\#(apps),"databases":\#(databases),"variables":\#(list),"notes":null,"left":[],"files":1,"bytes":1}\#(update)}"#.utf8))
    }

    private var database: Variable { person("DATABASE_URL", from: "database", of: "Postgres") }
    private var ownDatabase: Variable { person("DATABASE_URL", from: "database", of: "Postgres", own: true) }
    private let postgres = #"[{"kind":"postgres","name":"Postgres","apps":["shop"]}]"#
    private let elsewhere = #"[{"kind":"postgres","name":"Postgres","apps":["shop"],"elsewhere":true}]"#

    @Test func asksOnlyForWhatNobodyElseKnows() throws {
        let asks = FolderQuestions(try planned([person("STRIPE_KEY"), person("SENTRY_DSN", optional: true), database, person("AUTH_SECRET", from: "secret"), person("SITE_URL", from: "address")], databases: postgres), env: [:], update: false)
        #expect(asks.needed.map(\.name) == ["STRIPE_KEY"])
        #expect(asks.optional.map(\.name) == ["SENTRY_DSN"])
        #expect(asks.own.isEmpty)
    }

    @Test func doesNotAskForWhatTheOwnEnvHas() throws {
        let asks = FolderQuestions(try planned([person("STRIPE_KEY", own: true), person("OTHER", own: true)]), env: ["": ["STRIPE_KEY": "sk_test"]], update: false)
        #expect(asks.own.map(\.name) == ["STRIPE_KEY"])
        #expect(asks.needed.map(\.name) == ["OTHER"])
    }

    @Test func asksANewVersionOnlyForWhatIsNew() throws {
        let plan = try planned([person("STRIPE_KEY"), person("NEW_KEY")], ask: ["NEW_KEY"])
        #expect(FolderQuestions(plan, env: [:], update: true).needed.map(\.name) == ["NEW_KEY"])
        #expect(FolderQuestions(plan, env: [:], update: false).needed.map(\.name) == ["STRIPE_KEY", "NEW_KEY"])
    }

    @Test func readsTheEnvOfTheAppFirst() throws {
        let plan = try planned([], apps: #"[{"name":"api","dir":"apps/api","stack":"Node.js","answers":true}]"#), key = person("KEY", apps: ["api"])
        func value(_ env: PackedFolder.Env) -> String? { FolderQuestions(plan, env: env, update: false).value(key) }
        #expect(value(["": ["KEY": "root"], "apps/api": ["KEY": "api"]]) == "api")
        #expect(value(["": ["KEY": "root"], "apps/web": ["KEY": "web"]]) == "root")
        #expect(value(["apps/web": ["KEY": "web"]]) == nil)
    }

    @Test func aDatabaseIsNewUnlessSomebodyChooses() throws {
        let there = #"[{"kind":"postgres","serviceId":"\#(Self.db1)","name":"postgres"},{"kind":"redis","serviceId":"\#(Self.cache)","name":"cache"}]"#
        let asks = FolderQuestions(try planned([database], databases: postgres, there: there), env: [:], update: false)
        #expect(asks.databases[0].among.map(\.kind) == [.new, .service(Self.db1)])
        #expect(asks.answers(values: [:], start: [:], databases: [:]).databases == ["postgres": "new"])
        #expect(asks.answers(values: [:], start: [:], databases: ["postgres": .service(Self.db1)]).databases == ["postgres": Self.db1.uuidString.lowercased()])
    }

    @Test func aDatabaseStaysWhereTheEnvSays() throws {
        let address = "postgres://me:p%40ss@db.example.com:5432/shop"
        let asks = FolderQuestions(try planned([ownDatabase], databases: elsewhere), env: ["": ["DATABASE_URL": address]], update: false)
        #expect(asks.databases[0].among[0] == .init(kind: .own, name: "db.example.com"))
        let stays = asks.answers(values: [:], start: [:], databases: [:]), new = asks.answers(values: [:], start: [:], databases: ["postgres": .new])
        #expect(stays.databases.isEmpty && stays.values == ["DATABASE_URL": address])
        #expect(new.databases == ["postgres": "new"] && new.values.isEmpty)
    }

    @Test func takesAlongTheSecretsItWasWrittenWith() throws {
        let env = ["": ["DATABASE_URL": "postgres://db.example.com/shop", "ENCRYPTION_KEY": "mine"]]
        let asks = FolderQuestions(try planned([person("ENCRYPTION_KEY", from: "secret", of: "Postgres", own: true), ownDatabase], databases: elsewhere), env: env, update: false)
        #expect(asks.needed.isEmpty && asks.own.isEmpty && asks.optional.isEmpty)
        #expect(asks.answers(values: [:], start: [:], databases: [:]).values == env[""])
        #expect(asks.answers(values: [:], start: [:], databases: ["postgres": .new]).values.isEmpty)
    }

    @Test func neverShowsThePasswordOfAnAddress() throws {
        for address in ["postgres://u:secret@h.example.com/x", "mongodb+srv://u:secret@c0.example.net/x", "host=db password=secret", "postgres://u:sec/ret@h/x"] {
            let asks = FolderQuestions(try planned([ownDatabase], databases: elsewhere), env: ["": ["DATABASE_URL": address]], update: false)
            #expect(!asks.databases[0].among[0].name.contains("sec"))
        }
    }

    @Test func namesWhatStaysEmptyOnPurpose() throws {
        let sent = FolderQuestions(try planned([person("A"), person("B"), person("C", optional: true)]), env: [:], update: false).answers(values: ["A": "one", "B": "  ", "C": ""], start: [:], databases: [:])
        #expect(sent.values == ["A": "one"])
        #expect(sent.without == ["B"])
    }

    @Test func sendsTheEnvAndWhatWasChangedInIt() throws {
        let sent = FolderQuestions(try planned([person("A", own: true), person("B", own: true), person("C", own: true)]), env: ["": ["A": "1", "B": "2", "C": "3"]], update: false)
            .answers(values: ["B": "other", "C": ""], start: [:], databases: [:])
        #expect(sent.values == ["A": "1", "B": "other"])
        #expect(sent.without == ["C"])
    }

    @Test func leavesTheDatabasesOfANewVersionAlone() throws {
        let asks = FolderQuestions(try planned([database], databases: postgres, ask: []), env: [:], update: true)
        #expect(asks.answers(values: [:], start: [:], databases: [:]) == FolderAnswers(update: true))
    }

    @Test func theButtonSaysWhatIsMissing() {
        #expect((0...3).map { FolderQuestions.deploys(missing: $0, of: 3) } == ["Deploy", "Deploy Without It", "Deploy Without 2 of Them", "Deploy Without Them"])
        #expect(FolderQuestions.deploys(missing: 1, of: 1) == "Deploy Without It")
    }

    @Test func aPastedEnvFillsAllItNames() {
        #expect(FolderQuestions.pasted("A=1\nB=2\nX=3", into: "A", known: ["A", "B"]) == ["A": "1", "B": "2"])
        #expect(FolderQuestions.pasted("-----BEGIN-----\nabc\n-----END-----\n", into: "KEY", known: ["KEY"]) == ["KEY": "-----BEGIN-----\nabc\n-----END-----"])
        #expect(FolderQuestions.pasted("one line\n", into: "KEY", known: ["KEY"]) == nil)
    }

    @Test func aHintBeginsLikeASentence() {
        #expect(FolderQuestions.hint("from https://example.com") == "From https://example.com")
        #expect(FolderQuestions.hint("sk_test_1") == "sk_test_1")
    }

    @Test func aBrokenCommandIsOneLine() {
        #expect(FolderQuestions.oneLine("gunicorn app:app \\\n  --bind 0.0.0.0:8000 \\\r\n  --workers 2\n") == "gunicorn app:app --bind 0.0.0.0:8000 --workers 2")
    }

    @Test func saysInTheDashboardsWordsWhatWentWrong() {
        let away = "Cannot reach Servera. Try again in a moment."
        #expect(FolderWork.sentence(URLError(.cannotConnectToHost)) == away)
        #expect(FolderWork.sentence(APIError(status: 502, message: nil)) == away)
        #expect(FolderWork.sentence(APIError(status: 500, message: nil)).hasPrefix("Servera could not do this."))
        #expect(FolderWork.sentence(APIError(status: 422, message: "it isn't there: 'a'")) == "It isn’t there: 'a'")
    }
}
