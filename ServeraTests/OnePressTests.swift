import Foundation
import Testing
@testable import Servera

/// One press sends one request, however fast it is pressed again.
struct OnePressTests {
    private actor Server {
        private(set) var asked = 0
        func answer(after wait: Duration = .zero, _ status: Int = 200) async throws -> OnePress.Answer {
            asked += 1
            let n = asked
            try await Task.sleep(for: wait)
            if status != 200 { throw APIError(status: status, message: nil) }
            return (Data("\(n)".utf8), nil)
        }
    }

    private static let deploy = [Data("POST".utf8), Data("/deploy".utf8)], stop = [Data("POST".utf8), Data("/stop".utf8)]

    @Test func asksOnceWhileItIsOnItsWay() async throws {
        let server = Server(), presses = OnePress()
        async let one = presses.send(Self.deploy) { try await server.answer(after: .milliseconds(80)) }
        async let two = presses.send(Self.deploy) { try await server.answer(after: .milliseconds(80)) }
        let answers = try await [one.0, two.0]
        #expect(answers[0] == answers[1])
        // The second half of a double click, after a fast answer.
        #expect(try await presses.send(Self.deploy) { try await server.answer() }.0 == answers[0])
        #expect(await server.asked == 1)
    }

    @Test func asksAgainLater() async throws {
        let server = Server(), presses = OnePress()
        _ = try await presses.send(Self.deploy) { try await server.answer() }
        try await Task.sleep(for: .seconds(Motion.doubleClick + 0.05))
        _ = try await presses.send(Self.deploy) { try await server.answer() }
        #expect(await server.asked == 2)
    }

    @Test func asksAgainAfterAnotherChangeAndAfterARefusal() async throws {
        let server = Server(), presses = OnePress()
        for what in [Self.deploy, Self.stop, Self.deploy] { _ = try await presses.send(what) { try await server.answer() } }
        #expect(await server.asked == 3)
        await #expect(throws: APIError.self) { _ = try await presses.send(Self.stop) { try await server.answer(409) } }
        _ = try await presses.send(Self.stop) { try await server.answer() }
        #expect(await server.asked == 5)
    }

    /// What was sent may be a password.
    @Test func keepsNothingOfWhatWasSent() async throws {
        let server = Server(), presses = OnePress()
        _ = try await presses.send(Self.deploy) { try await server.answer() }
        #expect(presses.holds)
        try await Task.sleep(for: .seconds(Motion.doubleClick + 0.3))
        #expect(!presses.holds)
        await #expect(throws: APIError.self) { _ = try await presses.send(Self.stop) { try await server.answer(403) } }
        #expect(!presses.holds)
    }

    @Test func aViewThatGoesTakesNobodyElsesAnswer() async throws {
        let server = Server(), presses = OnePress()
        let first = Task { try await presses.send(Self.deploy) { try await server.answer(after: .milliseconds(120)) } }
        try await Task.sleep(for: .milliseconds(20))
        let second = Task { try await presses.send(Self.deploy) { try await server.answer(after: .milliseconds(120)) } }
        try await Task.sleep(for: .milliseconds(20))
        first.cancel()
        #expect(try await second.value.0 == Data("1".utf8))
        let alone = Task { try await presses.send(Self.stop) { try await server.answer(after: .seconds(5)) } }
        try await Task.sleep(for: .milliseconds(20))
        alone.cancel()
        await #expect(throws: (any Error).self) { _ = try await alone.value }
    }
}
