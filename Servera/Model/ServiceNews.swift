import Foundation

/// What became of a service between two looks at it, where a person wants to hear of it.
enum ServiceNews: String {
    case live = "is live", failed = "failed", held = "was held back", down = "is down"
}

extension ServicePreview {
    /// A deployment is on its way.
    var moves: Bool { ["waiting", "moving", "queued", "building", "deploying"].contains(status ?? "") }

    /// One whose new version failed or was held back is online all the same, with the version before it.
    func news(since before: ServicePreview) -> ServiceNews? {
        guard !moves, status != before.status else { return nil }
        if before.moves {
            // Cancelled: what is told of it now is an older deployment.
            if let then = before.at, let at, at < then { return nil }
            if state?.lastFailed == true { return state?.lastHeld == true ? .held : .failed }
            if status == "active" { return .live }
        }
        // It served until now, so it was no deployment that failed.
        if status == "crashed" || status == "failed" && before.status == "active" { return .down }
        return status == "failed" ? .failed : nil
    }
}
