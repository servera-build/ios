import AppKit
import SwiftUI

/// A window: the installation in view, or how to connect one. A pairing link opened from anywhere
/// asks before it connects.
struct MacRootView: View {
    @Environment(AppModel.self) private var app
    @State private var links = MacLinks.shared
    @SceneStorage("place") private var kept: Data?

    /// The way in, for as long as it is over the window (docs/design.md, "The entrance").
    @State private var run = MacFirstRun()

    var body: some View {
        ZStack {
            if let installation = app.current, run.through || !run.shows {
                MacHomeGate(installation: installation) {
                    // Everything below keeps the address it was made with.
                    InstallationFrame(installation, kept: WindowPlace(stored: kept)) { kept = $0.stored }.id(installation.server)
                }
                .id(installation.id)
            }
            if run.shows {
                // It runs up under a clear title bar.
                WelcomeView(onLink: { links.offered = $0 }, onDemo: { app.startDemo() }, given: run)
                    .navigationTitle("Servera")
                    .toolbar(removing: .title)
                    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                    .ignoresSafeArea(.container, edges: .top)
                    .transition(.opacity)
                    #if DEBUG
                    .transformEnvironment(\._accessibilityReduceMotion) { if MacFirstRun.reduced { $0 = true } }
                    #endif
            }
        }
        .environment(run)
        .onChange(of: app.current?.id, initial: true) { run.follow(app.current) }
        .frame(minWidth: 800, minHeight: 520)
        .dialog(item: $links.offered, size: .small) { ConnectSheet(link: $0) }
    }
}

/// A window of its own for one place, a project most of all.
struct MacPlaceWindow: View {
    let at: WindowPlace
    @SceneStorage("place") private var kept: Data?
    @Environment(AppModel.self) private var app

    var body: some View {
        if let installation = app.installations.first(where: { $0.id == at.installation }) {
            MacHomeGate(installation: installation) {
                InstallationFrame(installation, place: at.place, kept: WindowPlace(stored: kept)) { kept = $0.stored }.id(installation.server)
            }
            .frame(minWidth: 800, minHeight: 520)
        } else {
            EmptyState("Not connected", text: "This Mac is not signed in to that Servera any more.") {}
                .frame(minWidth: 480, minHeight: 320)
        }
    }
}

extension WindowPlace {
    /// As the system keeps it with a window (SceneStorage), for as long as it brings the window back itself.
    var stored: Data? { try? JSONEncoder().encode(self) }

    init?(stored: Data?) {
        guard let stored, let place = try? JSONDecoder().decode(Self.self, from: stored) else { return nil }
        self = place
    }
}

/// What only a Mac's window has: its name, its part in the menu bar, its keys, and what is dropped
/// on it.
struct MacWindowParts: ViewModifier {
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @Environment(AppModel.self) private var app
    @State private var openingLink = false
    @State private var links = MacLinks.shared

    func body(content: Content) -> some View {
        let places = Places(route.place, route: route, session: session, model: model)
        content
            .navigationTitle(title)
            .background(MacWindowReader { window in
                let entry = MacWindows.shared.entry(window)
                (entry.route, entry.session, entry.model, entry.toasts) = (route, session, model, toasts)
                entry.openLink = { openingLink = true }
            })
            .modifier(UnderEntrance())
            .modifier(SaysUpdate())
            // The menu bar says the places of the window in front.
            .focusedSceneValue(\.macPlaces, places?.words.map(\.label) ?? [])
            .focusedSceneValue(\.macInProject, route.place.project != nil)
            .focusedSceneValue(\.macActions, actions)
            .background {
                // Esc goes one distance back, and a digit to a place, while nothing is being typed.
                Color.clear.macKey(53, modifiers: []) { if route.hangs { (route.showingState, route.showingAccount) = (false, false) } else if let escape = route.escape { escape() } else { route.farther() } }
                ForEach(Array((places?.words ?? []).prefix(9).enumerated()), id: \.offset) { index, word in
                    Color.clear.macKey(Self.digits[index], modifiers: []) { places?.choose(word.id) }
                }
            }
            .dialog(isPresented: $openingLink) { OpenLinkDialog() }
            .dialog(isPresented: Bindable(route).showingShortcuts) { ShortcutsDialog() }
            // An address of the dashboard dropped on the window opens its place.
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first, !url.isFileURL else { return false }
                return links.handle(url, model: app)
            }
            .alert("Not opened", isPresented: Binding(get: { links.failure != nil }, set: { if !$0 { links.failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(links.failure ?? "")
            }
            .task(id: session.isAdmin) {
                // The release, for the one who updates it.
                while session.isAdmin, !Task.isCancelled {
                    await model.loadVersion()
                    try? await Task.sleep(for: .seconds(600))
                }
            }
    }

    /// The keys 1 to 9 of the row above the letters, whatever the keyboard's layout prints on them.
    private static let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// What can be done with the service in view.
    private var actions: [MacAction] {
        guard let id = route.place.project, case let project = model.open(id), let item = project.item(route.place.service) else { return [] }
        return ServiceAction.of(item, admin: session.isWorkspaceAdmin, viewer: session.workspace?.role == "viewer", running: project.runs(item)).map { MacAction(action: $0, label: $0.label(item)) }
    }

    private var title: String {
        let place = route.place
        if let id = place.project {
            let project = model.open(id)
            if let item = project.item(place.service) ?? project.item(volume: place.volume) { return item.service.name }
            return project.project?.name ?? model.project(id)?.name ?? "Project"
        }
        return place.pane?.label ?? place.home.label
    }
}

/// A new version of the app, said on the page of the first window there is.
private struct SaysUpdate: ViewModifier {
    @Environment(Toasts.self) private var toasts
    @State private var updater = MacUpdater.shared

    func body(content: Content) -> some View {
        content.task(id: updater.notice) {
            // Once the page stands: the first one after a launch may give way to another.
            guard let version = updater.notice, (try? await Task.sleep(for: .seconds(3))) != nil, updater.notice == version else { return }
            toasts.show("Servera \(version) is here", tone: .neutral, lasts: 20, news: true, action: "What’s New") { updater.open() }
            updater.told()
        }
    }
}
