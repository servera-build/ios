import Foundation
import Testing
@testable import Servera

@MainActor
struct LiveChangesTests {
    /// The end of a cron job's deployment is not told: its page said "Deploying" until the slow poll, a minute later.
    @Test func looksAgainAtWorkWhoseEndIsNotTold() async {
        let live = LiveChanges(installation: Installation(id: UUID(), server: URL(string: "http://127.0.0.1:1")!, deviceID: UUID(), userName: "", userEmail: "", version: ""))
        live.opened()
        let ends = await withTaskGroup(of: String.self) { group in
            group.addTask { await LiveChanges.wait(live, seconds: 0.05, busy: true); return "busy" }
            group.addTask { try? await Task.sleep(for: .seconds(10)); return "late" }
            defer { group.cancelAll() }
            return await group.next()
        }
        #expect(ends == "busy")
        // What is quiet waits for a change.
        let quiet = await withTaskGroup(of: String.self) { group in
            group.addTask { await LiveChanges.wait(live, seconds: 0.05); return "quiet" }
            group.addTask { try? await Task.sleep(for: .seconds(1)); return "still waiting" }
            defer { group.cancelAll() }
            return await group.next()
        }
        #expect(quiet == "still waiting")
    }
}
