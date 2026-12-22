import SwiftUI

/// Whether something deleted can be put back (ADR 0100), and for how many hours.
enum WayBack: Equatable {
    case kept(Int), none, unknown

    /// What a question before a delete says of it.
    var words: String {
        switch self {
        case .kept(let hours): "You can put it back for \(hours == 168 ? "a week" : hours.isMultiple(of: 24) ? Format.plural(hours / 24, "day") : Format.plural(hours, "hour"))."
        case .none: "It cannot be put back."
        case .unknown: "You can put it back later."
        }
    }
}

/// GET /deleted: what was deleted and is still kept.
struct DeletedList: Decodable, Sendable, Equatable {
    struct Mark: Decodable, Sendable, Hashable { let kind, template, icon: String }
    struct Item: Decodable, Sendable, Identifiable, Hashable {
        let id: UUID
        /// project, environment, service or volume.
        let kind: String
        let name: String
        /// Of a service: what its icon is chosen by.
        var mark: Mark?
        let project: String
        let projectId: UUID
        let workspaceId: UUID?
        /// How many services come back with it.
        let services: Int?
        let deletedAt: Date
        let keptUntil: Date
        let deletedBy: String?
        /// Done with one of that person's tokens, by a script or an agent.
        let byToken: Bool?
        /// What its volumes hold.
        let bytes: Int64?

        /// " by Ada", or " with Ada's token" when a script or an agent did it in that person's name.
        var by: String { deletedBy.map { byToken == true ? " with \($0)'s token" : " by \($0)" } ?? "" }

        /// Days until it is gone for good, the one that has begun among them: 7 right after a week began,
        /// whatever this clock says, and 1 on the last.
        func daysLeft(now: Date = .now) -> Int { Int((keptUntil.timeIntervalSince(max(now, deletedAt)) / 86400).rounded(.up)) }

        /// Another one of its kind and name in the same project, with as many days to go.
        func hasTwin(in items: [Item], now: Date = .now) -> Bool {
            items.contains { $0.id != id && $0.kind == kind && $0.name == name && (kind == "project" || $0.projectId == projectId) && $0.daysLeft(now: now) == daysLeft(now: now) }
        }
    }
    let keepHours: Int
    let items: [Item]
}

extension InstallationModel {
    func wayBack() async -> WayBack {
        do {
            let list: DeletedList = try await installation.client().get("/deleted")
            return list.keepHours == 0 ? .none : .kept(list.keepHours)
        } catch let error as APIError where error.status == 404 {
            // An installation from before it kept what was deleted.
            return .none
        } catch {
            return .unknown
        }
    }

    /// Deletes something here. The news of it may be there before the answer, or say that a token did it.
    func deleting(_ id: UUID, _ work: () async throws -> Void) async throws {
        own.insert(id)
        do { try await work() } catch { own.remove(id); throw error }
    }

    /// Says that something is gone, with the way back beside it.
    func sayDeleted(_ id: UUID, name: String, keeps: Bool = true, toasts: Toasts) {
        DataDesk.drop(id)
        guard keeps else { toasts.show("\(name) deleted", tone: .neutral); return }
        toasts.show("\(name) deleted", tone: .neutral, lasts: 20, action: "Put Back") { [weak self] in
            Task { await self?.putBack(id, name: name, toasts: toasts) }
        }
    }

    func putBack(_ id: UUID, name: String, toasts: Toasts) async {
        struct Answer: Decodable, Sendable { let notes: [String]?; let starting: Int? }
        do {
            let answer: Answer = try await installation.client().call("POST", "/deleted/\(id.uuidString)/restore")
            // Deleted once more, by someone else, it is news.
            own.remove(id)
            // What ran starts again, and that takes a while: its page and its card say when it is online.
            let notes = answer.notes ?? [], back = "\(name) is \((answer.starting ?? 0) > 0 ? "coming back" : "back")"
            toasts.show(notes.isEmpty ? back : (["\(back)."] + notes).joined(separator: " "))
            async let projects: Void = load()
            async let deleted: Void = loadDeleted()
            _ = await (projects, deleted)
        } catch { toasts.fail(error) }
    }
}
