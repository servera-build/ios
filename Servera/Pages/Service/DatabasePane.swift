import SwiftUI

/// What only a database has to set, as a pane of its service's settings: how it is reached, what it
/// runs, and what stands in for it.
struct DatabasePane: View {
    let project: ProjectModel
    let item: CanvasService
    @State private var settings: DatabaseSettings?

    var body: some View {
        Group {
            if let settings { DatabaseRows(settings: settings) } else { Color.clear.frame(height: 1) }
        }
        .task(id: item.id) { settings = DatabaseSettings(project, item) }
        .onChange(of: item.waiting) { settings?.item = item }
        .onChange(of: item.deployment) { settings?.item = item }
    }
}

private struct DatabaseRows: View {
    let settings: DatabaseSettings
    @Environment(Session.self) private var session

    var body: some View {
        Groups {
            if settings.standby?.primaryLost == true { PrimaryLost(settings: settings) }
            // A standby is a copy (ADR 0032): its version, its password and the rest are its database's.
            if settings.isStandby {
                Pane {
                    AvailabilityRows(settings: settings)
                    ConnectionRow(settings: settings)
                }
            } else {
                Pane {
                    ConnectionRow(settings: settings)
                    PasswordRow(settings: settings)
                    if settings.engine == "postgres" { PoolingRows(settings: settings) }
                }
                Pane {
                    VersionRows(settings: settings)
                    if settings.engine == "postgres", session.role != "viewer" { ExtensionsRow(settings: settings) }
                }
                if settings.engine == "postgres" { Pane { AvailabilityRows(settings: settings) } }
            }
        }
        .task(id: settings.reads) { if session.role != "viewer" { await settings.follow() } }
        .task(id: settings.item.id) { await settings.followStandby() }
        .task(id: settings.item.id) { await settings.loadPooling() }
        .task(id: settings.asked) { await settings.followPassword() }
    }
}
