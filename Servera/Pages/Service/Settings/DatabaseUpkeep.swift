import SwiftUI

/// How a database is kept: its image and that image's updates, and how it starts and restarts. What
/// it is made of comes before it in the same pane.
struct DatabaseUpkeep: View {
    @Environment(ServiceSettings.self) private var settings
    @State private var newer = NewerImage()

    var body: some View {
        let running = NewerImage.running(settings.item)
        Pane {
            SettingRow("Image", value: settings["source.image"].string, mono: true) {
                if let running { RowMenu("More about the image") { Button("Copy Digest") { Clipboard.copy(running) } } }
            }
            ImageUpdateSetting(newer: newer)
            AutoUpdateSetting()
            // Servera writes the start command, so it always has one; it is an administrator's to change.
            Advanced([("deploy.restartPolicy", settings.isSet("deploy.restartPolicy") || settings.isSet("deploy.maxRestarts")), ("deploy.startCommand", false)]) { id in
                if id == "deploy.startCommand" {
                    TextSetting(id, prompt: "Automatic", mono: true, long: true, locked: !settings.isAdmin)
                } else {
                    RestartSetting()
                }
            }
        }
        .task(id: settings.item.deployment?.id) { await newer.load(settings) }
    }
}
