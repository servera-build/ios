import Foundation
import UserNotifications

/// The notifications that ask for a yes: what one says where this device makes it itself, and that it
/// is taken away once nobody waits for the answer.
enum ApprovalNotices {
    /// The place a question's link leads to.
    static func address(_ id: UUID) -> String { "/approve/\(id.uuidString.lowercased())" }

    /// The words the installation sends to a phone (approvals.go, pushQuestion).
    static func words(_ question: Approval) -> (title: String, body: String) {
        let facts = question.facts + ((question.forMinutes ?? 0) > 0 ? ["A yes is for an hour"] : [])
        return ("\(question.asker) asks for your yes", ["\(question.what.prefix(1).uppercased())\(question.what.dropFirst())", facts.joined(separator: " · ")].filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    /// Of those that wait, the one to tell of: the oldest, while none that was told waits still.
    static func due(_ waiting: [Approval], told: Set<UUID>) -> Approval? {
        waiting.contains { told.contains($0.id) } ? nil : waiting.min { $0.createdAt < $1.createdAt }
    }

    /// The questions in the list of what needs someone.
    static func waiting(in list: NeedsList?) -> Set<UUID> {
        Set((list?.rows ?? []).compactMap { $0.id.hasPrefix("approval:") ? UUID(uuidString: String($0.id.dropFirst(9))) : nil })
    }

    static func clear(_ id: UUID) { remove { question, _ in question == id } }

    /// Leaves only those of an installation that wait. Its list may be from before a question that was
    /// sent a moment ago, so each that is not on it is asked for by itself.
    static func keep(_ waiting: Set<UUID>, of installation: UUID, _ client: APIClient) {
        remove { question, from in
            guard from == installation, !waiting.contains(question) else { return false }
            do { return try await client.approval(question).state != .waiting } catch { return (error as? APIError)?.status == 404 }
        }
    }

    /// The question a notification's link leads to.
    static func question(_ link: String) -> (id: UUID, installation: UUID)? {
        guard let to = URL(string: link).flatMap(Destination.init), let id = to.address.flatMap(URL.init(string:)).flatMap(Place.init(address:))?.question else { return nil }
        return (id, to.installationID)
    }

    private static func remove(_ over: @escaping @Sendable (_ question: UUID, _ installation: UUID) async -> Bool) {
        Task {
            let center = UNUserNotificationCenter.current()
            for note in await center.deliveredNotifications() {
                guard let asks = (note.request.content.userInfo["link"] as? String).flatMap(question), await over(asks.id, asks.installation) else { continue }
                center.removeDeliveredNotifications(withIdentifiers: [note.request.identifier])
            }
        }
    }
}
