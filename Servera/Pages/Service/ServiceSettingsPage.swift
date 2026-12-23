import SwiftUI

/// A service's settings, on one page: what it is called, then its parts under their names. What is saved
/// here waits for a deploy; what applies at once is a domain, a volume, an alert or a name.
struct ServiceSettingsPage: View {
    let project: ProjectModel
    let item: CanvasService
    /// The part that was asked for, by its name of today or an earlier one.
    var section: String?
    @Environment(Session.self) private var session

    var body: some View {
        SettingsOfService(settings: ServiceSettings(project: project, session: session, item: item), kind: item.service.kind, section: section)
            // Another environment has settings of its own.
            .id("\(item.id)/\(project.query["environment"] ?? "")")
    }
}

private struct SettingsOfService: View {
    let kind: String
    let section: String?
    @State private var settings: ServiceSettings
    @Environment(Route.self) private var route

    init(settings: ServiceSettings, kind: String, section: String?) {
        self.kind = kind
        self.section = section
        _settings = State(initialValue: settings)
    }

    /// What of the page an address asks for.
    private struct Asked: Equatable { let section: String?; let target: String? }

    var body: some View {
        ScrollViewReader { reader in
            Page {
                if kind == "database" { SettingsColumn { DatabaseSettingsPage(settings: settings) } } else { AppSettings() }
            }
            .onAppear { settings.scroll = { reader.scrollTo($0, anchor: $1) } }
        }
        .contentShape(.rect)
        // Pressing beside a field is a way of leaving it.
        .onTapGesture(perform: leaveField)
        .environment(settings)
        .task(id: settings.version) { await settings.load() }
        // Shown once: coming back to this step does not light the row again.
        .onChange(of: settings.target) { _, target in if target == nil, route.place.asked.requests != nil { route.settle { $0.asked.requests = nil } } }
        .onChange(of: Asked(section: section, target: route.place.asked.requests), initial: true) { _, asked in arrive(asked) }
    }

    /// The page is led to what the address names, and the address is shorter then.
    private func arrive(_ asked: Asked) {
        guard asked.section != nil || asked.target != nil else { return }
        if asked.section == "backups", kind == "database", settings.item.service.standbyOf == nil {
            // Where the schedule of a database's backups was before they had a page.
            return route.settle { $0.servicePlace = .backups; $0.section = nil }
        }
        let (part, row) = SettingPart.of(kind, asked.section, target: asked.target)
        if let row { settings.show(row) } else if let part { settings.show(part) }
        if asked.section != nil { route.settle { $0.section = nil } }
    }
}

/// An app's: its name, its parts, its end.
private struct AppSettings: View {
    @Environment(ServiceSettings.self) private var settings
    @State private var ports: [ServicePort]?

    /// Nothing listens where only a request is sent, so it has no address, unless one was left from before.
    private var listens: Bool { !settings.onlySends || settings.item.domains?.isEmpty == false || ports?.isEmpty == false || settings.isSet("networking.port") }

    var body: some View {
        Groups {
            Pane {
                NameSetting()
                IconSetting().anchored("icon")
            }
            SettingsColumn {
                Groups { ForEach(SettingPart.allCases.filter { $0 != .networking || listens }) { PartOfSettings(part: $0) } }
            }
            DeleteSetting()
        }
        .task(id: settings.onlySends) {
            guard settings.onlySends else { return }
            ports = try? await settings.client.get("\(settings.path)/tcp-proxies", query: settings.query)
        }
    }
}

/// One part of the page under its name, where an address can lead (?section=networking).
private struct PartOfSettings: View {
    let part: SettingPart
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(part.label).type(.subtitle, .semibold).foregroundStyle(.fg)
                .frame(minHeight: Size.smallButton)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
                .id(part.anchor)
            switch part {
            case .source: SourceSettings()
            case .networking: NetworkingSettings()
            case .deploy: DeploySettings()
            case .scale: ScaleSettings()
            case .alerts: AlertSettings()
            }
        }
        .task(id: settings.part == part) {
            guard settings.part == part else { return }
            // What comes from the server beside it takes its place first.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            // Its name stands a little under the top, not at it.
            withAnimation(.panel) { settings.scroll(part.anchor, UnitPoint(x: 0.5, y: 0.04)) }
            settings.shown()
        }
    }
}

/// What waits for the settings themselves, with the column its controls stand in.
private struct SettingsColumn<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(ServiceSettings.self) private var settings
    @State private var column: CGFloat = 320

    var body: some View {
        Group {
            if settings.config != nil { content } else if let failure = settings.failure {
                PageError(failure) { await settings.load() }
            } else {
                SkeletonRows(4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.settingColumn, column)
        .onGeometryChange(for: CGFloat.self) { min(320, max(200, ($0.size.width - 200).rounded())) } action: { column = $0 }
    }
}
