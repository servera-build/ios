import Foundation
import Testing
@testable import Servera

/// Removing Servera from this Mac takes away what it made at Cloudflare first, or says that it could not.
@MainActor
struct UnpublishingTests {
    /// Answers one state after another, the last again and again, and keeps what was done.
    private final class Server {
        var states: [Result<Publishing, any Error>]
        var done: [String] = []
        var time = Date.now
        /// How long each look takes.
        var slow = 0.0
        init(_ states: [Result<Publishing, any Error>]) { self.states = states }

        func next() throws -> Publishing {
            time += slow
            return try (states.count > 1 ? states.removeFirst() : states[0]).get()
        }
    }

    private struct Away: LocalizedError { var errorDescription: String? { "No answer" } }

    private func state(canStop: Bool = false, closing: Bool? = false, problem: String? = nil, connected: Bool = true, trouble: String? = nil) -> Result<Publishing, any Error> {
        var s = Publishing()
        (s.canStop, s.closing, s.closingProblem, s.connected, s.problem) = (canStop, closing, problem, connected, trouble)
        return .success(s)
    }

    private func run(_ server: Server, known: Bool = true) async throws {
        try await Unpublishing(state: { try server.next() }, stop: { server.done.append("stop") }, wait: {
            server.done.append("wait \(Int($0))")
            server.time += $0
        }, clock: { server.time }).run(known: known)
    }

    @Test func aPrivateOneIsLeftAlone() async throws {
        let server = Server([state()])
        try await run(server)
        #expect(server.done.isEmpty)
    }

    @Test func aPublishedOneIsStoppedAndWaitedFor() async throws {
        let server = Server([state(canStop: true), state(closing: true), state(closing: true), state()])
        try await run(server)
        #expect(server.done == ["stop", "wait 3", "wait 3"])
    }

    @Test func oneThatIsClosingAlreadyIsWaitedFor() async throws {
        let server = Server([state(closing: true), state()])
        try await run(server)
        #expect(server.done == ["wait 3"])
    }

    @Test func aServerThatDoesNotSayWhenItIsDoneGetsAMinute() async throws {
        let server = Server([state(canStop: true, closing: nil), state(closing: nil)])
        try await run(server)
        #expect(server.done == ["stop", "wait 60"])
        // Stopped a moment ago, it has not said either.
        let again = Server([state(closing: nil)])
        try await run(again)
        #expect(again.done == ["wait 60"])
        let other = Server([state(closing: nil)])
        try await run(other, known: false)
        #expect(other.done.isEmpty)
    }

    @Test func oneThatDoesNotSayItIsAskedWhetherCloudflareAnswers() async {
        let server = Server([state(canStop: true, closing: nil), state(closing: nil, trouble: "Servera cannot reach it")])
        await #expect(throws: StillPublished(why: "Servera cannot reach it")) { try await run(server) }
    }

    @Test func withoutATokenNothingIsStopped() async {
        let server = Server([state(canStop: true, connected: false)])
        await #expect(throws: StillPublished.self) { try await run(server) }
        #expect(server.done.isEmpty)
    }

    @Test func whatWasLeftThereIsSaid() async {
        await #expect(throws: StillPublished(why: "Left")) { try await run(Server([state(problem: "Left")]), known: false) }
        await #expect(throws: StillPublished(why: "Left")) { try await run(Server([state(closing: true), state(problem: "Left")])) }
    }

    @Test func slowLooksDoNotMakeTheWaitLonger() async {
        let server = Server([state(canStop: true), state(closing: true)])
        server.slow = 20
        await #expect(throws: StillPublished.self) { try await run(server) }
        #expect(server.done.count < 8)
    }

    @Test func whatCloudflareRefusesIsSaid() async {
        let server = Server([state(canStop: true), state(closing: true, problem: "The token was revoked")])
        await #expect(throws: StillPublished(why: "The token was revoked")) { try await run(server) }
        #expect(server.done.count == 41)
    }

    @Test func noAnswerHoldsOnlyWhatWasPublished() async throws {
        await #expect(throws: StillPublished(why: "No answer")) { try await run(Server([.failure(Away())])) }
        try await run(Server([.failure(Away())]), known: false)
        // It was stopped here, and then the way to it closed.
        await #expect(throws: StillPublished(why: "No answer")) { try await run(Server([state(canStop: true), .failure(Away())]), known: false) }
        await #expect(throws: StillPublished(why: "No answer")) { try await run(Server([state(closing: true), .failure(Away())]), known: false) }
    }

    /// Cancel, pressed while Cloudflare is waited for: nothing is deleted after it, however the wait ended.
    @Test func whatIsGivenUpGoesNoFurther() async throws {
        for ending in [Result<Void, any Error>.success(()), .failure(Away()), .failure(StillPublished(why: "No"))] {
            let step = Stoppable()
            var began = false, removed = false
            let removal = Task {
                try await step.run {
                    began = true
                    try? await Task.sleep(for: .seconds(30))
                    try ending.get()
                }
                removed = true
            }
            while !began { await Task.yield() }
            step.stop()
            await #expect(throws: CancellationError.self) { try await removal.value }
            #expect(!removed)
        }
        // Left alone, it goes on, and says what went wrong.
        try await Stoppable().run {}
        await #expect(throws: StillPublished(why: "No")) { try await Stoppable().run { throw StillPublished(why: "No") } }
    }

    @Test func whatIsOpenIsKnownAfterSigningOut() {
        defer { Installation.forgetOpen() }
        let one = Installation(id: UUID(), server: URL(string: "http://127.0.0.1:4081")!, deviceID: UUID(), userName: "", userEmail: "", version: "",
                               local: .init(publicURL: URL(string: "https://a.servera.run")!, appsPort: 4080))
        Installation.forgetOpen()
        #expect(!Installation.leftOpen)
        one.publishedURL = URL(string: "https://a.servera.run")
        Installation.forgetOpen(except: one.id)
        #expect(Installation.leftOpen)
        one.publishedURL = nil
        #expect(!Installation.leftOpen)
        one.closingSince = .now
        #expect(Installation.leftOpen)
        Installation.forgetOpen()
        #expect(one.closingSince == nil)
    }

    @Test func theServersAnswerIsRead() throws {
        let of = { (text: String) in try JSONDecoder().decode(Publishing.self, from: Data(text.utf8)) }
        let before = try of(#"{"door":"none","canPublish":true,"canStop":false,"panel":"","base":"","connected":false,"zones":[],"addresses":[],"open":false}"#)
        #expect(before.closing == nil)
        let now = try of(#"{"canPublish":true,"canStop":false,"panel":"","base":"","connected":false,"zones":[],"addresses":[],"open":false,"closing":true,"closingProblem":"No"}"#)
        #expect(now.closing == true && now.closingProblem == "No")
    }
}
