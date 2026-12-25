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

    /// A row it cannot read, of a newer server, does not hide the trouble in the others.
    @Test func oneBadRow() throws {
        let row = #"{"id":"down:api","rank":"broken","title":"api is down","snoozable":false,"action":{"label":"View Logs","url":"/projects"}}"#
        let list = try APIClient.decode(NeedsList.self, from: """
        {"state":"needs","count":3,"checkedAt":"soon","facts":[{"id":"x"},{"id":"services","text":"All online","fresh":true}],
         "rows":[{"id":"odd","rank":"broken","title":"No action"},\(row),"?"]}
        """)
        #expect(list.rows.map(\.id) == ["down:api"] && list.facts.map(\.id) == ["services"] && list.count == 3)
        // An answer that is no list at all is still a failure, and not "All fine".
        #expect(throws: DecodingError.self) { try APIClient.decode(NeedsList.self, from: #"{"state":"needs","count":1,"facts":[],"rows":{}}"#) }
    }

    /// What an extension put into the list leads to its page (ADR 0129).
    @Test func ofAnExtension() throws {
        let id = UUID()
        func leads(_ action: String) throws -> Place? { try APIClient.decode(NeedsList.Need.Action.self, from: action).leads }
        let own = #""label":"Open","url":"/settings/extensions","extensionId":"\#(id.uuidString.lowercased())""#
        #expect(try leads(#"{\#(own),"place":"extension","page":"error.e1"}"#) == Place(extensionID: id, page: "error.e1"))
        #expect(try leads(#"{\#(own),"place":"extension"}"#) == Place(extensionID: id, page: nil))
        #expect(try leads(#"{"label":"Set Up","url":"/settings/backups","place":"settings"}"#)?.pane == .backups)
    }

    /// Settings marks the panes where an update waits; what else an extension says is no update.
    @Test func updates() throws {
        func updates(_ ids: String...) throws -> Set<SettingsPane> {
            let rows = ids.map { #"{"id":"\#($0)","rank":"idea","title":"x","snoozable":true,"action":{"label":"Open","url":"/settings/extensions"}}"# }
            return try APIClient.decode(NeedsList.self, from: #"{"state":"fine","count":0,"facts":[],"rows":[\#(rows.joined(separator: ","))]}"#).updates
        }
        #expect(try updates("extension:1:line", "extension-silent:1:2", "no-channel").isEmpty)
        #expect(try updates("extension-update:1@0.1.1") == [.extensions])
        #expect(try updates("update:v1.0.0", "extension-update:1@0.1.1") == [.updates, .extensions])
        #expect(try updates("upgrade-failed:v1.0.0") == [.updates])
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
        #expect(now.lost.map(\.id) == ["tables:1", "tables:2"])
    }
}
