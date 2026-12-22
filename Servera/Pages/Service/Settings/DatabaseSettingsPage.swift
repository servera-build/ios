import SwiftUI

/// A database's settings, on one page: how it is reached, what it runs, what stands in for it, and
/// where. What hardly anyone touches is behind one row at the end.
struct DatabaseSettingsPage: View {
    private let settings: ServiceSettings
    @State private var database: DatabaseSettings
    @State private var addresses: ServiceAddresses
    @State private var newer = NewerImage()

    init(settings: ServiceSettings) {
        self.settings = settings
        _database = State(initialValue: DatabaseSettings(settings.project, settings.item))
        _addresses = State(initialValue: ServiceAddresses(settings))
    }

    var body: some View {
        // A standby is a copy (ADR 0032): its version, its password and the rest are its database's.
        let own = !database.isStandby, postgres = database.engine == "postgres", looks = !settings.canEdit
        Groups {
            if own, database.standby?.primaryLost == true { PrimaryLost(settings: database) }
            Pane {
                NameSetting()
                ConnectionRow(settings: database).anchored("connection")
                PublicAccess()
                if own { PasswordRow(settings: database).anchored("password") }
                if own, postgres { PoolingRows(settings: database).anchored("pooling") }
            }
            if own {
                Pane {
                    VersionRows(settings: database).anchored("version")
                    if postgres, !looks { ExtensionsRow(settings: database).anchored("extensions") }
                    ImageUpdateSetting(newer: newer)
                    AutoUpdateSetting()
                }
            }
            if postgres { Pane { AvailabilityRows(settings: database).anchored("standby") } }
            ScaleSettings()
            AlertSettings()
            Pane {
                if own { Advanced(advanced) { folded($0) } } else { PrivateAddress() }
            }
            DeleteSetting()
        }
        .environment(addresses)
        .onChange(of: settings.item.waiting) { database.item = settings.item }
        .onChange(of: settings.item.deployment) { database.item = settings.item }
        .task { await addresses.load() }
        .task(id: settings.item.deployment?.id) { await newer.load(settings) }
        .task(id: database.reads) { if !looks { await database.follow() } }
        .task { await database.followStandby() }
        .task { await database.loadPooling() }
        .task(id: database.asked) { await database.followPassword() }
    }

    private var advanced: [(id: String, set: Bool)] {
        // A database is made to start again whenever it stops: Always is its default.
        let policy = settings["deploy.restartPolicy"].string ?? "", restarts = !["", "always"].contains(policy) || settings.isSet("deploy.maxRestarts")
        // Servera writes the start command, so it always has one.
        return [("private", false), ("source.image", settings.waiting("source.image") != nil), ("deploy.restartPolicy", restarts), ("deploy.startCommand", false)]
    }

    @ViewBuilder
    private func folded(_ id: String) -> some View {
        switch id {
        case "private": PrivateAddress()
        case "source.image": ImageRow(newer: newer)
        case "deploy.restartPolicy": RestartSetting()
        default: TextSetting(id, prompt: "Automatic", mono: true, long: true, locked: !settings.isAdmin)
        }
    }
}

/// The image it runs, which only someone who knows why gives it another one for.
private struct ImageRow: View {
    let newer: NewerImage
    @Environment(ServiceSettings.self) private var settings
    @State private var changing = false

    var body: some View {
        let running = newer.running(settings.item)
        SettingRow("Image", waiting: settings.waiting("source.image"), value: settings["source.image"].string, mono: true) {
            if running != nil || settings.isAdmin {
                RowMenu("More about the image") {
                    if let running { Button("Copy Digest") { Clipboard.copy(running) } }
                    if settings.isAdmin { Button("Use Another Image…") { changing = true } }
                }
            }
        }
        .anchored("source.image")
        .dialog(isPresented: $changing) {
            ImageForm("Use Another Image", text: "\(settings.item.service.template == "postgres" ? "It has to be built on the official PostgreSQL image. " : "")\(NewerImage.dataCheck(settings.item))",
                      now: settings["source.image"].string ?? "") { image in
                try await settings.save("source.image", .string(image))
            }
            .environment(settings)
        }
    }
}
