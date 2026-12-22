import SwiftUI

/// A volume, by the word it is on: its usage, its backups, its settings.
struct VolumePage: View {
    let project: ProjectModel
    let item: CanvasService
    let volume: VolumeSummary
    let place: Place
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route), let whole = volume.volume {
            SvcVolumeSheet(context: context, volume: whole, openService: { route.open(service: item.id) })
        }
    }
}
