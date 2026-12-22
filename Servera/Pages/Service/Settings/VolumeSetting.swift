import SwiftUI

/// The volume a service keeps its files on, or the way to one. How full it is, its server and its
/// removal are on its own page.
struct VolumeSetting: View {
    @Environment(ServiceSettings.self) private var settings
    @Environment(Route.self) private var route
    @Environment(\.dynamicTypeSize) private var type
    @State private var adding = false

    var body: some View {
        let volumes = settings.item.volumes ?? []
        if volumes.isEmpty, !settings.isDatabase {
            SettingRow("Volume", hint: "A folder that outlives deployments. Files written anywhere else are lost with each.", value: settings.canEdit ? nil : "None") {
                if settings.canEdit { Button("Add…") { adding = true }.buttonStyle(.pill(.secondary, .small)).accessibilityLabel("Add Volume…") }
            }
            .anchored("volume")
            .dialog(isPresented: $adding) { AddVolume().environment(settings) }
        }
        ForEach(volumes, id: \.id) { volume in row(volume).anchored(volume.id == volumes.first?.id ? "volume" : volume.id?.uuidString ?? "") }
    }

    private func row(_ volume: VolumeSummary) -> some View {
        let used = Double(volume.usedBytes ?? 0)
        // The server it is on is known once something was deployed with it.
        let waits = settings.item.deployment != nil && volume.nodeId == nil
        let path = volume.mountPath ?? volume.name ?? "", size = used > 0 ? " · \(Format.bytes(used))" : "", large = type.isAccessibilitySize
        return SettingRow("Volume", waiting: waits ? "Not deployed yet" : nil, value: large ? path + size : nil, action: volume.id.map { id in { route.open(volume: id) } }) {
            if !large {
                (Text(path).font(.step(.caption, mono: true)) + Text(size).font(.step(.body)))
                    .foregroundStyle(.fgMuted).monospacedDigit().lineLimit(1).truncationMode(.middle)
            }
        }
    }
}

private struct AddVolume: View {
    @State private var path = ""
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let path = path.trimmingCharacters(in: .whitespaces), replicas = settings["deploy.replicas"].int ?? 1
        SettingForm("Add Volume", text: "A folder that outlives deployments.\(replicas > 1 ? " The service then runs as 1 replica, not \(replicas)." : "")",
                    submit: "Add", ready: !path.isEmpty, wrong: SettingCheck.mountPath(path) != nil) {
            let _: JSONValue = try await settings.client.call("POST", "\(settings.path)/volumes", query: settings.query, body: ["mountPath": path])
            // It is there with the next deployment.
            await settings.project.loadServices()
            dismiss()
        } fields: {
            FormInput(label: "Mount path", text: $path, prompt: "/data", mono: true, focusesFirst: true, check: SettingCheck.mountPath, wants: "Enter a folder, like /data", patient: true)
        }
    }
}
