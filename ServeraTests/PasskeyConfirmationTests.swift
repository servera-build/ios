import AuthenticationServices
import Foundation
import Testing
@testable import Servera

/// Confirming with a passkey (ADR 0130 in the main repository): the exchange with the installation, and which
/// question is asked.
@MainActor
@Suite(.serialized)
struct PasskeyConfirmationTests {
    /// Plays the installation: what it is asked, and what it says.
    private final class Installed: URLProtocol {
        nonisolated(unsafe) static var page = #"{"url":"https://passkey.test/confirm#one","expiresAt":"2026-12-25T10:05:00Z"}"#
        nonisolated(unsafe) static var begins = 200
        nonisolated(unsafe) static var asked: [(path: String, body: [String: String])] = []
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "passkey.test" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let path = request.url!.path().replacing("/api/v1", with: "")
            let sent = request.httpBody ?? request.httpBodyStream.map { stream in
                stream.open()
                defer { stream.close() }
                var some = [UInt8](repeating: 0, count: 4096)
                return Data(some[..<max(0, stream.read(&some, maxLength: some.count))])
            } ?? Data()
            Self.asked.append((path, (try? JSONDecoder().decode([String: String].self, from: sent)) ?? [:]))
            let begins = path == "/me/confirm/browser"
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: begins ? Self.begins : 200, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data((begins ? Self.page : #"{"until":"2026-12-25T10:10:00Z"}"#).utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private let client = APIClient(server: URL(string: "https://passkey.test")!, token: "t")

    private func installed(begins: Int = 200, _ test: () async throws -> Void) async rethrows {
        URLProtocol.registerClass(Installed.self)
        defer { URLProtocol.unregisterClass(Installed.self) }
        (Installed.begins, Installed.asked) = (begins, [])
        try await test()
    }

    private func user(_ more: String = "") throws -> Session.User {
        try JSONDecoder().decode(Session.User.self, from: Data(#"{"id":"\#(UUID())","email":"a@b.c","name":"A"\#(more)}"#.utf8))
    }

    // MARK: PKCE

    /// The example of RFC 7636, appendix B.
    @Test func challenge() {
        #expect(PasskeyConfirmation(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk").challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func eachVerifierIsItsOwn() {
        let made = (0..<50).map { _ in PasskeyConfirmation() }
        #expect(Set(made.map(\.verifier)).count == 50)
        #expect(made.allSatisfy { $0.verifier.count == 43 && $0.challenge.count == 43 && ($0.verifier + $0.challenge).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) } })
    }

    // MARK: The link back

    @Test(arguments: [("servera://confirmed?code=abc", "abc"), ("servera://confirmed?x=1&code=a-_b", "a-_b"), ("servera://confirmed?code=", nil),
                      ("servera://confirmed", nil), ("SERVERA://Confirmed?code=abc", "abc"), ("servera://pair?code=abc", nil), ("https://confirmed?code=abc", nil), ("other://confirmed?code=abc", nil)])
    func link(_ address: String, _ code: String?) throws {
        #expect(PasskeyConfirmation.code(in: try #require(URL(string: address))) == code)
    }

    /// One that comes from another app or a page opens nothing and connects nothing.
    @Test func aStrayLinkIsNothing() throws {
        let link = try #require(URL(string: "servera://confirmed?code=abc"))
        #expect(PasskeyConfirmation.isAnswer(link) && PairingLink(link) == nil && Destination(link) == nil)
    }

    // MARK: Where the sheet can ask

    @Test(arguments: [("https://servera.example.com/confirm#x", "https://servera.example.com", true),
                      ("https://servera.example.com:8443/confirm#x", "https://servera.example.com:8443", true),
                      ("https://new.example.com/confirm#x", "https://servera.example.com", true),
                      ("http://localhost:4080/confirm#x", "http://127.0.0.1:4080", true),
                      ("http://acme.localhost:4081/confirm#x", "http://127.0.0.1:4080", true),
                      ("http://servera.localhost/confirm#x", "http://servera.localhost", true),
                      // Localhost is another computer there.
                      ("http://localhost:4080/confirm#x", "http://192.168.1.20:4080", false),
                      ("http://acme.localhost:4081/confirm#x", "https://servera.example.com", false),
                      ("http://localhost:4080/confirm#x", "http://127.example.com", false),
                      // No browser has passkeys there.
                      ("http://192.168.1.20:4080/confirm#x", "http://192.168.1.20:4080", false),
                      ("servera://pair?url=x", "https://servera.example.com", false), ("file:///etc/passwd", "http://127.0.0.1", false)])
    func opens(_ page: String, _ server: String, _ can: Bool) throws {
        #expect(PasskeyConfirmation.opens(try #require(URL(string: page)), from: try #require(URL(string: server))) == can)
    }

    // MARK: The exchange

    @Test func confirms() async throws {
        try await installed {
            var opened: URL?
            try await client.confirm { opened = $0; return URL(string: "servera://confirmed?code=once")! }
            #expect(opened?.absoluteString == "https://passkey.test/confirm#one")
            #expect(Installed.asked.map(\.path) == ["/me/confirm/browser", "/me/confirm"])
            let end = try #require(Installed.asked.last?.body)
            #expect(end["browserCode"] == "once" && end["password"] == nil)
            #expect(Installed.asked.first?.body == ["challenge": PasskeyConfirmation(verifier: try #require(end["verifier"])).challenge])
        }
    }

    /// Closing the sheet is no error, and confirms nothing.
    @Test func closingTheSheet() async throws {
        await installed {
            await #expect(throws: CancellationError.self) { try await client.confirm { _ in throw ASWebAuthenticationSessionError(.canceledLogin) } }
            #expect(Installed.asked.map(\.path) == ["/me/confirm/browser"])
        }
    }

    /// Whoever left the question confirms nothing, though the page went well.
    @Test func leavingTheQuestion() async throws {
        await installed {
            let task = Task { try await client.confirm { _ in withUnsafeCurrentTask { $0?.cancel() }; return URL(string: "servera://confirmed?code=once")! } }
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(Installed.asked.map(\.path) == ["/me/confirm/browser"])
        }
    }

    /// Then the password is asked for: the passkey is gone, the sheet does not open, or it brings something else.
    @Test func whereThePasswordStays() async throws {
        await installed(begins: 409) {
            await #expect(throws: PasskeyConfirmation.Unusable.self) { try await client.confirm { _ in Issue.record("it opened"); return URL(string: "servera://confirmed?code=once")! } }
        }
        await installed {
            await #expect(throws: PasskeyConfirmation.Unusable.self) { try await client.confirm { _ in throw ASWebAuthenticationSessionError(.presentationContextInvalid) } }
            await #expect(throws: PasskeyConfirmation.Unusable.self) { try await client.confirm { _ in URL(string: "servera://pair?code=once")! } }
            #expect(!Installed.asked.map(\.path).contains("/me/confirm"))
        }
    }

    // MARK: Which question

    @Test func way() throws {
        typealias Way = IdentityQuestion.Way
        #expect(Way(try user(#","confirmsWithPasskey":true"#), known: nil) == .passkey)
        // The form that has the password changes a way into the account.
        #expect(Way(try user(#","confirmsWithPasskey":true"#), known: "secret") == .password)
        #expect(Way(try user(#","confirmsWithPasskey":false"#), known: nil) == .password)
        // An installation from before, and one that has not answered yet.
        #expect(Way(try user(), known: nil) == .password && Way(nil, known: nil) == .password)
    }

    // MARK: Going on

    private var refused: APIError { APIError(status: 403, message: "confirm it is you", code: "confirm_identity") }

    private func proof() -> Proof {
        Proof(Session(installation: Installation(id: UUID(), server: client.server, deviceID: UUID(), userName: "", userEmail: "", version: "")))
    }

    /// Answers the question once it is asked.
    private func answer(_ proof: Proof, _ error: Error?) -> Task<Void, Never> {
        Task {
            while proof.ask == nil { await Task.yield() }
            proof.close(error)
        }
    }

    @Test(.timeLimit(.minutes(1))) func goesOnOnceConfirmed() async throws {
        let proof = proof()
        var times = 0
        let answering = answer(proof, nil)
        let made = try await proof.run { () async throws -> String in
            times += 1
            if times == 1 { throw refused }
            return "done"
        }
        await answering.value
        #expect(made == "done" && times == 2 && proof.ask == nil)
        // Within the ten minutes the installation does not ask, and neither does this.
        _ = try await proof.run { times += 1 }
        #expect(times == 3)
    }

    @Test(.timeLimit(.minutes(1))) func leavingIt() async throws {
        let proof = proof()
        var times = 0
        let answering = answer(proof, CancellationError())
        await #expect(throws: CancellationError.self) { try await proof.run { times += 1; throw refused } }
        await answering.value
        #expect(times == 1 && proof.ask == nil)
    }

    /// Two that ask at once are answered at once, and each goes on once.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false]) func oneAnswerForTwo(_ confirmed: Bool) async throws {
        let proof = proof()
        var times = [0, 0]
        func work(_ n: Int) -> Task<Bool, Never> {
            Task {
                do { try await proof.run { times[n] += 1; if times[n] == 1 { throw refused } } } catch { return false }
                return true
            }
        }
        let first = work(0)
        while proof.ask == nil { await Task.yield() }
        let asked = proof.ask?.id, second = work(1)
        while times[1] == 0 { await Task.yield() }
        for _ in 0..<20 { await Task.yield() }
        #expect(proof.ask?.id == asked)
        proof.close(confirmed ? nil : CancellationError())
        let went = (await first.value, await second.value)
        #expect(went == (confirmed, confirmed))
        #expect(times == (confirmed ? [2, 2] : [1, 1]) && proof.ask == nil)
    }

    /// A question that was left, and whose answer comes after all, does not answer the next one.
    @Test(.timeLimit(.minutes(1))) func aLateAnswer() async throws {
        let proof = proof()
        func ask() async throws -> (Proof.Ask, Task<Bool, Never>) {
            var times = 0
            let work = Task {
                do { try await proof.run { times += 1; if times == 1 { throw refused } } } catch { return false }
                return true
            }
            while proof.ask == nil { await Task.yield() }
            return (try #require(proof.ask), work)
        }
        let (left, first) = try await ask()
        proof.close()
        #expect(await first.value == false)
        let (open, second) = try await ask()
        proof.close(nil, left)
        #expect(proof.ask?.id == open.id)
        proof.close(nil, open)
        #expect(await second.value)
        proof.close(CancellationError(), open)
    }

    /// Anything else that is refused asks nothing.
    @Test func otherRefusals() async throws {
        let proof = proof(), wrong = APIError(status: 422, message: "the password is not right")
        await #expect(throws: wrong) { try await proof.run { throw wrong } }
        #expect(proof.ask == nil)
    }
}
