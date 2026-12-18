#if os(macOS)
import Foundation

/// The iPhone follows a deploy it started on the Lock Screen; the Mac follows it with a
/// notification when it ends (LiveNotifier).
@MainActor
enum DeployActivities {
    static func start(_ deployment: Deployment, context: ServiceContext) {
        LiveNotifier.shared.follow(deployment.id, service: context.service.name, installation: context.installation)
    }
}
#endif
