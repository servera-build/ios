import Foundation
import Testing
@testable import Servera

/// What an installation says stays behind of a Compose file, in the cases of the dashboard's own tests
/// (features/add/views/views.test.ts, features/compose/composeText.test.ts and problem.test.ts).
struct ComposeLeftBehindTests {
    private static let networks = "Networks: every service joins the project’s one private network."

    private func looks(_ service: String = "", _ why: String = "", notes: [String] = []) throws -> Bool {
        let left = service.isEmpty ? [] : [["what": service, "why": why]]
        let plan: [String: Any] = ["services": [["name": "web", "notCarried": left]], "variables": [], "notes": notes]
        return try APIClient.jsonDecoder.decode(AddComposePreview.Plan.self, from: JSONSerialization.data(withJSONObject: plan)).needsALook
    }

    @Test(arguments: ["env_file", "extends: common.yml", "privileged", "network_mode: host", "x-servera.protected"])
    func looksItOverFirst(_ what: String) throws { #expect(try looks(what)) }

    @Test(arguments: ["container_name", "label_file", "healthcheck", "network_mode: bridge", "PGDATA"])
    func importsAtOnce(_ what: String) throws { #expect(try !looks(what)) }

    @Test func aFileAsAWhole() throws {
        #expect(try !looks())
        #expect(try !looks(notes: [Self.networks]))
        #expect(try looks(notes: [Self.networks, "x-servera.extension: this file is an extension's. Install it under Extensions."]))
    }

    @Test func onTheCard() {
        func short(_ what: String) -> String { ComposeService.Note(what: what, why: "").short }
        #expect(ComposeService.Note(what: "x-servera.protected", why: "").isMissed && short("x-servera.protected") == "x-servera.protected stays behind")
        #expect(short("extends: common.yml") == "What it takes from common.yml stays behind")
        #expect(short("the image's entrypoint") == "Check its start command")
    }

    @Test func atItsLine() throws {
        let note = "x-servera.region: this Servera does not know it; a newer one may."
        let plan = try APIClient.jsonDecoder.decode(ComposePlan.self, from: JSONSerialization.data(withJSONObject: ["services": [], "variables": [], "notes": [Self.networks, note]] as [String: Any]))
        let file = "x-servera:\n  name: Shop\n  region: eu\nservices:\n  web:\n    image: nginx\n"
        #expect(ComposeProblem(file).leftOut(plan) == [ComposeRemark(line: 3, text: note)])
    }
}
