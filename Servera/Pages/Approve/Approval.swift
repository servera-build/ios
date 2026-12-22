import Foundation

/// What an agent or a script wants to do and waits for a person's yes to (ADR 0108 in
/// servera-build/servera; GET /approvals/{id}).
struct Approval: Decodable, Sendable, Identifiable, Equatable {
    enum State: String, Decodable, Sendable { case waiting, allowed, refused, expired }

    let id: UUID
    var state: State
    /// What the agent says it is called; the token's name is certain.
    let asker: String
    let token: String
    /// What it wants, as it reads after "wants to".
    let what: String
    var facts: [String]
    /// A yes is for this long instead of for once.
    var forMinutes: Int?
    var canAnswer: Bool
    var canTakeBack: Bool
    /// What was allowed has begun.
    var used: Bool
    let createdAt: Date
    var expiresAt: Date
    var decidedAt: Date?
    var decidedBy: String?
    var decidedOn: String?
}

extension APIClient {
    func approval(_ id: UUID) async throws -> Approval { try await get("/approvals/\(id.uuidString.lowercased())") }

    /// Those that wait for a person, the oldest first.
    func approvals() async throws -> [Approval] { try await get("/approvals") }

    /// A no also takes back a yes that was not used.
    func answer(_ id: UUID, allow: Bool) async throws -> Approval {
        try await call("POST", "/approvals/\(id.uuidString.lowercased())/\(allow ? "allow" : "refuse")")
    }
}

/// The page's words (web/src/features/approve/words.ts).
extension Approval {
    var title: String {
        switch state {
        case .waiting: "\(asker) wants to \(what)"
        case .allowed: "Allowed"
        case .refused: "Not Allowed"
        case .expired: "Nobody Answered"
        }
    }

    /// The yes says how much it is for.
    var allowLabel: String { forHours ? "Allow for an Hour" : "Allow Once" }
    private var forHours: Bool { (forMinutes ?? 0) > 0 }

    /// What the owner of the device is asked for a yes.
    var reason: String { "Allow \(asker) to \(what)" }

    /// Under the buttons, a line each: who may not answer, which token asks, and until when.
    func askedLines(_ now: Date = .now) -> [String] {
        (canAnswer ? [] : ["Your role here cannot answer this"])
            + ["Token “\(token)” · \(Format.ago(createdAt, now: now))", "Without an answer it is refused at \(Self.clock(expiresAt))"]
    }

    /// What an answer means; `here` when it was given on this page a moment ago.
    func outcome(here: Bool, _ now: Date = .now) -> String {
        let wanted = "\(asker) wanted to \(what)."
        if state == .expired { return "\(wanted) It was refused, and nothing was changed." }
        let on = decidedOn.flatMap { $0.isEmpty ? nil : " on \($0)" } ?? ""
        let who = here ? nil : "\(wanted) \(decidedBy.flatMap { $0.isEmpty ? nil : $0 } ?? "Someone") answered\(on), \(Format.ago(decidedAt, now: now))."
        return [who, follows(now)].compactMap(\.self).joined(separator: " ")
    }

    /// What stands since the answer, and until when.
    private func follows(_ now: Date) -> String? {
        let until = expiresAt > now ? Self.clock(expiresAt) : nil
        if state == .refused { return until.map { "The same is refused until \($0)." } }
        if used { return "It went ahead." }
        guard let until else { return forHours ? "The hour is over." : "It was not done in time." }
        return forHours ? "\(asker) can work in this database until \(until)." : "\(asker) can do this once, until \(until)."
    }

    private static func clock(_ date: Date) -> String { Format.time(date, seconds: false) }
}
