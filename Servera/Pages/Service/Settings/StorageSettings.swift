import SwiftUI

/// The volume a service keeps its files on. How full it is, its server and its removal are on its own page.
struct StorageSettings: View {
    @Environment(ServiceSettings.self) private var settings
    @Environment(Route.self) private var route
    @State private var adding = false

    var body: some View {
        let volumes = settings.item.volumes ?? []
        Pane {
            ForEach(volumes, id: \.id) { row($0) }
            if volumes.isEmpty {
                EmptyRow("Files it writes are lost with each deployment") {
                    if settings.canEdit { Button("Add Volume") { adding = true }.buttonStyle(.pill(.primary, .small)) }
                }
            }
        }
        .dialog(isPresented: $adding) { AddVolume().environment(settings) }
    }

    private func row(_ volume: VolumeSummary) -> some View {
        let used = Double(volume.usedBytes ?? 0)
        // The server it is on is known once something was deployed with it.
        let waits = settings.item.deployment != nil && volume.nodeId == nil
        return SettingRow(volume.mountPath ?? volume.name ?? "Volume", waiting: waits ? "Not deployed yet" : nil, value: used > 0 ? "\(Format.bytes(used)) used" : nil, monoTitle: true,
                          action: volume.id.map { id in { route.open(volume: id) } }) {
            Icon(.hardDrive).foregroundStyle(.fgMuted)
        } control: { EmptyView() }
    }
}

private struct AddVolume: View {
    @State private var path = ""
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let path = path.trimmingCharacters(in: .whitespaces), replicas = settings["deploy.replicas"].int ?? 1
        SettingForm("Add Volume", text: "A folder that outlives deployments.\(replicas > 1 ? " The service then runs as 1 replica, not \(replicas)." : "")",
                    submit: "Add", ready: !path.isEmpty && SettingCheck.mountPath(path) == nil) {
            let _: JSONValue = try await settings.client.call("POST", "\(settings.path)/volumes", query: settings.query, body: ["mountPath": path])
            // It is there with the next deployment.
            await settings.project.loadServices()
            dismiss()
        } fields: {
            FormInput(label: "Mount path", text: $path, prompt: "/data", mono: true, focusesFirst: true, check: SettingCheck.mountPath, patient: true)
        }
    }
}
