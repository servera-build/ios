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
}
