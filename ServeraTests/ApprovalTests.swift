import Foundation
import Testing
@testable import Servera

/// What an agent asks, in the cases of the dashboard's own test (web/src/features/approve/words.test.ts).
struct ApprovalTests {
    static let now = ISO8601DateFormatter().date(from: "2026-12-22T09:00:00Z")!
    static func at(_ minutes: Double) -> Date { now + minutes * 60 }
    static func clock(_ minutes: Double) -> String { Format.time(at(minutes), seconds: false) }

    static func asked(_ change: (inout Approval) -> Void = { _ in }) -> Approval {
        var a = Approval(id: UUID(), state: .waiting, asker: "Claude Code", token: "CLI on laptop", what: "delete postgres in shop / production", facts: [],
                         canAnswer: true, canTakeBack: false, used: false, createdAt: at(-2), expiresAt: at(8))
        change(&a)
        return a
    }

    static func allowed(_ change: (inout Approval) -> Void = { _ in }) -> Approval {
        asked { $0.state = .allowed; $0.decidedBy = "Ada"; $0.decidedAt = at(-1); $0.expiresAt = at(9); change(&$0) }
    }

    @Test func question() {
        #expect(Self.asked().title == "Claude Code wants to delete postgres in shop / production")
        #expect(Self.asked().askedLines(Self.now) == ["Token “CLI on laptop” · 2 min ago", "Without an answer it is refused at \(Self.clock(8))"])
        #expect(Self.asked { $0.canAnswer = false }.askedLines(Self.now).first == "Your role here cannot answer this")
        #expect(Self.asked().allowLabel == "Allow Once")
        #expect(Self.asked { $0.forMinutes = 60 }.allowLabel == "Allow for an Hour")
        #expect(Self.asked { $0.forMinutes = 0 }.allowLabel == "Allow Once")
    }

    @Test func answeredHere() {
        func says(_ change: (inout Approval) -> Void = { _ in }) -> String { Self.allowed(change).outcome(here: true, Self.now) }
        #expect(says() == "Claude Code can do this once, until \(Self.clock(9)).")
        #expect(says { $0.used = true } == "It went ahead.")
        #expect(says { $0.forMinutes = 60; $0.expiresAt = Self.at(60) } == "Claude Code can work in this database until \(Self.clock(60)).")
        #expect(says { $0.state = .refused } == "The same is refused until \(Self.clock(9)).")
        #expect(says { $0.state = .refused; $0.expiresAt = Self.at(-1) } == "")
    }

    @Test func answeredElsewhere() {
        let said = "Claude Code wanted to delete postgres in shop / production. Ada answered on Ada’s iPhone, 1 min ago."
        func says(_ change: (inout Approval) -> Void = { _ in }) -> String {
            Self.allowed { $0.decidedOn = "Ada’s iPhone"; $0.expiresAt = Self.at(-0.5); change(&$0) }.outcome(here: false, Self.now)
        }
        #expect(says { $0.state = .refused } == said)
        #expect(says() == "\(said) It was not done in time.")
        #expect(says { $0.forMinutes = 60 } == "\(said) The hour is over.")
        #expect(says { $0.decidedBy = nil; $0.decidedOn = ""; $0.state = .refused } == "Claude Code wanted to delete postgres in shop / production. Someone answered, 1 min ago.")
        #expect(says { $0.decidedAt = nil; $0.decidedOn = nil; $0.state = .refused } == "Claude Code wanted to delete postgres in shop / production. Ada answered.")
    }

    @Test func nobodyAnswered() {
        let a = Self.asked { $0.state = .expired; $0.canAnswer = false }
        #expect(a.title == "Nobody Answered")
        #expect(a.outcome(here: false, Self.now) == "Claude Code wanted to delete postgres in shop / production. It was refused, and nothing was changed.")
    }

    /// What an installation leaves out takes a line or a button away, not the question.
    @Test func fieldsMissing() throws {
        let id = UUID()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let a = try decoder.decode(Approval.self, from: Data(#"{"id":"\#(id)","state":"waiting","asker":"Claude Code","what":"delete postgres","createdAt":"2026-12-22T08:58:00Z","expiresAt":"2026-12-22T09:08:00Z"}"#.utf8))
        #expect(a.id == id)
        #expect(!a.canAnswer && !a.canTakeBack && !a.used && a.facts.isEmpty)
        #expect(a.askedLines(Self.now) == ["Your role here cannot answer this", "2 min ago", "Without an answer it is refused at \(Self.clock(8))"])
    }

    @Test func trouble() {
        #expect(Approval.trouble(URLError(.cannotConnectToHost)) == "Cannot reach Servera. Try again in a moment.")
        #expect(Approval.trouble(APIError(status: 503, message: "the database does not answer")) == "Cannot reach Servera. Try again in a moment.")
        #expect(Approval.trouble(URLError(.notConnectedToInternet)) == "This device is offline.")
        #expect(Approval.trouble(APIError(status: 409, message: "this was answered already")) == "This was answered already.")
    }

    @Test func place() throws {
        let id = UUID(), url = try #require(URL(string: "https://servera.example.com/approve/\(id.uuidString.lowercased())"))
        #expect(Place(address: url)?.question == id)
        #expect(try Place(address: #require(URL(string: "https://servera.example.com/approve"))) == nil)
    }

    /// A question opens over the place one is at, and leaves it as it was.
    @MainActor @Test func overWhatIsOpen() throws {
        let project = UUID(), id = UUID()
        let route = Route(Place(project: project))
        route.follow(try #require(URL(string: ApprovalNotices.address(id)).flatMap(Place.init(address:))))
        #expect(route.place.question == id)
        #expect(route.place.project == project)
        route.farther()
        #expect(route.place == Place(project: project))
        route.follow(Place(home: .servers))
        #expect(route.place == Place(home: .servers))
    }

    /// A Mac's window that was opened for a question closes on the way back from it, and not on any other.
    @MainActor @Test func windowOfItsOwn() {
        let route = Route(Place(page: .question(UUID())))
        route.farther()
        #expect(route.place == Place())
        route.show(.question(UUID()))
        route.open(settings: .agents)
        #expect(route.place.question == nil && route.place != Place())
    }

    /// The notification that asks: its words as they came, and a tap that opens the question.
    @Test func notification() throws {
        let installation = UUID(), id = UUID(), body = "Delete postgres in shop / production\n2.1 GB, 41 tables · 3 services use it"
        let payload = try JSONDecoder().decode(PushPayload.self, from: JSONSerialization.data(withJSONObject: [
            "v": 1, "type": "approval.waiting", "severity": "critical", "title": "Claude Code asks for your yes", "body": body, "installation": installation.uuidString,
            "project": UUID().uuidString, "service": UUID().uuidString, "approval": id.uuidString.lowercased(),
        ]))
        let words = PushWords(type: payload.type, title: payload.title, body: payload.body)
        #expect(words.title == "Claude Code asks for your yes")
        #expect(words.body == body)
        let link = try #require(ApprovalNotices.question(payload.link))
        #expect(link.id == id)
        #expect(link.installation == installation)
    }

    /// The Mac's own, where the installation sends it none: the same words, one at a time.
    @Test func own() {
        let first = Self.asked { $0.facts = ["2.1 GB, 41 tables", "3 services use it"]; $0.forMinutes = 60 }
        let words = ApprovalNotices.words(first)
        #expect(words.title == "Claude Code asks for your yes")
        #expect(words.body == "Delete postgres in shop / production\n2.1 GB, 41 tables · 3 services use it · A yes is for an hour")
        #expect(ApprovalNotices.words(Self.asked()).body == "Delete postgres in shop / production")
        #expect(ApprovalNotices.due([first], told: [])?.id == first.id)
        #expect(ApprovalNotices.due([first, Self.asked()], told: [first.id]) == nil)
        #expect(ApprovalNotices.due([], told: []) == nil)
    }

    /// An installation from before it takes the notifications without the word it does not know.
    @Test func before() {
        #expect(PushRegistry.isFromBefore(APIError(status: 400, message: #"invalid request body: json: unknown field "answers""#)))
        #expect(!PushRegistry.isFromBefore(APIError(status: 400, message: "the grant is not valid")))
        #expect(!PushRegistry.isFromBefore(APIError(status: 502, message: nil)))
    }
}
