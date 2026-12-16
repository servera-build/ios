import SwiftUI

/// Changes waiting to be deployed across the environment, over the canvas. (Being ported.)
struct PendingChangesBar: View {
    let context: ProjectContext
    let services: [CanvasService]
    let reload: @MainActor () async -> Void

    var body: some View { EmptyView() }
}

/// A service's changes waiting to be deployed, under its panel's tabs. (Being ported.)
struct ServiceChangesBar: View {
    let context: ServiceContext

    var body: some View { EmptyView() }
}
