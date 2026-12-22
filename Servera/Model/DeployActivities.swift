#if canImport(ActivityKit)
import ActivityKit
#endif
import Foundation

/// Starts a Live Activity for a deploy begun on this phone and hands its push token to the
/// installation, which updates it through the relay (ADR 0077). Without notifications on for the
/// installation there is no relay to carry the updates, so no activity starts.
@MainActor
enum DeployActivities {
    private struct Follow: Encodable, Sendable {
        let deploymentId: UUID
        let token: String
    }

    static func start(_ deployment: Deployment, of service: Service, in project: ProjectModel) {
        guard let environment = project.environmentID else { return }
        let installation = project.installation
        guard ActivityAuthorizationInfo().areActivitiesEnabled, PushBox.grant(for: installation.id) != nil else { return }
        let attributes = DeployAttributes(installationID: installation.id, projectID: project.id,
                                          environmentID: environment, serviceID: service.id,
                                          deploymentID: deployment.id, service: service.name,
                                          installation: installation.title,
                                          started: deployment.createdAt, begun: .now)
        let state = DeployAttributes.ContentState(phase: deployment.phase, since: Date().timeIntervalSince1970)
        guard let activity = try? Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil),
                                                   pushType: .token)
        else { return }
        let id = activity.id
        let updates = activity.pushTokenUpdates
        Task {
            for await data in updates {
                let token = data.map { String(format: "%02x", $0) }.joined()
                do {
                    try await installation.client().send("POST", "/devices/current/activities",
                                                         body: Follow(deploymentId: deployment.id, token: token))
                } catch {
                    // Nothing will update it: leave the phone a true picture rather than a frozen one.
                    await end(id)
                    return
                }
            }
        }
    }

    nonisolated private static func end(_ id: String) async {
        for activity in Activity<DeployAttributes>.activities where activity.id == id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    #if DEBUG
    /// A Live Activity for the demo's storefront api in a phase, for pictures.
    static func startDemo(phase: String) {
        let begun = Date.now.addingTimeInterval(-72)
        let attributes = DeployAttributes(installationID: Demo.installationID, projectID: UUID(), environmentID: UUID(),
                                          serviceID: UUID(), deploymentID: UUID(), service: "api", installation: "storefront",
                                          started: begun, begun: begun)
        let state = DeployAttributes.ContentState(phase: phase, since: Date.now.timeIntervalSince1970)
        _ = try? Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil), pushType: nil)
    }

    /// What Apple does with a relay's Live Activity payload: decodes its content-state as the
    /// activity's and updates or ends every activity running.
    static func apply(_ payload: Data) async {
        struct Push: Decodable {
            struct APS: Decodable {
                let event: String
                let state: DeployAttributes.ContentState
                let dismissal: Double?
                enum CodingKeys: String, CodingKey { case event, state = "content-state", dismissal = "dismissal-date" }
            }
            let aps: APS
        }
        guard let push = try? JSONDecoder().decode(Push.self, from: payload) else { return }
        for activity in Activity<DeployAttributes>.activities {
            let content = ActivityContent(state: push.aps.state, staleDate: nil)
            if push.aps.event == "end" {
                let until = push.aps.dismissal.map { Date(timeIntervalSince1970: $0) } ?? .now
                await activity.end(content, dismissalPolicy: .after(until))
            } else {
                await activity.update(content)
            }
        }
    }
    #endif
}
