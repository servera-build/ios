import AppKit
import SwiftUI

/// What the window in front offers the menus: its main view's places, its project, its service.
struct MacMainFocus {
    let showProjects: () -> Void
    let showServers: (() -> Void)?
    let showAgents: () -> Void
    let newProject: () -> Void
    let refresh: () -> Void
    /// The global palette: projects, services, places (⌘K outside a project).
    var search: () -> Void = {}
    /// File → Open Link…: a dashboard address or a Servera link.
    var openLink: () -> Void = {}
    /// Help → Keyboard Shortcuts.
    var shortcuts: () -> Void = {}
    var showSettings: () -> Void = {}
    /// The favourite projects, for the Go menu.
    var favorites: [(id: UUID, name: String)] = []
    var openProject: (UUID) -> Void = { _ in }
}

/// The service open in the panel, for the Service menu.
struct MacServiceFocus {
    let context: ServiceContext
    let tabs: [PanelTab]
    let select: (PanelTab) -> Void
    let close: (() -> Void)?
}


/// A project's commands, which the menus and the command palette ask of the project in front:
/// adding to it (the dashboard's ⌘K), its sections, and the palette itself.
@MainActor
@Observable
final class MacProjectCommands {
    /// What floats over the canvas's left side (the move from Railway's panel): the canvas fits and
    /// centres the project in what is left beside it.
    var canvasLeadingInset: CGFloat = 0
    /// What to add, as the add menu's forms; the menu opens it.
    struct AddRequest: Equatable {
        let kind: Kind
        let nonce = UUID()
    }

    enum Kind: Equatable {
        case repo, image, function, cron, database, template, bucket, compose
        /// A database from the palette's list, at a major version (nil: the newest).
        case databaseTemplate(String, String?)
        /// A template of several services from the palette's list.
        case stack(String)
    }

    var addRequest: AddRequest?
    /// A Compose file to import into the project, open in its sheet ("" opens it empty).
    var composeContent: String?
    /// One of the project bar's panels, asked of the host that shows it.
    var panel: Panel?
    typealias Panel = MacProjectPanel
    /// New Environment ("new") or Sync From… ("sync"), asked of the host.
    var environmentSheet: String?
    /// A zoom asked of the canvas from the View menu.
    var zoomRequest: ZoomRequest?

    enum Zoom: Equatable { case zoomIn, zoomOut, actualSize, fit }

    struct ZoomRequest: Equatable {
        let kind: Zoom
        let nonce = UUID()
    }

    func zoom(_ kind: Zoom) { zoomRequest = ZoomRequest(kind: kind) }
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
    @Environment(\.openWindow) private var openWindow
    /// Only for the View menu's titles: the menus render again when it changes, which MacActive
    /// does not make them do.
    @FocusedValue(\.macInProject) private var showsProject

    // Read when a command runs, from the window in front: SwiftUI keeps a menu item's action from
    // the render it was made in, so a focused value captured there can be stale.
    private var main: MacMainFocus? { MacActive.shared.front?.main }
    private var project: MacProjectCommands? { MacActive.shared.front?.project }
    private var service: MacServiceFocus? { MacActive.shared.front?.service }

    var body: some Commands {
        // The app delegate opens a main window through this when a notification or a link
        // arrives with none open.
        let _ = MacActive.shared.openMain = { [openWindow] in openWindow(id: "main") }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { MacUpdater.shared.checkForUpdates() }
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { MacSettingsState.shared.open() }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Service…") { project?.showPalette(addOnly: true) }
                .keyboardShortcut("n")
            Button("New Project…") { main?.newProject() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New Window") { openWindow(id: "main") }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Open Link…") { main?.openLink() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(after: .sidebar) {
            Button("Command Palette…") {
                if let project { project.showPalette(addOnly: false) } else { main?.search() }
            }
            .keyboardShortcut("k")
            Divider()
            // ⌘1–⌘4: the places of what is in view, the project's rail inside a project, the bar's
            // tabs outside one.
            ForEach(1...4, id: \.self) { n in
                Button(placeTitle(n)) { goToPlace(n) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")))
            }
            Divider()
            Button("Zoom In") { project?.zoom(.zoomIn) }
                .keyboardShortcut("+")
            Button("Zoom Out") { project?.zoom(.zoomOut) }
                .keyboardShortcut("-")
            Button("Actual Size") { project?.zoom(.actualSize) }
                .keyboardShortcut("0")
            Button("Fit the Canvas") { project?.zoom(.fit) }
                .keyboardShortcut("9")
            Divider()
            Button("Refresh") { main?.refresh() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }
        CommandMenu("Service") {
            Button("Redeploy") { if let service { Task { await MacServiceActions.redeploy(service.context) } } }
                .keyboardShortcut("r")
            Button("Restart") { if let service { Task { await MacServiceActions.restart(service.context) } } }
                .keyboardShortcut("r", modifiers: [.command, .control])
            Divider()
            ForEach(1...9, id: \.self) { n in
                Button("Tab \(n)") {
                    if let service, service.tabs.indices.contains(n - 1) { service.select(service.tabs[n - 1]) }
                }
                .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [.command, .option])
            }
            Divider()
            Button("Close Panel") { service?.close?() }
        }
        CommandMenu("Go") {
            Button("Projects") { main?.showProjects() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Button("Servers") { main?.showServers?() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Button("Agents") { main?.showAgents() }
                .keyboardShortcut("a", modifiers: [.command, .option])
            Button("Settings") { main?.showSettings() }
            Divider()
            Button("Search…") { main?.search() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            if let favorites = main?.favorites, !favorites.isEmpty {
                Divider()
                Section("Favorites") {
                    ForEach(favorites, id: \.id) { f in
                        Button(f.name) { main?.openProject(f.id) }
                    }
                }
            }
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { main?.shortcuts() }
                .keyboardShortcut("/")
            Divider()
            Link("Servera Documentation", destination: URL(string: "https://servera.build/docs")!)
            Link("Help & Support", destination: AppLinks.support)
            Link("Privacy Policy", destination: AppLinks.privacy)
        }
    }
}

extension MacCommands {
    private var inProject: Bool { showsProject == true }

    func placeTitle(_ n: Int) -> String {
        if inProject { return MacProjectSection.allCases[n - 1].rawValue }
        return ["Projects", "Servers", "Agents", "Settings"][n - 1]
    }

    func goToPlace(_ n: Int) {
        if let project {
            project.section = MacProjectSection.allCases[n - 1]
            return
        }
        switch n {
        case 1: main?.showProjects()
        case 2: main?.showServers?()
        case 3: main?.showAgents()
        default: main?.showSettings()
        }
    }
}

/// What each window offers the menus, by window: its main view, its project, the service in its
/// panel. The menus ask for the key window's when a command runs.
@MainActor
final class MacActive {
    static let shared = MacActive()

    final class Entry {
        var main: MacMainFocus?
        weak var project: MacProjectCommands?
        var service: MacServiceFocus?
    }

    private var entries: [Int: Entry] = [:]
    /// The main window last in front: links and notifications open their place there.
    var frontMain: Int?
    var openMain: (() -> Void)?

    /// A main window to follow a link in: the one there is, or a new one.
    func ensureMain() {
        let open = NSApp.windows.contains { $0.isVisible && $0.windowNumber == frontMain }
        if !open {
            frontMain = nil
            openMain?()
        }
    }

    var front: Entry? {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return nil }
        // A sheet's commands are its parent's.
        return entries[(window.sheetParent ?? window).windowNumber]
    }

    func entry(_ window: NSWindow) -> Entry {
        if let entry = entries[window.windowNumber] { return entry }
        let entry = Entry()
        entries[window.windowNumber] = entry
        return entry
    }
}

/// Finds the window a view is in.
struct MacWindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.found = found
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.found = found
        // What the view offers may have changed (a role loaded): offer it again, after the update.
        if let window = view.window { DispatchQueue.main.async { found(window) } }
    }

    final class ReaderView: NSView {
        var found: ((NSWindow) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window, let found { DispatchQueue.main.async { found(window) } }
        }
    }
}

extension View {
    /// Offers the window's main view to the menus.
    func macMenus(main: MacMainFocus) -> some View {
        background(MacWindowReader { MacActive.shared.entry($0).main = main })
    }

    /// Offers the window's project to the menus, while it shows.
    func macMenus(project: MacProjectCommands) -> some View {
        modifier(MacProjectRegistration(project: project))
    }

    /// Offers the service in the panel to the menus, while it shows; `token` changes whenever what
    /// the menus would act on does (the service, its deployment, its tabs).
    func macMenus(service: MacServiceFocus, token: String) -> some View {
        modifier(MacServiceRegistration(service: service, token: token))
    }
}

private struct MacProjectRegistration: ViewModifier {
    let project: MacProjectCommands
    @State private var window: NSWindow?

    func body(content: Content) -> some View {
        content
            .background(MacWindowReader { found in
                window = found
                MacActive.shared.entry(found).project = project
            })
            .onDisappear {
                if let window, MacActive.shared.entry(window).project === project { MacActive.shared.entry(window).project = nil }
            }
    }
}

private struct MacServiceRegistration: ViewModifier {
    let service: MacServiceFocus
    let token: String
    @State private var window: NSWindow?

    func body(content: Content) -> some View {
        content
            .background(MacWindowReader { found in
                window = found
                MacActive.shared.entry(found).service = service
            })
            .onChange(of: token) { if let window { MacActive.shared.entry(window).service = service } }
            .onDisappear {
                if let window, MacActive.shared.entry(window).service?.context.service.id == service.context.service.id {
                    MacActive.shared.entry(window).service = nil
                }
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
