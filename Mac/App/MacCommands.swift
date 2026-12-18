import SwiftUI

/// What the window in front offers the menus: its main view's places, its project, its service.
struct MacMainFocus {
    let showProjects: () -> Void
    let showServers: (() -> Void)?
    let showAgents: () -> Void
    let newProject: () -> Void
    let refresh: () -> Void
}

/// The service open in the panel, for the Service menu.
struct MacServiceFocus {
    let context: ServiceContext
    let tabs: [PanelTab]
    let select: (PanelTab) -> Void
    let close: (() -> Void)?
}

extension FocusedValues {
    @Entry var macMain: MacMainFocus?
    @Entry var macProject: MacProjectCommands?
    @Entry var macService: MacServiceFocus?
}

/// A project's commands, which the menus and the command palette ask of the project in front:
/// adding to it (the dashboard's ⌘K), its sections, and the palette itself.
@MainActor
@Observable
final class MacProjectCommands {
    /// What to add, as the add menu's forms; the menu opens it.
    struct AddRequest: Equatable {
        let kind: Kind
        let nonce = UUID()
    }

    enum Kind: Equatable { case repo, image, function, cron, database, template, bucket }

    var addRequest: AddRequest?
    var section: MacProjectSection = .architecture
    var palette = false
    var paletteAddOnly = false
    /// The canvas's services, for the palette's Go to Service.
    var services: [CanvasService] = []
    var open: (UUID) -> Void = { _ in }

    func add(_ kind: Kind) { addRequest = AddRequest(kind: kind) }

    func showPalette(addOnly: Bool) {
        paletteAddOnly = addOnly
        palette = true
    }
}

enum MacProjectSection: String, CaseIterable, Identifiable, Hashable {
    case architecture = "Architecture"
    case observability = "Observability"
    case logs = "Logs"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .architecture: "square.3.layers.3d"
        case .observability: "chart.xyaxis.line"
        case .logs: "text.alignleft"
        case .settings: "gearshape"
        }
    }
}

/// The menu bar's commands. ⌘K and ⌘N are the dashboard's palette; ⌘R redeploys the service in
/// the panel; ⌘1–⌘4 the project's sections; ⌥⌘1… the panel's tabs, as 1–7 do on the dashboard
/// (bare digits would reach the menu before a text field). Esc closes the panel from its own
/// close button, so a sheet or the palette in front keeps Esc for itself.
struct MacCommands: Commands {
    let model: AppModel
    @FocusedValue(\.macMain) private var main
    @FocusedValue(\.macProject) private var project
    @FocusedValue(\.macService) private var service
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Service…") { project?.showPalette(addOnly: true) }
                .keyboardShortcut("n")
                .disabled(project == nil)
            Button("New Project…") { main?.newProject() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(main == nil)
            Button("New Window") { openWindow(id: "main") }
                .keyboardShortcut("n", modifiers: [.command, .option])
        }
        CommandGroup(after: .sidebar) {
            Button("Command Palette…") { project?.showPalette(addOnly: false) }
                .keyboardShortcut("k")
                .disabled(project == nil)
            Divider()
            ForEach(Array(MacProjectSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.rawValue) { project?.section = section }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    .disabled(project == nil)
            }
            Divider()
            Button("Refresh") { main?.refresh() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(main == nil)
        }
        CommandMenu("Service") {
            Button("Redeploy") { if let service { Task { await MacServiceActions.redeploy(service.context) } } }
                .keyboardShortcut("r")
                .disabled(service == nil)
            Button("Restart") { if let service { Task { await MacServiceActions.restart(service.context) } } }
                .keyboardShortcut("r", modifiers: [.command, .control])
                .disabled(service == nil)
            Divider()
            ForEach(Array((service?.tabs ?? PanelTab.allCases).enumerated()), id: \.element) { index, tab in
                Button(tab.rawValue) { service?.select(tab) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
                    .disabled(service == nil)
            }
            Divider()
            Button("Close Panel") { service?.close?() }
                .disabled(service?.close == nil)
        }
        CommandMenu("Go") {
            Button("Projects") { main?.showProjects() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(main == nil)
            Button("Servers") { main?.showServers?() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(main?.showServers == nil)
            Button("Agents") { main?.showAgents() }
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(main == nil)
        }
        CommandGroup(replacing: .help) {
            Link("Servera Documentation", destination: URL(string: "https://servera.build/docs")!)
            Link("Help & Support", destination: AppLinks.support)
            Link("Privacy Policy", destination: AppLinks.privacy)
        }
    }
}

/// The Service menu's actions, as the panel's Overview runs them.
@MainActor
enum MacServiceActions {
    static func redeploy(_ context: ServiceContext) async {
        do {
            let started: Deployment
            if let d = context.item.deployment {
                started = try await context.client.post("/deployments/\(d.id.uuidString)/redeploy", body: Empty())
            } else {
                started = try await context.client.call("POST", "/services/\(context.service.id.uuidString)/deployments", query: context.query)
            }
            DeployActivities.start(started, context: context)
            await context.reload()
        } catch {
            MacAlert.show("Not redeployed", error.localizedDescription)
        }
    }

    static func restart(_ context: ServiceContext) async {
        guard let d = context.item.deployment else { return }
        do {
            try await context.client.post("/deployments/\(d.id.uuidString)/restart")
            await context.reload()
        } catch {
            MacAlert.show("Not restarted", error.localizedDescription)
        }
    }
}

@MainActor
enum MacAlert {
    static func show(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        if let window = NSApp.keyWindow { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
}
