import Foundation
import Testing
@testable import Servera

/// What the dashboard's tests of its variables say (web/src/lib/dotenv.test.ts, references.test.ts and
/// features/variables/model.test.ts), said of this app.
struct DotenvTests {
    private func read(_ text: String) -> [String: String] { Dotenv.parse(text).values }

    @Test func readsNamesValuesCommentsAndExport() {
        #expect(Dotenv.parse("# settings\nPORT=3000\nexport NODE_ENV=production # not test\n\nEMPTY=\n")
            == Dotenv.Parsed(values: ["PORT": "3000", "NODE_ENV": "production", "EMPTY": ""]))
        #expect(read("COLOR=#fff\nURL=https://a.b/#top\nPASS=\"a # b\" # why") == ["COLOR": "#fff", "URL": "https://a.b/#top", "PASS": "a # b"])
        #expect(read("EMPTY= # not set\nWORDS=a b # two") == ["EMPTY": "", "WORDS": "a b"])
        #expect(read("\u{FEFF}A=1\r\nB=2\rC=3") == ["A": "1", "B": "2", "C": "3"])
    }

    @Test func readsEscapesOnlyBetweenDoubleQuotes() {
        #expect(read(#"A="C:\\new\\table""#) == ["A": #"C:\new\table"#])
        #expect(read(#"A="one\ntwo \"three\"""#) == ["A": "one\ntwo \"three\""])
        #expect(read(#"A='C:\new'"#) == ["A": #"C:\new"#])
        #expect(read(#"A="\d+""#) == ["A": #"\d+"#])
    }

    @Test func readsAValueOverSeveralLines() {
        let key = "-----BEGIN KEY-----\n  abc==\ndef\n-----END KEY-----"
        #expect(Dotenv.parse("KEY=\"\(key)\" # the key\nNEXT=1") == Dotenv.Parsed(values: ["KEY": key, "NEXT": "1"]))
        #expect(read("KEY='\(key)'\nNEXT=1") == ["KEY": key, "NEXT": "1"])
    }

    @Test func saysWhichLineItCouldNotRead() {
        let env = Dotenv.parse("A=1\nnonsense\n2B=x\nC=\"open\nD=4")
        #expect(env.values == ["A": "1", "D": "4"])
        #expect(env.errors.map(\.line) == [2, 3, 4])
        #expect(Dotenv.parse("\nA=\"x\ny\" z").errors == [Dotenv.Refusal(line: 3, why: "text after the closing quote of A")])
    }

    @Test func writesWhatItReadsBackTheSame() {
        let values = [
            "PLAIN": "value", "EMPTY": "", "SPACES": "  a  b  ", "HASH": "#1", "JSON": #"{"a": "b", "c": [1, 2]}"#,
            "WINDOWS": #"C:\new\table"#, "LINES": "one\ntwo\r\nthree", "QUOTES": #"it's "so" \ here"#, "BACKTICK": "`x`",
            "REF": "${{Postgres.DATABASE_URL}}?ssl=true", "TAB": "a\tb",
        ]
        #expect(Dotenv.parse(Dotenv.write(values)) == Dotenv.Parsed(values: values))
        #expect(Dotenv.write(["B": "1", "A": #"{"x":1}"#]) == "A='{\"x\":1}'\nB=1")
    }

    @Test func knowsAName() {
        for name in ["DATABASE_URL", "_x1"] { #expect(Dotenv.isName(name)) }
        for name in ["1A", "A-B", "", String(repeating: "A", count: 257)] { #expect(!Dotenv.isName(name)) }
    }

    @Test func takesAPasteForVariablesOnlyWhereItIsSome() {
        #expect(Dotenv.pasted("A=1\nB=2")?.values == ["A": "1", "B": "2"])
        #expect(Dotenv.pasted("API_URL=https://a.b/c?d=e")?.values == ["API_URL": "https://a.b/c?d=e"])
        #expect(Dotenv.pasted("A=1\nnot a line\nB=2")?.errors.count == 1)
        for text in [
            "-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQEFAASC\nBKcwggSjAgEAAoIBAQC7VJTUt9Us8cKj==\n-----END PRIVATE KEY-----",
            "https://example.com/?a=1&b=2", "const a = 1", "hello there", "c2VjcmV0cw==", "dGhlIHNlY3JldCBrZXk=\n", "",
        ] { #expect(Dotenv.pasted(text) == nil, "\(text)") }
    }
}

private func scope(_ id: String, _ name: String, _ slug: String, _ own: [String], provided: [String] = ["SERVERA_PRIVATE_DOMAIN"], kind: String = "app", template: String? = nil) -> References.Scope {
    References.Scope(id: id, name: name, slug: slug, kind: kind, template: template, own: own, provided: provided)
}

struct ReferencesTests {
    private let refs = References(shared: ["LOG_LEVEL"], services: [
        scope("api", "api", "api", ["DATABASE_URL", "JWT_SECRET"]),
        scope("pg", "Postgres", "postgres", ["DATABASE_URL", "POSTGRES_PASSWORD", "PGHOST"], kind: "database", template: "postgres"),
        scope("mail", "api.example.com", "api-example-com", ["URL"]),
    ])

    private func gaps(_ value: String, _ own: String? = nil) -> [References.Gap?] {
        Reference.split(value).compactMap(\.reference).map { refs.gap($0, in: own) }
    }

    @Test func splitsAValue() {
        #expect(Reference.split("http://${{ api.SERVERA_PRIVATE_DOMAIN }}:3000") == [
            .init(text: "http://", at: 0),
            .init(text: "${{ api.SERVERA_PRIVATE_DOMAIN }}", at: 7, reference: Reference(scope: "api", key: "SERVERA_PRIVATE_DOMAIN")),
            .init(text: ":3000", at: 40),
        ])
        #expect(Reference.split("").isEmpty)
        #expect(Reference.whole(#"${{"api.example.com".URL}}"#) == Reference(scope: "api.example.com", key: "URL"))
        #expect(Reference.whole("${{ 'My App'.URL }}") == Reference(scope: "My App", key: "URL"))
        #expect(Reference.whole(" ${{Postgres.DATABASE_URL}} ") == Reference(scope: "Postgres", key: "DATABASE_URL"))
        for text in ["${{A}}${{B}}", "x${{A}}", "text"] { #expect(Reference.whole(text) == nil) }
    }

    @Test func knowsWhatLeadsNowhere() {
        #expect(gaps("${{Postgres.DATABASE_URL}} ${{postgres.DATABASE_URL}} ${{POSTGRES.PGHOST}}", "api") == [nil, nil, nil])
        #expect(gaps("${{Postgres.database_url}}", "api") == [.variable])
        #expect(gaps(#"${{"api.example.com".URL}} ${{api-example-com.URL}}"#, "api") == [nil, nil])
        #expect(gaps("${{postgres.POSTGRES_PASSWORD}}", "pg") == [nil])
        #expect(gaps("${{JWT_SECRET}} ${{SERVERA_PRIVATE_DOMAIN}} ${{LOG_LEVEL}}", "api") == [nil, nil, .variable])
        #expect(gaps("${{shared.LOG_LEVEL}} ${{Shared.LOG_LEVEL}} ${{shared.GONE}}", "api") == [nil, nil, .variable])
        #expect(gaps("${{JWT_SECRET}} ${{Mongo.URL}}") == [nil, .service])
    }

    @Test func followsTheListInView() {
        let now = refs.with(["NEW"], of: "api")
        #expect(now.gap(Reference(scope: "", key: "NEW"), in: "api") == nil)
        #expect(now.gap(Reference(scope: "", key: "JWT_SECRET"), in: "api") == .variable)
        #expect(refs.with(["REGION"], of: nil).gap(Reference(scope: "shared", key: "REGION"), in: "api") == nil)
    }

    @Test(arguments: [
        ("Postgress.DATABASE_URL", "Postgres.DATABASE_URL"), ("Database.PGHOST", "Postgres.PGHOST"), ("Mongo.MONGO_URL", nil),
        ("Postgres.DATABSE_URL", "Postgres.DATABASE_URL"), ("shared.LOGLEVEL", "shared.LOG_LEVEL"), ("JWT_SECRT", "JWT_SECRET"), ("Postgres.STRIPE_KEY", nil),
    ] as [(String, String?)])
    func saysWhatItMostLikelyMeant(_ path: String, _ meant: String?) throws {
        let r = try #require(Reference.whole("${{\(path)}}"))
        #expect(refs.repair(r, among: refs.candidates(for: "api")) == meant)
    }

    @Test func tellsNamesThatAreAlike() {
        #expect(alike("DATABASE_URL", "database-url") == 1)
        #expect(alike("POSTGRES_PASSWORD", "POSTGRES_PASWORD") > 0.8)
        #expect(alike("REDIS_URL", "STRIPE_KEY") < 0.3)
        #expect(alike("", "A") == 0)
    }

    @Test func namesAServiceBySlugWhereItMust() {
        let paths = refs.candidates(for: "api").map(\.path)
        #expect(paths.contains("Postgres.DATABASE_URL") && paths.contains("api-example-com.URL"))
        let twins = References(shared: [], services: [scope("1", "Web", "web", ["A"], provided: []), scope("2", "web", "web-2", ["A"], provided: [])])
        #expect(twins.candidates(for: nil).map(\.path) == ["web.A", "web-2.A"])
        #expect(!refs.candidates(for: "api", except: "JWT_SECRET").contains { $0.path == "JWT_SECRET" })
        #expect(!refs.candidates(for: nil, except: "LOG_LEVEL").contains { $0.path == "shared.LOG_LEVEL" })
        #expect(refs.candidates(for: "api", except: "LOG_LEVEL").contains { $0.path == "shared.LOG_LEVEL" })
    }

    private func offered(_ query: String, _ name: String = "", except: String? = nil) -> [String] {
        ReferenceMatch.rank(query, refs.candidates(for: "api", except: except), for: name).map(\.candidate.path)
    }

    @Test func offersWhatSuitsFirst() {
        #expect(offered("", "DATABASE_URL", except: "DATABASE_URL").first == "Postgres.DATABASE_URL")
        #expect(offered("", "PG_HOST").first == "Postgres.PGHOST")
        #expect(offered("", "POSTGRES_HOST").first?.hasPrefix("Postgres.") == true)
        #expect(offered("", "LOG_LEVEL").first == "shared.LOG_LEVEL")
        #expect(offered("", "SOMETHING_ELSE") == [
            "Postgres.DATABASE_URL", "api-example-com.SERVERA_PRIVATE_DOMAIN", "shared.LOG_LEVEL", "api-example-com.URL", "Postgres.PGHOST",
            "Postgres.POSTGRES_PASSWORD", "DATABASE_URL", "JWT_SECRET", "Postgres.SERVERA_PRIVATE_DOMAIN", "SERVERA_PRIVATE_DOMAIN",
        ])
    }

    @Test func offersABucketsKeysAsWhatItIsReachedBy() {
        let keys = ["ACCESS_KEY_ID", "BUCKET", "ENDPOINT", "PRIVATE_ENDPOINT", "REGION", "SECRET_ACCESS_KEY"]
        let uploads = scope("files", "uploads", "uploads", [], provided: keys + ["SERVERA_BUCKET_NAME", "SERVERA_PRIVATE_DOMAIN"], kind: "bucket")
        let all = References(shared: ["REGION"], services: refs.services + [uploads]).candidates(for: "api")
        func offered(_ name: String) -> [String] { ReferenceMatch.rank("", all, for: name).map(\.candidate.path) }
        #expect(Array(offered("SOMETHING_ELSE").prefix(8)) == ["Postgres.DATABASE_URL", "api-example-com.SERVERA_PRIVATE_DOMAIN"] + keys.map { "uploads.\($0)" })
        #expect(offered("AWS_ACCESS_KEY_ID").first == "uploads.ACCESS_KEY_ID")
        #expect(offered("S3_BUCKET").first == "uploads.BUCKET")
        #expect(offered("S3_ENDPOINT").first == "uploads.ENDPOINT")
        #expect(Array(offered("AWS_REGION").prefix(2)) == ["uploads.REGION", "shared.REGION"])
    }

    @Test func findsOneFromAFewLetters() {
        #expect(offered("postgres").first == "Postgres.DATABASE_URL")
        #expect(offered("pgs").first?.hasPrefix("Postgres.") == true)
        #expect(offered("pghost").first == "Postgres.PGHOST")
        #expect(offered("log").first == "shared.LOG_LEVEL")
        #expect(offered("postgres.pass").first == "Postgres.POSTGRES_PASSWORD")
        #expect(offered("zzz").isEmpty)
        #expect(offered("pgs", "DATABASE_URL").first == "Postgres.DATABASE_URL")
    }

    @Test(arguments: [
        ("$", "", 0, 1, ""), ("http://$ap", "", 7, 10, "ap"), ("${{My App.UR", "", 0, 12, "My App.UR"), ("a ${{ ", "", 2, 6, ""),
        ("${{Post", "gres.PGHOST}}/x", 0, 20, "Post"), ("${{pg", "}}", 0, 7, "pg"), ("${{pg", " and ${{B}}", 0, 5, "pg"),
    ])
    func knowsTheOneAtTheCaret(_ before: String, _ after: String, _ from: Int, _ to: Int, _ query: String) {
        #expect(TypedReference.at(before.utf16.count, in: before + after) == TypedReference(range: NSRange(location: from, length: to - from), query: query))
    }

    @Test(arguments: ["$post ", "text", "pa$sword", "$$", "${{A}} and", "${{A}}"])
    func knowsWhereThereIsNone(_ text: String) {
        #expect(TypedReference.at(text.utf16.count, in: text) == nil)
    }
}

private func variable(_ key: String, _ value: String, sealed: Bool = false) -> ListedVariable { ListedVariable(key: key, value: value, sealed: sealed) }

private func change(_ key: String, _ kind: VariableChange.Kind) -> VariableChange { VariableChange(key: key, change: kind) }

private func list(_ variables: [ListedVariable], warnings: [String]? = [], changes: [String: VariableChange] = [:]) -> VariableList {
    let read = variables.filter { !$0.isSealed && !VariableList.leads($0.value) }
    return VariableList(variables: variables, resolved: Dictionary(uniqueKeysWithValues: read.map { ($0.key, $0.value) }),
                        unreadable: Set(variables.filter(\.isSealed).map(\.key)), warnings: warnings, changes: changes)
}

struct VariableEditTests {
    private let held = list([variable("B", "1"), variable("S", "", sealed: true)])

    @Test func showsAtOnceByName() {
        let now = held.patched(VariablePatch(set: ["A": "x", "B": "2"]), deployed: true)
        #expect(now.variables.map(\.key) == ["A", "B", "S"])
        #expect(now.resolved == ["A": "x", "B": "2"])
        #expect(now.changes == ["A": change("A", .added), "B": change("B", .edited)])
        #expect(held.patched(VariablePatch(set: ["A": "x"]), deployed: false).changes.isEmpty)
        #expect(held.patched(VariablePatch(set: ["B": "${{api.HOST}}"]), deployed: true).resolved.isEmpty)
    }

    @Test func keepsASealedOneSealed() {
        let now = held.patched(VariablePatch(set: ["S": "new"]), deployed: true)
        #expect(now["S"] == variable("S", "", sealed: true))
        #expect(now.unreadable == ["S"] && now.resolved["S"] == nil)
        let sealed = held.patched(VariablePatch(seal: ["B"]), deployed: true)
        #expect(sealed["B"] == variable("B", "", sealed: true))
        #expect(sealed.unreadable == ["S", "B"] && sealed.resolved.isEmpty)
    }

    @Test func deletes() {
        let remove = VariablePatch(remove: ["B"])
        #expect(held.patched(remove, deployed: true).changes == ["B": change("B", .removed)])
        var new = held
        new.changes = ["B": change("B", .added)]
        #expect(new.patched(remove, deployed: true).changes.isEmpty)
        let gone = list([], changes: ["B": change("B", .removed)])
        #expect(gone.patched(VariablePatch(set: ["B": "3"]), deployed: true).changes == ["B": change("B", .edited)])
    }

    @Test func saysTheSameWhileTheAnswerComesInHalves() {
        let added = held.edit(VariablePatch(set: ["A": "x"]), deployed: true), waiting = ["A": change("A", .added)]
        let values = list([variable("A", "x"), variable("B", "1")])
        var changes = held, both = values
        changes.changes = waiting
        both.changes = waiting
        for half in [values, changes, both] { #expect(half.with(added, deployed: true).changes == waiting) }
        let removed = held.edit(VariablePatch(remove: ["B"]), deployed: true)
        #expect(list([variable("S", "", sealed: true)]).with(removed, deployed: true).changes == ["B": change("B", .removed)])
        let quiet = held.with(held.edit(VariablePatch(set: ["A": "x"], remove: ["B"]), deployed: false), deployed: false)
        #expect(quiet.changes.isEmpty && quiet.variables.map(\.key) == ["A", "S"])
    }

    @Test func isPutBackFromWhatTheListHeld() {
        #expect(held.inverse(VariablePatch(set: ["A": "x", "B": "2"], remove: [])) == VariablePatch(set: ["B": "1"], remove: ["A"]))
        #expect(held.inverse(VariablePatch(remove: ["B"])) == VariablePatch(set: ["B": "1"], remove: []))
        #expect(held.inverse(VariablePatch(set: ["S": "new"])) == nil)
        #expect(held.inverse(VariablePatch(remove: ["S"])) == nil)
    }
}

struct VariableListTests {
    private let refs = References(shared: ["LOG_LEVEL", "REGION"], services: [
        scope("api", "api", "api", ["HOST", "PORT", "URL"]), scope("pg", "Postgres", "postgres", ["DATABASE_URL", "POSTGRES_PASSWORD"]),
    ])

    @Test func anotherNameTakesAlongWhatLeadsToIt() {
        let own = list([variable("HOST", "h"), variable("URL", "http://${{HOST}}:${{ api.HOST }}/${{Postgres.HOST}}"), variable("S", "", sealed: true)])
        #expect(own.renamed("HOST", to: "NAME", refs, of: "api")
            == VariablePatch(set: ["NAME": "h", "URL": "http://${{NAME}}:${{api.NAME}}/${{Postgres.HOST}}"], remove: ["HOST"]))
        let shared = list([variable("REGION", "eu"), variable("X", "${{shared.REGION}}-${{api.REGION}}")])
        #expect(shared.renamed("REGION", to: "ZONE", refs, of: nil) == VariablePatch(set: ["ZONE": "eu", "X": "${{shared.ZONE}}-${{api.REGION}}"], remove: ["REGION"]))
        #expect(list([variable("A", "${{A}}")]).renamed("A", to: "B", refs, of: "api") == VariablePatch(set: ["B": "${{B}}"], remove: ["A"]))
    }

    @Test func countsAndSaysWhatWasDone() {
        let held = list([variable("A", "1"), variable("S", "", sealed: true)])
        #expect(held.news(["A": "1", "B": "2", "S": "x"]) == ["B": "2", "S": "x"])
        #expect(held.counts(VariablePatch(set: ["A": "2", "B": "2"], remove: ["S"])) == VariableList.Counts(added: 1, updated: 1, deleted: 1))
        #expect(VariableList.Counts(added: 5).said == "5 variables added")
        #expect(VariableList.Counts(added: 1).said == "1 variable added")
        #expect(VariableList.Counts(added: 1, updated: 2, deleted: 3).said == "1 added, 2 updated, 3 deleted")
        #expect(VariableList.Counts().said == "Nothing changed")
        func lines(_ n: Int...) -> [Dotenv.Refusal] { n.map { Dotenv.Refusal(line: $0, why: "expected NAME=value") } }
        #expect(VariableList.leftOut([]) == nil)
        #expect(VariableList.leftOut(lines(3)) == "Line 3 was left out: expected NAME=value")
        #expect(VariableList.leftOut(lines(3, 5, 8, 9)) == "Lines 3, 5, 8 and 9 were left out")
        #expect(VariableList.leftOut(lines(1, 2, 3, 4, 5)) == "5 lines were left out")
    }

    @Test func holdsTheDeletedOnesAmongTheOthers() {
        let held = list([variable("API_KEY", "secret"), variable("DB", "${{Postgres.DATABASE_URL}}"), variable("S", "", sealed: true)],
                        changes: ["OLD": change("OLD", .removed), "API_KEY": change("API_KEY", .edited)])
        let rows = held.rows(withDeleted: true)
        #expect(rows.map(\.key) == ["API_KEY", "DB", "OLD", "S"] && rows.map { $0.gone != nil } == [false, false, true, false])
        #expect(held.rows(withDeleted: false).map(\.key) == ["API_KEY", "DB", "S"])
        func found(_ text: String) -> [String] { rows.filter { $0.found(text) }.map(\.key) }
        #expect(found("api key") == ["API_KEY"] && found("postgres") == ["DB"] && found("old") == ["OLD"])
        #expect(found("secret").isEmpty, "a hidden value was searched")
    }

    @Test func isEditedAsText() {
        let held = list([variable("KEY", "a\nb"), variable("S", "", sealed: true), variable("A", "1")])
        #expect(held.asText == "A=1\nKEY=\"a\\nb\"\n# S is sealed")
        #expect(held.fromText(held.asText).patch == VariablePatch(set: [:]))
        #expect(held.fromText("A=2\nNEW=3").patch == VariablePatch(set: ["A": "2", "NEW": "3"], remove: ["KEY"]))
        #expect(held.fromText(held.asText + "\nS=new").patch == VariablePatch(set: ["S": "new"]))
        #expect(held.fromText("A=1\nwhat").errors.count == 1)
    }

    @Test func isCopiedAsTheAppGetsIt() {
        var held = list([variable("DB", "${{Postgres.DATABASE_URL}}"), variable("S", "", sealed: true), variable("T", "${{S}}"), variable("U", "${{gone.X}}")])
        held.resolved = ["DB": "postgres://x", "U": ""]
        held.unreadable = ["S", "T"]
        #expect(held.toCopy == ("DB=postgres://x\nU=", 2, 2))
        #expect(list([variable("X", "${{api.HOST}}")]).toCopy.text.contains("${{api.HOST}}"))
    }

    private func problems(_ variables: [ListedVariable], _ warnings: [String]?, _ own: String? = "api") -> (rows: [String: VariableProblem], rest: [String]) {
        VariableProblem.of(list(variables, warnings: warnings), refs, in: own)
    }

    @Test func saysWhatIsWrongAndWhatMendsIt() {
        let one = problems([variable("URL", "x${{Postgress.DATABASE_URL}}y")], [#"reference to unknown service "Postgress""#])
        #expect(one.rows["URL"] == VariableProblem(text: "No service is called Postgress", fix: .init(path: "Postgres.DATABASE_URL", value: "x${{Postgres.DATABASE_URL}}y"),
                                                   at: NSRange(location: 1, length: 27)))
        #expect(one.rest.isEmpty)
        let three = problems([variable("A", "${{Postgres.STRIPE_KEY}}"), variable("B", "${{NOPE}}"), variable("C", "${{shared.REGON}}")],
                             ["Postgres.STRIPE_KEY", "api.NOPE", "shared.REGON"].map { "reference to unknown variable \($0)" }).rows
        #expect(three["A"]?.text == "Postgres has no variable called STRIPE_KEY" && three["A"]?.fix == nil)
        #expect(three["B"]?.text == "No variable is called NOPE")
        #expect(three["C"]?.text == "No shared variable is called REGON" && three["C"]?.fix?.path == "shared.REGION")
        #expect(problems([variable("A", "${{nope.X}}")], []).rows.isEmpty, "the server did not say so")
        #expect(problems([variable("A", "${{nope.X}}")], nil, nil).rows["A"]?.text == "No service is called nope")
        let circle = problems([variable("HOST", "${{URL}}"), variable("URL", "${{HOST}}/${{PORT}}")], ["circular variable reference: api.HOST"])
        #expect(circle.rows == ["HOST": VariableProblem(text: "It leads back to itself", at: NSRange(location: 0, length: 8))] && circle.rest.isEmpty)
    }

    @Test func saysThatAServiceWasDeletedAndNeverTakesAnotherForIt() {
        let gone = VariableProblem.Gone(id: UUID(), name: "PostgreSQL"), said = [#"reference to unknown service "PostgreSQL""#]
        let one = VariableProblem.of(list([variable("URL", "${{PostgreSQL.DATABASE_URL}}")], warnings: said), refs, in: "api", deleted: [gone])
        #expect(one.rows["URL"] == VariableProblem(text: "PostgreSQL was deleted", gone: gone, at: NSRange(location: 0, length: 28)))
        #expect(VariableProblem.of(list([], warnings: said), refs, in: "api", deleted: [gone]).rest == ["PostgreSQL was deleted"])
    }

    @Test func whatIsBrokenFurtherOnBelongsToNoRow() {
        let said = ["variable references nested too deeply", #"reference to unknown service "gone""#, "something new"]
        let a = [variable("A", "${{Postgres.DATABASE_URL}}")]
        let rest = ["A value leads to a service called gone, which does not exist", "something new", "A value leads on through more than ten references"]
        #expect(problems(a, said).rows.isEmpty && problems(a, said).rest == rest)
        #expect(problems(a, said.reversed()).rest == rest, "the lines changed places")
    }

    @Test(arguments: [
        ("postgresql://app:p%40ss@db.internal:5432/app", "postgresql://app:•••@db.internal:5432/app"), ("redis://:p@ss@db.internal", "redis://:•••@db.internal"),
        ("https://example.com/a", "https://example.com/a"), ("sk_live_123456", "sk_l•••"), ("short", "•••"),
    ])
    func hidesWhatLetsSomeoneIn(_ value: String, _ shown: String) { #expect(VariableList.hushed(value) == shown) }

    @Test(arguments: [
        ("https://", "https://"), ("jdbc:postgresql://", "jdbc:postgresql://"), ("postgres://app:secret@", "postgres://••••"),
        (":", ":"), (", ", ", "), (":5432/app", "••••"), ("şifre", "••••"),
    ])
    func hidesWhatStandsBesideAReference(_ value: String, _ shown: String) { #expect(VariableList.veiled(value) == shown) }

    @Test func isSaidAloudWithoutItsSecret() {
        #expect(VariableList.spoken(variable("A", "x"), shown: false) == "hidden")
        #expect(VariableList.spoken(variable("A", "x"), shown: true) == "x")
        #expect(VariableList.spoken(variable("A", ""), shown: false) == "empty")
        #expect(VariableList.spoken(variable("A", "", sealed: true), shown: true) == "sealed")
        #expect(VariableList.spoken(variable("A", "http://${{api.HOST}}/v1"), shown: false) == "http:// api.HOST hidden")
        #expect(VariableList.spoken(variable("A", "pre${{api.HOST}}"), shown: true) == "pre api.HOST")
    }

    @Test func refusesWhatTheServerWould() {
        #expect(VariableList.asName("my new-key") == "my_new_key")
        #expect(VariableList.refusal("", "") == "It needs a name")
        #expect(VariableList.refusal("1A", "") == "A name starts with a letter")
        #expect(VariableList.refusal("A.B", "") == "A name has only letters, digits and _")
        #expect(VariableList.refusal(String(repeating: "A", count: 257), "")?.contains("256") == true)
        #expect(VariableList.refusal("_a1", "") == nil)
        #expect(VariableList.refusal("A", String(repeating: "x", count: 65536)) == nil)
        #expect(VariableList.refusal("A", String(repeating: "x", count: 65537))?.contains("64 KB") == true)
        #expect(VariableList.refusal("A", String(repeating: "ş", count: 40000))?.contains("64 KB") == true)
    }
}
