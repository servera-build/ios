import SwiftUI

/// Where a deployment in flight is (Steps in DeploymentsTab.tsx): the steps it goes through, the
/// current one in full colour.
struct MacDeploySteps: View {
    let deployment: Deployment

    var body: some View {
        // A move copies the data first (ADR 0090), then starts like any deployment.
        let steps = deployment.status == .waiting ? ["Waiting for CI", "Building", "Deploying"]
            : deployment.trigger == "move" ? ["Moving the data", "Building", "Deploying"] : ["Queued", "Building", "Deploying"]
        let current = deployment.status == .deploying ? 2 : deployment.status == .building ? 1 : 0
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                if index > 0 {
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.fgSubtle)
                }
                Text(step)
                    .fontWeight(index == current ? .medium : .regular)
                    .foregroundStyle(index < current ? Theme.fgMuted : index == current ? Theme.fg : Theme.fgSubtle)
            }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}
