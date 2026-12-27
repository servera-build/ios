import Foundation

/// How a project is, the same as on the dashboard (web/src/features/projects/projectNote.ts): nothing
/// when it is well, else what is wrong or under way, in a word. Its card says which service; the
/// environment is named when it is not the one that is drawn there.
struct ProjectNote: Equatable {
    let tone: Tone
    /// How it is, in one word.
    let label: String
    /// What stands beside the dot, only when there is something to say.
    var text: String?
    /// All of it, where there is room: "api is down in staging".
    let whole: String
    var busy = false

    init(_ project: ProjectSummary) {
        // A pull request's preview is listed, never counted for its project.
        let environments = (project.environments ?? []).filter { $0.preview != true }, first = environments.first { $0.name.lowercased() == "production" } ?? environments.first
        let worst = environments.reduce(first) { a, b in a.map { ($0.failing, $0.deploying) < (b.failing, b.deploying) ? b : $0 } }
        let at = worst.flatMap { $0.failing + $0.deploying > 0 ? $0 : nil } ?? first, drawn = at?.id == first?.id
        let services = at?.services ?? project.services, running = at?.running ?? project.running
        let failing = at?.failing ?? project.failing, deploying = at?.deploying ?? project.deploying
        let preview = project.drawn, place = drawn ? "" : " in \(at?.name ?? "")"
        /// "api is down", or how many are, when it is not one that the card shows.
        func which(_ n: Int, _ states: [DeploymentStatus], _ does: String) -> String {
            let hit = drawn ? preview.filter { states.map(\.rawValue).contains($0.status ?? "") } : []
            return (n > 1 ? "\(n) are" : "\(hit.count == 1 ? hit[0].name : "1 service") is") + " \(does)\(place)"
        }
        if services == 0 {
            (tone, label, whole) = (.neutral, "Empty", "Empty")
        } else if failing > 0 {
            (tone, label, text, whole) = (.danger, "Down", "Down\(place)", which(failing, [.failed, .crashed], "down"))
        } else if deploying > 0 {
            (tone, label, text, whole) = (.warning, "Deploying", "Deploying\(place)", which(deploying, [.queued, .building, .deploying, .waiting, .moving], "deploying"))
            busy = true
        } else if running < services {
            let some = "\(running) of \(services) online", away = Words.service("unknown").label
            if preview.contains(where: { $0.state?.is == "unknown" }) {
                (tone, label, text, whole) = (.neutral, away, away, "\(away), \(some)")
            } else if running == 0 {
                let word = Words.service(drawn && preview.allSatisfy { $0.word == Words.service("none") } ? "none" : "stopped").label
                (tone, label, whole) = (.neutral, word, word)
            } else {
                (tone, label, text, whole) = (.neutral, some, some, some)
            }
        } else {
            (tone, label, whole) = (.success, "Online", "Online")
        }
    }
}

extension ServicePreview {
    /// How it is. An installation from before the server said so (1.12) leaves it to its newest deployment.
    var word: Word {
        if let state { return state.word }
        guard let status, !status.isEmpty else { return Words.service("none") }
        switch status {
        case "active": return Words.service("online")
        case "removed": return Words.service("stopped")
        case "failed", "crashed": return Words.service("down")
        default: return Words.deployment(status)
        }
    }
}

extension [ProjectSummary] {
    /// Favorites first, then what was worked on last.
    var byUse: [ProjectSummary] {
        sorted { ($0.favorite == true ? 1 : 0, $0.lastActivity) > ($1.favorite == true ? 1 : 0, $1.lastActivity) }
    }

    /// The order they stood in while someone looks, so that a deployment moves none from under a pointer:
    /// what was not there yet comes last, and a star still moves its project at once.
    func held(_ ids: [UUID]) -> [ProjectSummary] {
        let at = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first }), used = byUse
        return used.enumerated().sorted { a, b in
            func key(_ x: (offset: Int, element: ProjectSummary)) -> (Int, Int, Int) { (x.element.favorite == true ? 0 : 1, at[x.element.id] ?? ids.count, x.offset) }
            return key(a) < key(b)
        }.map(\.element)
    }
}
