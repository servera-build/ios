import Foundation
import Testing
@testable import Servera

/// Changes to rows until they are applied, as the dashboard's edits.test.ts; and who uses a database.
struct DataTests {
    private let seven = RowKey(columns: ["id"], values: ["7"])
    private let eight = RowKey(columns: ["id"], values: ["8"])

    private func edits(_ make: (inout TableEdits) -> Void) -> TableEdits {
        var t = TableEdits()
        make(&t)
        return t
    }

    private func update(_ key: RowKey, _ values: [String: String?], was: [String: String?]) -> DBRowChange {
        DBRowChange(op: "update", key: key.fields, values: values, was: was)
    }

    @Test @MainActor func aStoredValueIsKnownUnlessOnlyAPartWasRead() {
        let stored: (cells: [String?], cut: Set<Int>) = (["1", "Ada", "the beg", nil], [2])
        #expect(TableRows.held(1, stored, nil) == .some("Ada"))
        #expect(TableRows.held(2, stored, nil) == .none)
        #expect(TableRows.held(3, stored, nil) == .some(nil))
        #expect(TableRows.held(2, stored, ["1", "Ada", "the beginning", nil]) == .some("the beginning"))
    }

    @Test func sendsWhatAColumnHeldWhenItWasRead() {
        var t = edits { $0.set(seven, "status", to: "paid", was: .some("open")) }
        #expect(t.changes == [update(seven, ["status": "paid"], was: ["status": "open"])])
        // The grid already shows the changed value, so what it was is known from the first change.
        t.set(seven, "note", to: nil, was: .some("late"))
        t.set(seven, "status", to: "open", was: .some("paid"))
        #expect(t.changes == [update(seven, ["note": nil], was: ["note": "late"])])
        t.set(seven, "note", to: "late", was: .some(nil))
        #expect(t.count == 0)
    }

    @Test func doesNotSendItWhenOnlyAPartWasRead() {
        #expect(edits { $0.set(seven, "body", to: "short", was: nil) }.changes == [update(seven, ["body": "short"], was: [:])])
    }

    @Test func holdsWhatWasNull() throws {
        let t = edits { $0.set(seven, "note", to: "x", was: .some(nil)) }
        #expect(t.changes == [update(seven, ["note": "x"], was: ["note": nil])])
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t.changes)) as? [[String: Any]]
        #expect((sent?.first?["was"] as? [String: Any])?["note"] is NSNull)
    }

    @Test func settlesWhatOthersChangedMeanwhile() throws {
        var t = edits {
            $0.set(seven, "paid", to: "true", was: .some("false"))
            $0.set(seven, "note", to: "mine", was: .some("read"))
            $0.set(eight, "note", to: "x", was: .some("y"))
        }
        let sent = t.changes, at = try #require(sent.firstIndex { $0.key == seven.fields })
        let answer = try JSONDecoder().decode([DBChangedRow].self, from: Data(#"[{"change":\#(at),"values":{"note":"theirs"}},{"change":\#(1 - at),"gone":true}]"#.utf8))
        let met = t.met(answer, sent: sent)
        #expect(met == [.init(key: seven, values: [.init(column: "note", theirs: "theirs", mine: "mine")]), .init(key: eight, gone: true)])
        var theirs = t
        theirs.keepTheirs(met)
        #expect(theirs.changes == [update(seven, ["paid": "true"], was: ["paid": "false"])])
        t.overwrite(met)
        #expect(t.changes == [update(seven, ["paid": "true", "note": "mine"], was: ["paid": "false", "note": "theirs"])])
    }

    @Test func nothingIsLeftWhenSomebodyWroteTheSame() throws {
        var t = edits { $0.set(seven, "paid", to: "true", was: .some("false")) }
        let met = t.met([DBChangedRow(change: 0, values: ["paid": "t"])], sent: t.changes)
        #expect(met.first?.values.first?.theirs == "true")
        t.overwrite(met)
        #expect(t.count == 0)
    }

    @Test @MainActor func opensTheFirstTableThatIsNotATools() {
        func table(_ name: String) -> DBTable { DBTable(schema: "public", name: name, kind: "table", estimate: 0, bytes: 0, hasPk: true) }
        #expect(DataDesk.first(of: [table("_prisma_migrations"), table("orders"), table("users")])?.name == "orders")
        #expect(DataDesk.first(of: [table("_prisma_migrations")])?.name == "_prisma_migrations")
        #expect(DataDesk.first(of: []) == nil)
    }

    /// 2^53 + 1 is the first number a Double rounds.
    @Test func keepsTheDigitsOfABigNumber() throws {
        let text = #"{"n":{"$numberLong":"9007199254740993"},"plain":9007199254740993}"#
        let read = try #require(JSONText.parse(text))
        #expect(read.text(pretty: false).contains("9007199254740993"))
        #expect(try DocumentText.read(#"{ n: 9007199254740993, m: NumberLong("9223372036854775807") }"#).get().components(separatedBy: "9007199254740993").count == 2)
        #expect(try DocumentText.read(#"{ m: NumberLong("9223372036854775807") }"#).get().contains("9223372036854775807"))
        #expect(DocumentTable.condition(DBFilter(c: "n", op: "eq", v: "9007199254740993"), "long").contains(#"NumberLong("9007199254740993")"#))
    }

    // MARK: Who uses a database

    private static let ids = ["old", "new", "standby", "web", "worker"].enumerated().reduce(into: [String: UUID]()) { $0[$1.element] = UUID(uuidString: "00000000-0000-0000-0000-00000000000\($1.offset)") }

    private func canvas(_ connections: [(String, String)]) throws -> Canvas {
        func id(_ name: String) -> String { Self.ids[name]!.uuidString }
        let services = Self.ids.keys.sorted().map { name in
            let more = name == "new" ? #","restoredFrom":"\#(id("old"))""# : name == "standby" ? #","standbyOf":"\#(id("old"))""# : ""
            return #"{"service":{"id":"\#(id(name))","projectId":"\#(UUID().uuidString)","name":"\#(name)","kind":"app","createdAt":"2026-12-01T00:00:00Z","updatedAt":"2026-12-01T00:00:00Z"\#(more)}}"#
        }
        let uses = connections.map { #"{"from":"\#(id($0.0))","to":"\#(id($0.1))","keys":["DATABASE_URL"]}"# }
        return try APIClient.jsonDecoder.decode(Canvas.self, from: Data(#"{"services":[\#(services.joined(separator: ","))],"connections":[\#(uses.joined(separator: ","))]}"#.utf8))
    }

    private func users(_ canvas: Canvas, _ changed: [WaitingList.Entry] = []) -> RestoredUsers {
        RestoredUsers(canvas.services, canvas.connections ?? [], id: Self.ids["new"]!, from: Self.ids["old"]!, changes: changed)
    }

    @Test func namesThoseThatUseTheOriginal() throws {
        let found = users(try canvas([("web", "old"), ("standby", "old"), ("new", "old")]))
        #expect(found.other?.name == "old")
        #expect(found.using.map(\.name) == ["web"])
        #expect(found.waiting.isEmpty)
    }

    @Test func namesThoseThatWillUseThisOneUntilTheyAreDeployed() throws {
        let map = try canvas([("web", "new"), ("worker", "new")])
        func changed(_ key: String) throws -> [WaitingList.Entry] {
            [try APIClient.jsonDecoder.decode(WaitingList.Entry.self, from: Data(#"{"service":{"id":"\#(Self.ids["web"]!.uuidString)","name":"web"},"changes":{"variables":[{"key":"\#(key)","change":"edited"}],"shared":[]}}"#.utf8))]
        }
        #expect(users(map, try changed("DATABASE_URL")).waiting.map(\.name) == ["web"])
        // Another of its changes says nothing about the database.
        #expect(users(map, try changed("PORT")).waiting.isEmpty)
        #expect(users(map).waiting.isEmpty)
    }

    @Test func aDeleteNamesWhoLosesTheDatabase() throws {
        let here = try canvas([("web", "old"), ("standby", "old"), ("new", "old")]), old = Self.ids["old"]!
        #expect(WhoLosesIt(old, canvases: [here], previews: 0).users == ["new", "web"])
        #expect(!WhoLosesIt(old, canvases: [here], previews: 0).everywhere)
        #expect(WhoLosesIt(old, canvases: [here, here], previews: 0).everywhere)
        #expect(WhoLosesIt(old, canvases: [here], previews: 1).everywhere)
    }
}
