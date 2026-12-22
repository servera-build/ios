import Foundation
import Testing
@testable import Servera

/// A restore is asked for once and followed to its end: the cases of the dashboard's restoring.test.ts, and
/// an installation from before it answered at once.
@MainActor
struct RestoringTests {
    private typealias Restore = RecoveryState.Restore
    private static let before = Date(timeIntervalSince1970: 1_790_000_000), began = before.addingTimeInterval(7200)
    private static let mine = Restore(kind: "backup", startedAt: began)
    private static let done = Restore(kind: "backup", startedAt: began, finishedAt: began.addingTimeInterval(300))
    private static let old = Restore(kind: "backup", startedAt: before, finishedAt: before.addingTimeInterval(300))
    private static let cut = URLError(.networkConnectionLost)

    /// Gives these answers in turn, and the last one from then on.
    private final class Says {
        private let all: [Result<Restore?, any Error>]
        private(set) var asked = 0
        init(_ all: Result<Restore?, any Error>...) { self.all = all }
        func next() throws -> Restore? {
            asked += 1
            return try all[min(asked, all.count) - 1].get()
        }
    }

    /// How it ended: the restore, or what went wrong.
    private func ends(_ begin: Says, _ last: Says, tells: Bool = false) async -> (Restore?, String?) {
        do { return (try await Restoring.follow(begin: { try begin.next() }, last: { try last.next() }, before: Self.before, tells: tells, pause: { _ in }), nil) } catch {
            return (nil, error is Restoring.Unsure ? "unsure" : (error as? URLError)?.code == Self.cut.code ? "cut" : (error as? APIError)?.message)
        }
    }

    @Test func isAskedForOnceAndFollowedWhileServeraIsAway() async {
        let begin = Says(.success(nil))
        let end = await ends(begin, Says(.success(Self.mine), .failure(Self.cut), .failure(APIError(status: 502, message: nil)), .success(Self.mine), .success(Self.done)))
        #expect(end.0 == Self.done && begin.asked == 1)
    }

    @Test func isFollowedWhenOnlyItsAnswerWasCutOff() async {
        let begin = Says(.failure(Self.cut))
        // While the server starts again, nothing at its address answers.
        let end = await ends(begin, Says(.failure(Self.cut), .failure(URLError(.cannotConnectToHost)), .success(Self.mine), .success(Self.done)))
        #expect(end.0 == Self.done && begin.asked == 1)
    }

    @Test func saysThatItNeverBeganWasRefusedOrFailed() async {
        #expect(await ends(Says(.failure(Self.cut)), Says(.success(Self.old))).1 == "cut")
        let silent = Says(.failure(Self.cut))
        #expect(await ends(Says(.failure(Self.cut)), silent).1 == "cut" && silent.asked == 40)
        let last = Says(.success(Self.mine))
        #expect(await ends(Says(.failure(APIError(status: 409, message: "not now"))), last).1 == "not now" && last.asked == 0)
        var damaged = Self.done
        damaged.error = "damaged"
        #expect(await ends(Says(.success(nil)), Says(.success(Self.mine), .success(damaged))).1 == "damaged")
    }

    @Test func saysThatARestartBrokeItOff() async {
        #expect(await ends(Says(.success(nil)), Says(.success(Self.mine), .success(nil))).1?.hasPrefix("Servera restarted") == true)
    }

    @Test func takesTheWordOfAnOlderInstallation() async {
        let last = Says(.success(nil))
        #expect(await ends(Says(.success(Self.done)), last).0 == Self.done && last.asked == 0)
        // It cannot say whether one runs whose answer was cut off.
        #expect(await ends(Says(.failure(Self.cut)), Says(.success(nil))).1 == "unsure")
        // A newer one that knows of none, after a restart as well, never began it.
        #expect(await ends(Says(.failure(Self.cut)), Says(.success(nil)), tells: true).1 == "cut")
        #expect(await ends(Says(.failure(Self.cut)), Says(.failure(APIError(status: 404, message: nil)))).1 == "unsure")
    }
}
