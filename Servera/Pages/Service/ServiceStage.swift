import SwiftUI

/// A service: the page of the word it is on. What waits for a deploy floats over all of them.
struct ServiceStage: View {
    let project: ProjectModel
    let item: CanvasService
    let place: Place
    /// A step of a phone's stack of its own, without the list before it: a pane of Settings, a table.
    var pushed = false
    @Environment(\.isWide) private var wide
    @Environment(Session.self) private var session
    /// The page in view has a pill of its own at the foot.
    @State private var ownFoot = false

    private var current: ServicePlace {
        ServicePlace.of(item, reads: session.reads(project)).contains(place.servicePlace) ? place.servicePlace : .overview
    }

    var body: some View {
        ZStack {
            ZStack {
                // On a phone these are steps of their own.
                if place.terminal, wide {
                    TerminalPage(project: project, item: item)
                } else if let deployment = place.deployment, wide {
                    DeploymentPage(project: project, item: item, deployment: deployment)
                } else {
                    page
                }
            }
            .id(current)
            .transition(.opacity)
        }
        .animation(.surface, value: current)
        .onPreferenceChange(OwnFoot.self) { ownFoot = $0 }
        .overlay(alignment: .bottom) { if !ownFoot { ChangesPill(project: project, only: item.id).padding(.bottom, wide ? 24 : 12) } }
    }

    @ViewBuilder
    private var page: some View {
        switch current {
        case .overview:
            if item.service.kind == "bucket" { BucketOverviewPage(project: project, item: item) } else { ServiceOverviewPage(project: project, item: item) }
        case .code: CodePage(project: project, item: item)
        case .data: DataPage(project: project, item: item, place: place, pushed: pushed)
        case .deployments: DeploymentsPage(project: project, item: item)
        case .backups: BackupsPage(project: project, item: item)
        case .logs: ServiceLogsPage(project: project, item: item)
        case .variables: VariablesPage(project: project, item: item)
        case .settings where item.service.kind == "bucket": BucketSettingsPage(project: project, item: item)
        case .settings: ServiceSettingsPage(project: project, item: item, section: place.section, pushed: pushed)
        }
    }
}

/// A volume: how full it is, its backups, and its settings.
struct VolumeStage: View {
    let project: ProjectModel
    let item: CanvasService
    let volume: UUID
    let place: Place

    var body: some View {
        if let summary = item.volumes?.first(where: { $0.id == volume }) {
            VolumePage(project: project, item: item, volume: summary, place: place)
        }
    }
}
