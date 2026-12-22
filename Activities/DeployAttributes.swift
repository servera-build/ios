import ActivityKit
import Foundation

/// A deploy started on this phone, as a Live Activity (ADR 0077 in servera-build/servera). The
/// attributes are the phone's own and never leave it; the installation updates only the state,
/// through the relay: the phase and when it began.
struct DeployAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        /// The deployment's status, as the API names it.
        var phase: String
        /// When the phase began, in Unix seconds (a Date would arrive from the relay as seconds
        /// since 2001).
        var since: Double

        var sinceDate: Date { Date(timeIntervalSince1970: since) }
    }

    let installationID: UUID
    let projectID: UUID
    let environmentID: UUID
    let serviceID: UUID
    let deploymentID: UUID
    let service: String
    let installation: String
    /// When the deploy began, by the installation's clock and by this phone's: the first says how long
    /// it took, the second counts. One that an older version of the app started says neither.
    var started: Date?
    var begun: Date?

    /// Opens the deployment in the app.
    var link: URL {
        URL(string: "servera://open?installation=\(installationID.uuidString)&project=\(projectID.uuidString)"
            + "&environment=\(environmentID.uuidString)&service=\(serviceID.uuidString)&deployment=\(deploymentID.uuidString)")!
    }
}

/// How a phase of a deploy reads: the words of the toast, the card and the notification.
struct DeployPhase: Equatable {
    let name: String

    init(_ name: String) { self.name = name }

    /// The installation stopped it before it went live (ADR 0105); no status of its own.
    var held: Bool { name == "held" }
    var word: Word { held ? Words.lastHeld : Words.deployment(name) }
    var working: Bool { word.busy }
    var live: Bool { name == "active" }
    var failed: Bool { name == "failed" || name == "crashed" }

    /// "api is deploying", "api is live", "api failed", "api was held back".
    func sentence(_ service: String) -> String { service + " " + said }

    /// What the sentence says of the service: "is deploying".
    var said: String {
        switch name {
        case _ where working: "is deploying"
        case "active": "is live"
        case "failed": "failed"
        case "held": "was held back"
        case "crashed": "is down"
        case "removed": "is stopped"
        default: "was not deployed"
        }
    }

    /// The word under the sentence, while it says something the sentence does not.
    var note: String? { live || failed || held || ["deploying", "removed"].contains(name) ? nil : word.label }

    /// How much of the ring is closed. One that did not make it stops short.
    var share: Double {
        switch name {
        case "waiting", "queued", "moving": 0.08
        case "building": 0.4
        case "deploying", "held": 0.8
        case "active": 1
        default: 0.6
        }
    }
}
