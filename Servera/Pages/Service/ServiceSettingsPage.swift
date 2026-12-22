import SwiftUI

/// A service's settings: the words of its panes, and the one that is open; those of a database are one
/// page. What is saved here waits for a deploy; a name, a domain, a volume and an alert apply at once.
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

    init(settings: ServiceSettings, kind: String, section: String?, pushed: Bool) {
        self.kind = kind
        self.section = section
        self.pushed = pushed
        _settings = State(initialValue: settings)
    }

    /// What of the page an address asks for.
    private struct Asked: Equatable { let section: String?; let target: String? }

    var body: some View {
        let pane = SettingPane.of(kind, section).pane
        ScrollViewReader { reader in
            Group {
                if kind == "database" {
                    Page { SettingPaneContent(pane: nil) }
                } else if pushed {
                    Page { SettingPaneContent(pane: pane) }
                } else {
                    SettingsFrame(SettingPane.allCases.map { ($0, $0.label) }, selection: Binding(get: { section == nil ? nil : pane }, set: { next in route.go { $0.section = next?.rawValue } })) {
                        SettingPaneContent(pane: $0)
                    }
                }
            }
            .onAppear { settings.scroll = { reader.scrollTo($0, anchor: .center) } }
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

    /// The address says the pane's own name from here on, and the row it names is shown.
    private func arrive(_ asked: Asked) {
        if kind == "database" {
            guard let section = asked.section else { return asked.target.map { settings.show($0) } ?? () }
            if section == "backups", settings.item.service.standbyOf == nil {
                // Where the schedule of a database's backups was before they had a page.
                return route.settle { $0.servicePlace = .backups; $0.section = nil }
            }
            let row = SettingPane.of(kind, section, target: asked.target).row
            // On a phone the section was a page over the one that has it.
            var still = Transaction()
            still.disablesAnimations = true
            return withTransaction(still) { route.settle { $0.section = nil; $0.asked.requests = row } }
        }
        guard asked.section != nil || asked.target != nil else { return }
        let (pane, row) = SettingPane.of(kind, asked.section, target: asked.target)
        if let row { settings.show(row) }
        if asked.section != nil, pane.rawValue != asked.section { route.settle { $0.section = pane.rawValue } }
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

/// One pane, or the one page of a database. All but the first wait for the settings themselves.
private struct SettingPaneContent: View {
    let pane: SettingPane?
    @Environment(ServiceSettings.self) private var settings
    @State private var column: CGFloat = 320

    var body: some View {
        Group {
            if pane == .general {
                GeneralSettings()
            } else if settings.config != nil {
                switch pane {
                case .source: SourceSettings()
                case .networking: NetworkingSettings()
                case .deploy: DeploySettings()
                case .scale: ScaleSettings()
                case .alerts: AlertSettings()
                case nil, .general: DatabaseSettingsPage(settings: settings)
                }
            } else if let failure = settings.failure {
                PageError(failure) { await settings.load() }
            } else {
                SkeletonRows(4)
            }
        }
        .environment(\.settingColumn, column)
        .onGeometryChange(for: CGFloat.self) { min(320, max(200, ($0.size.width - 200).rounded())) } action: { column = $0 }
    }
}
