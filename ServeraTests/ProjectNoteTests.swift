import Foundation
import Testing
@testable import Servera

/// The cases of the dashboard's projectNote.test.ts, and the order projects stand in.
struct ProjectNoteTests {
    private func environment(_ name: String = "production", services: Int = 3, running: Int = 3, failing: Int = 0, deploying: Int = 0, preview: Bool = false) -> String {
        """
        {"id":"\(UUID())","name":"\(name)","services":\(services),"running":\(running),"failing":\(failing),"deploying":\(deploying),"preview":\(preview)}
        """
    }

    private func service(_ name: String, _ status: String = "active", _ state: String = "online") -> String {
        """
        {"id":"\(UUID())","name":"\(name)","kind":"app","template":"","icon":"","sourceType":"image","status":"\(status)","state":{"is":"\(state)"}}
        """
    }

    private func project(_ name: String = "p", _ environments: [String] = [], _ services: [String] = [], favorite: Bool = false, id: UUID = UUID()) throws -> ProjectSummary {
        try JSONDecoder().decode(ProjectSummary.self, from: Data("""
        {"id":"\(id)","name":"\(name)","favorite":\(favorite),"services":0,"running":0,"failing":0,"deploying":0,
         "environments":[\(environments.joined(separator: ","))],"preview":[\(services.joined(separator: ","))]}
        """.utf8))
    }

    private func note(_ environments: [String], _ services: [String]? = nil) throws -> ProjectNote {
        ProjectNote(try project("p", environments, services ?? [service("api"), service("web"), service("db")]))
    }

    @Test func hasNoWordsWhenWellOrNothingWasMeantToRun() throws {
        for (note, word, tone) in [
            (try note([environment()]), "Online", Tone.success),
            (try note([environment(running: 0)]), "Stopped", .neutral),
            (try note([environment(running: 0)], [service("api", "", "none")]), "Not deployed", .neutral),
            (try note([environment(services: 0, running: 0)], []), "Empty", .neutral),
        ] {
            #expect(note.text == nil && note.label == word && note.whole == word && note.tone == tone, "\(note)")
        }
    }

    @Test func takesProductionAsTheOneThatIsDrawn() throws {
        #expect(try note([environment("staging", running: 2, failing: 1), environment()]).text == "Down in staging")
        #expect(try note([environment("staging", running: 1), environment()]).label == "Online")
    }

    @Test func leavesOutWhatIsOnlyInAnotherEnvironment() throws {
        let away = service("worker", "crashed", "down").replacing(#""kind":"app""#, with: #""kind":"app","elsewhere":true"#)
        let one = try project("p", [environment(running: 2, failing: 1)], [service("api", "crashed", "down"), away])
        #expect(one.drawn.map(\.name) == ["api"] && ProjectNote(one).whole == "api is down")
    }

    /// Every card on a small map has its name, or none has.
    @MainActor @Test func namesAllServicesOnACardOrNone() throws {
        func node(_ name: String, _ width: CGFloat) throws -> ProjectMap.Node {
            .init(service: try JSONDecoder().decode(ServicePreview.self, from: Data(service(name).utf8)), box: CGRect(x: 0, y: 0, width: width, height: 24))
        }
        #expect(try ProjectMap.type(of: [node("Redis", 120), node("web", 120)]) == 11)
        #expect(try ProjectMap.type(of: [node("Redis", 60), node("prototype-worker", 60)]) == nil)
        #expect(try ProjectMap.type(of: [node("Redis", 60)]) != nil)
    }

    @Test func saysTroubleInAWord() throws {
        let one = try note([environment(running: 2, failing: 1)], [service("api", "crashed", "down"), service("db")])
        #expect(one.tone == .danger && one.text == "Down" && one.whole == "api is down")
        #expect(try note([environment(running: 1, failing: 2)]).whole == "2 are down")
        let busy = try note([environment(deploying: 1)], [service("cms", "building")])
        #expect(busy.tone == .warning && busy.busy && busy.text == "Deploying" && busy.whole == "cms is deploying")
    }

    @Test func namesAnEnvironmentTheCardDoesNotDraw() throws {
        let note = try note([environment(), environment("staging", running: 2, failing: 1)], [service("api", "crashed", "down")])
        #expect(note.text == "Down in staging" && note.whole == "1 service is down in staging")
    }

    @Test func isNotGreenWhileAPartDoesNotRun() throws {
        let some = try note([environment(running: 2)])
        #expect(some.tone == .neutral && some.text == "2 of 3 online")
        let away = try note([environment(running: 2)], [service("api", "active", "unknown")])
        #expect(away.tone == .neutral && away.text == "Cannot reach" && away.whole == "Cannot reach, 2 of 3 online")
    }

    @Test func doesNotCountAPreview() throws {
        #expect(try note([environment(), environment("pr-12", running: 0, failing: 3, preview: true)]).tone == .success)
    }

    @Test func holdsItsOrder() throws {
        let a = UUID(), b = UUID(), c = UUID()
        let list = [try project("a", id: a), try project("b", id: b), try project("c", favorite: true, id: c)]
        #expect(list.held([b, a]).map(\.name) == ["c", "b", "a"])
        #expect([try project("new"), list[0], list[1]].held([b, a]).map(\.name) == ["b", "a", "new"])
        #expect(list.held([]).first?.name == "c")
    }
}
