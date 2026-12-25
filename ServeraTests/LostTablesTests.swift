import Foundation
import Testing
@testable import Servera

/// Tables that disappeared from a database (ADR 0107): the cases of the dashboard's losses.test.ts.
@MainActor
struct LostTablesTests {
    private static let db = UUID(), copy = UUID()
    private static let now = day(14, 5)
    private static let detail = "users, orders, payments and 11 more, about 104,000 rows. A deploy of api was running."

    private static func day(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: hour, minute: minute, second: second))!
    }

    private static func loss(_ over: [String: Any] = [:]) throws -> DataLoss {
        var fields: [String: Any] = [
            "id": UUID().uuidString, "serviceId": db.uuidString, "service": "postgres", "state": "open", "quiet": false,
            "title": "14 tables disappeared from postgres", "detail": detail, "happenedAt": day(14, 2, 11).formatted(.iso8601), "exact": true,
        ]
        fields.merge(over) { $1 }
        return try APIClient.decode(DataLoss.self, from: String(decoding: JSONSerialization.data(withJSONObject: fields), as: UTF8.self))
    }

    private static func copied(_ state: String = "ready", _ detail: String? = nil) -> [String: Any] {
        var copy: [String: Any] = ["state": state, "serviceId": copy.uuidString, "startedAt": "2026-12-22T14:04:00Z"]
        copy["detail"] = detail
        return copy
    }

    private static func title(_ over: [String: Any] = [:], later days: Double = 0, elsewhere: Bool = false) throws -> String {
        LossWords(try loss(over), now: now.addingTimeInterval(days * 86_400), elsewhere: elsewhere).title.replacing("\u{a0}", with: " ")
    }
    private static func words(_ over: [String: Any]) throws -> LossWords { LossWords(try loss(over), now: now) }

    @Test func saysWhatAndWhen() throws {
        #expect(try Self.title() == "14 tables disappeared at 14:02")
        #expect(try Self.title(["exact": false]) == "14 tables disappeared around 14:02")
        #expect(try Self.title(later: 1) == "14 tables disappeared yesterday at 14:02")
        #expect(try Self.title(later: 3) == "14 tables disappeared on 22 December at 14:02")
        #expect(try Self.title(later: 30) == "14 tables disappeared on 22 December 2026 at 14:02")
        #expect(try Self.title(elsewhere: true) == "14 tables disappeared from postgres at 14:02")
        #expect(try Self.title(["title": "The table users in postgres lost its rows"]) == "The table users lost its rows at 14:02")
        let words = try Self.words([:])
        #expect(words.note == Self.detail && words.step == .reopen && !words.busy && !words.failed)
    }

    @Test func speaksOfOneThingAsIt() throws {
        let one = try Self.loss(["title": "The table users disappeared from postgres", "copy": Self.copied()])
        #expect(one.them == "It" && LossWords(one, now: Self.now).note == "It is open again in a copy beside this database.")
        #expect(try Self.loss().them == "Them")
    }

    @Test func saysWhyThereIsNoButton() throws {
        let words = try Self.words(["problem": "The log of that time is gone"])
        #expect(words.step == nil && words.note == Self.detail && words.problem == "The log of that time is gone.")
    }

    @Test func followsTheCopyThenTheWayBack() throws {
        func says(_ copy: [String: Any], back: [String: Any]? = nil) throws -> LossWords { try Self.words(back.map { ["copy": copy, "bringBack": $0] } ?? ["copy": copy]) }
        let preparing = try says(Self.copied("preparing"))
        #expect(preparing.step == .reopen && preparing.busy)
        let failed = try says(Self.copied("failed", "base backup checksum mismatch"))
        #expect(failed.note == "The copy could not be made: base backup checksum mismatch." && failed.failed && failed.step == .reopen)
        let ready = try says(Self.copied("ready", "The last second is missing"))
        #expect(ready.note == "They are open again in a copy beside this database. The last second is missing." && ready.step == .back && !ready.busy)
        let running = try says(Self.copied(), back: ["state": "running"])
        #expect(running.note == "They are being brought back." && running.step == .back && running.busy)
        let stuck = try says(Self.copied(), back: ["state": "failed", "detail": "the disk is full"])
        #expect(stuck.note == "They could not be brought back: the disk is full." && stuck.failed && stuck.step == .back)
    }

    @Test func waitsHereAndOnTheCopy() throws {
        let mine = try Self.loss(), looked = try Self.loss(["state": "copied", "endedWhy": "looked", "serviceId": UUID().uuidString, "copy": Self.copied()])
        let all = [mine, try Self.loss(["quiet": true]), try Self.loss(["state": "dismissed"]), looked]
        #expect(all.open(in: Self.db) == [mine])
        #expect(all.missing(besides: Self.copy) == looked)
        let back = [try Self.loss(["copy": Self.copied(), "endedWhy": "back"])]
        #expect(back.missing(besides: Self.copy) == nil && back.broughtBack(from: Self.copy) == back[0] && back.broughtBack(from: Self.db) == nil)
        #expect(all.broughtBack(from: Self.copy) == nil)
        #expect(try ["14 tables disappeared from postgres", "The table users in postgres lost its rows", "The database shop disappeared from postgres"].map { try Self.loss(["title": $0]).backIn }
            == ["The lost tables are back in postgres", "The lost table is back in postgres", "The lost database is back in postgres"])
        #expect([try Self.loss(["copy": Self.copied("preparing")])].missing(besides: Self.copy) == nil)
    }

    private func table(_ name: String, _ action: String, schema: String = "public", in database: String = "app") -> BackPlan.Table {
        BackPlan.Table(database: database, schema: schema, name: name, action: action)
    }
    private func plan(_ tables: BackPlan.Table..., keys: Bool = false, problem: String? = nil) -> BackPlan {
        BackPlan(tables: tables, others: keys ? [BackPlan.Other(kind: "foreign key")] : [], problem: problem)
    }

    @Test func saysWhatBringingThemBackDoes() {
        let two = plan(table("a", "create"), table("b", "create"))
        #expect(two.words("postgres") == "2 tables are created again, with everything they held then. It is all or nothing, and nothing else in postgres changes.")
        #expect(plan(table("a", "create"), table("b", "fill")).words("postgres").hasPrefix("1 table is created again and 1 is filled, with"))
        #expect(plan(table("b", "fill")).words("postgres")
            == "1 empty table is filled, with everything it held then. It is all or nothing, and nothing else in postgres changes. Writes to the table that is filled wait until it is done.")
        #expect(plan(table("a", "create"), table("b", "create"), keys: true).words("postgres")
            == "2 tables are created again, with everything they held then. It is all or nothing. Their foreign keys to and from other tables come back too, and writes to those wait until it is done.")
        #expect(plan(table("a", "create"), keys: true).words("postgres").contains("Its foreign keys"))
        // MySQL has no schemas, and cannot make tables and fill others in one go.
        let gone = table("a", "create", schema: ""), empty = table("b", "fill", schema: "")
        #expect(plan(gone, empty).words("mysql")
            .contains("Those that are gone come back first, all or none, and the empty ones are filled right after, and nothing else in mysql changes."))
        #expect(plan(gone).words("mysql").contains("It is all or nothing"))
        #expect(plan(gone).name(gone) == "a")
        #expect(plan(table("b", "skip"), problem: "there is nothing to bring back").words("postgres") == "There is nothing to bring back.")
    }

    @Test func namesATableByWhatTellsItApart() {
        let one = plan(table("users", "skip"), table("entries", "skip", schema: "audit"))
        #expect(one.tables.map(one.name) == ["users", "audit.entries"])
        let two = plan(table("users", "skip"), table("users", "skip", in: "shop"))
        #expect(two.tables.map(two.name) == ["app: users", "shop: users"])
    }
}
