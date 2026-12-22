import Foundation
import Testing
@testable import Servera

/// The list of what needs someone, as an installation sends it.
struct NeedsTests {
    private func list(project: String) throws -> NeedsList {
        try APIClient.decode(NeedsList.self, from: """
        {"state":"needs","count":1,"facts":[],"rows":[{"id":"down:api","rank":"broken","title":"api is down","where":"shop",
         "snoozable":false,"projectId":\(project),"action":{"label":"View Logs","url":"/projects/shop"}}]}
        """)
    }

    @Test func project() throws {
        let id = UUID()
        #expect(try list(project: "\"\(id.uuidString.lowercased())\"").rows.first?.projectId == id)
        #expect(try list(project: "null").rows.first?.projectId == nil)
    }

    /// A row that names no project it knows is still trouble, and the others with it.
    @Test func unknownProject() throws {
        let list = try list(project: "\"x\"")
        #expect(list.rows.map(\.title) == ["api is down"])
        #expect(list.rows.first?.projectId == nil)
        #expect(list.word.label == "1 needs you")
    }

    /// Tables that disappeared (ADR 0107) are one event, and its sentence says when.
    @Test func lostTables() throws {
        let at = Calendar.current.date(bySettingHour: 0, minute: 2, second: 0, of: .now)!
        func list(_ rows: String...) throws -> NeedsList {
            try APIClient.decode(NeedsList.self, from: "{\"state\":\"needs\",\"count\":1,\"facts\":[],\"rows\":[\(rows.joined(separator: ","))]}")
        }
        func row(_ id: String, _ more: String = "") -> String {
            "{\"id\":\"\(id)\",\"rank\":\"broken\",\"title\":\"4 tables disappeared from postgres\",\"snoozable\":false,\"action\":{\"label\":\"See Why\",\"url\":\"/projects/shop\"}\(more)}"
        }
        let now = try list(row("tables:1", ",\"at\":\"\(at.formatted(.iso8601))\""), row("tables:2", ",\"at\":\"\(at.formatted(.iso8601))\",\"atAbout\":true"), row("tables-unseen:db"))
        #expect(now.rows.map(\.says) == ["4 tables disappeared from postgres at\u{a0}00:02", "4 tables disappeared from postgres around\u{a0}00:02", "4 tables disappeared from postgres"])
        #expect(now.lost(since: try list(row("tables:1"))).map(\.id) == ["tables:2"])
    }
}
