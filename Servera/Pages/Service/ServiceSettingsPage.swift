import SwiftUI

/// A service's settings: the words of its panes, and the one that is open. What is saved here waits
/// for a deploy; a name, a domain, a volume and an alert apply at once.
struct ServiceSettingsPage: View {
    let project: ProjectModel
    let item: CanvasService
    /// The pane that was asked for, by its name of today or an earlier one.
    var section: String?
    var pushed = false
    @Environment(Session.self) private var session

    var body: some View {
        SettingsOfService(settings: ServiceSettings(project: project, session: session, item: item), kind: item.service.kind, section: section, pushed: pushed)
            // Another environment has settings of its own.
            .id("\(item.id)/\(project.query["environment"] ?? "")")
    }
}

private struct SettingsOfService: View {
    let kind: String
    let section: String?
    let pushed: Bool
    @State private var settings: ServiceSettings
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    init(settings: ServiceSettings, kind: String, section: String?, pushed: Bool) {
        self.kind = kind
        self.section = section
        self.pushed = pushed
        let named = SettingPane.named(section, kind: kind)
        settings.unfolds = named.unfolds
        _settings = State(initialValue: settings)
    }

    var body: some View {
        let panes = SettingPane.of(kind), pane = SettingPane.named(section, kind: kind).pane
        Group {
            if pushed || panes.count == 1 {
                Page { SettingPaneContent(pane: pane ?? .general) }
            } else {
                SettingsFrame(panes.map { ($0, $0.label) }, selection: Binding(get: { pane }, set: { next in route.go { $0.section = next?.rawValue } })) {
                    SettingPaneContent(pane: $0)
                }
            }
        }
        .contentShape(.rect)
        // Pressing beside a field is a way of leaving it.
        .onTapGesture(perform: leaveField)
        .environment(settings)
        .task(id: settings.version) { if kind != "bucket" { await settings.load() } }
        .onChange(of: section, initial: true) { _, section in arrive(section) }
    }

    /// The address says the pane's own name from here on.
    private func arrive(_ section: String?) {
        guard let section else { return }
        if kind == "database", section == "backups", settings.item.service.standbyOf == nil {
            // Where the schedule of a database's backups was before they had a page.
            return route.settle { $0.servicePlace = .backups; $0.section = nil }
        }
        let named = SettingPane.named(section, kind: kind)
        if let unfolds = named.unfolds { settings.unfolds = unfolds }
        if let pane = named.pane, pane.rawValue != section { route.settle { $0.section = pane.rawValue } }
    }
}

/// Takes the keyboard from whatever has it.
@MainActor
func leaveField() {
    #if os(macOS)
    if NSApp.keyWindow?.firstResponder is NSText { NSApp.keyWindow?.makeFirstResponder(nil) }
    #else
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    #endif
}

/// One pane. All but the first wait for the settings themselves.
private struct SettingPaneContent: View {
    let pane: SettingPane
    @Environment(ServiceSettings.self) private var settings
    @State private var column: CGFloat = 320

    var body: some View {
        Group {
            if pane == .general {
                GeneralSettings()
            } else if settings.config != nil {
                content
            } else if let failure = settings.failure {
                PageError(failure) { await settings.load() }
            } else {
                SkeletonRows(4)
            }
        }
        .environment(\.settingColumn, column)
        .onGeometryChange(for: CGFloat.self) { min(320, max(200, ($0.size.width - 200).rounded())) } action: { column = $0 }
    }

    @ViewBuilder
    private var content: some View {
        switch pane {
        case .general: GeneralSettings()
        case .source: SourceSettings()
        case .database:
            Groups {
                DatabasePane(project: settings.project, item: settings.item)
                if settings.item.service.standbyOf == nil { DatabaseUpkeep() }
            }
        case .networking: NetworkingSettings()
        case .deploy: DeploySettings()
        case .scale: ScaleSettings()
        case .storage: StorageSettings()
        case .alerts: AlertSettings()
        }
    }
}
