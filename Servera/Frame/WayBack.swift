import SwiftUI

/// Whether something deleted can be put back (ADR 0100), and until when.
enum WayBack: Equatable {
    case until(Date), none, unknown

    /// What a question before a delete says of it.
    var words: String {
        switch self {
        case .until(let date): "You can put it back until \(Format.shortDate(date).replacingOccurrences(of: " ", with: "\u{a0}"))."
        case .none: "It cannot be put back."
        case .unknown: "You can put it back later."
        }
    }
}

/// GET /deleted: what was deleted and is still kept.
struct DeletedList: Decodable, Sendable, Equatable {
    struct Item: Decodable, Sendable, Identifiable, Hashable {
        let id: UUID
        /// project, environment, service or volume.
        let kind: String
        let name: String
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
    }
    let keepHours: Int
    let items: [Item]
}

extension InstallationModel {
    func wayBack() async -> WayBack {
        do {
            let list: DeletedList = try await installation.client().get("/deleted")
            return list.keepHours == 0 ? .none : .until(.now.addingTimeInterval(Double(list.keepHours) * 3600))
        } catch let error as APIError where error.status == 404 {
            // An installation from before it kept what was deleted.
            return .none
        } catch {
            return .unknown
        }
    }

    /// Says that something is gone, with the way back beside it.
    func sayDeleted(_ id: UUID, name: String, keeps: Bool = true, toasts: Toasts) {
        guard keeps else { toasts.show("\(name) deleted", tone: .neutral); return }
        toasts.show("\(name) deleted", tone: .neutral, action: "Put Back") { [weak self] in
            Task { await self?.putBack(id, name: name, toasts: toasts) }
        }
    }

    func putBack(_ id: UUID, name: String, toasts: Toasts) async {
        struct Answer: Decodable, Sendable { let notes: [String]? }
        do {
            let answer: Answer = try await installation.client().call("POST", "/deleted/\(id.uuidString)/restore")
            let notes = answer.notes ?? []
            toasts.show(notes.isEmpty ? "\(name) is back" : (["\(name) is back."] + notes).joined(separator: " "))
            async let projects: Void = load()
            async let deleted: Void = loadDeleted()
            _ = await (projects, deleted)
        } catch { toasts.fail(error) }
    }
}
