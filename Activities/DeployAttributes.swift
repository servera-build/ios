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

    /// Opens the deployment in the app.
    var link: URL {
        URL(string: "servera://open?installation=\(installationID.uuidString)&project=\(projectID.uuidString)"
            + "&environment=\(environmentID.uuidString)&service=\(serviceID.uuidString)&deployment=\(deploymentID.uuidString)")!
    }
}

/// How a phase reads, and where it is on the way from building to live.
enum DeployPhase {
    static func label(_ phase: String) -> String {
        switch phase {
        case "waiting": "Waiting for checks"
        case "queued": "Queued"
        case "building": "Building"
        case "deploying": "Deploying"
        case "active": "Live"
        case "failed": "Failed"
        case "crashed": "Crashed"
        case "cancelled": "Cancelled"
        case "removed": "Stopped"
        case "skipped": "Skipped"
        default: phase.capitalized
        }
    }

    /// 0 before the build, 1 building, 2 starting, 3 live.
    static func step(_ phase: String) -> Int {
        switch phase {
        case "building": 1
        case "deploying": 2
        case "active": 3
        default: 0
        }
    }

    static func inProgress(_ phase: String) -> Bool { ["waiting", "queued", "building", "deploying"].contains(phase) }
    static func failed(_ phase: String) -> Bool { ["failed", "crashed"].contains(phase) }
}
