import AppKit
import SwiftUI

/// The menu bar. Everything in it is a way the windows have too; what it adds is their keys.
struct MacCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    // Only for the menus' own words: they are drawn again when these change.
    @FocusedValue(\.macPlaces) private var places
    @FocusedValue(\.macInProject) private var inProject
    @FocusedValue(\.macActions) private var actions

    private var front: MacWindows.Entry? { MacWindows.shared.front }
    private var route: Route? { front?.route }

    var body: some Commands {
        // The app delegate opens a window through this when a notification or a link arrives with none.
        let _ = MacWindows.shared.openMain = { [openWindow] in openWindow(id: "main") }
        CommandGroup(after: .appInfo) {
            let found = MacUpdater.shared.offer?.version
            Button(found.map { "Update to \($0)…" } ?? "Check for Updates…") { MacUpdater.shared.open() }
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { MacWindows.shared.open() }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("Add…") { route?.add() }.keyboardShortcut("n").disabled(!mayAdd(to: route?.place.project))
            Button("New Project") { route?.show(.newProject) }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(!mayAdd(to: nil))
            Button("New Window") { openWindow(id: "main") }.keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Open Link…") { front?.openLink() }.keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .sidebar) {
            Button("Search…") { route?.searching = true }.keyboardShortcut("k")
            Divider()
            // The words of the bar: ⌘1 is the first of what is open.
            ForEach(Array((places ?? []).prefix(9).enumerated()), id: \.offset) { index, name in
                Button(name) { choose(index) }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
            if inProject == true {
                Button("Zoom In") { route?.look(.closer) }.keyboardShortcut("+")
                Button("Zoom Out") { route?.look(.farther) }.keyboardShortcut("-")
                Button("Actual Size") { route?.look(.actual) }.keyboardShortcut("0")
                Button("Show Everything") { route?.look(.all) }.keyboardShortcut("0", modifiers: [.command, .shift])
                Divider()
            }
            Button("Refresh", action: refresh)
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
        }
        CommandMenu("Go") {
            Button("Back") { route?.back() }.keyboardShortcut("[")
            Button("Forward") { route?.forward() }.keyboardShortcut("]")
            Button("One Step Back") { route?.farther() }.keyboardShortcut(.upArrow)
            Divider()
            Button("Projects") { route?.home() }.keyboardShortcut("p", modifiers: [.command, .shift])
            Button("Servers") { route?.home(.servers) }.disabled(front?.session?.isAdmin == false)
            let favorites = (front?.model?.projects ?? []).filter { $0.favorite == true }.sorted { $0.name < $1.name }
            if !favorites.isEmpty {
                Divider()
                Section("Favorites") {
                    ForEach(favorites) { project in Button(project.name) { route?.open(project: project.id) } }
                }
            }
        }
        CommandMenu("Service") {
            ForEach(actions ?? []) { item in
                if item.action.danger, item.action != actions?.first?.action { Divider() }
                Button(item.label) { perform(item.action) }.keyboardShortcut(item.action == .redeploy ? KeyboardShortcut("r") : nil)
            }
            if (actions ?? []).isEmpty { Button("No Service Open") {}.disabled(true) }
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { route?.showingShortcuts = true }.keyboardShortcut("/")
            Divider()
            Link("Servera Documentation", destination: URL(string: "https://servera.build/docs")!)
            Link("Help and Support", destination: AppLinks.support)
            Link("Privacy Policy", destination: AppLinks.privacy)
        }
    }

    private func mayAdd(to project: UUID?) -> Bool {
        guard let session = front?.session, let model = front?.model else { return true }
        return AddSurface.mayAdd(project.map(model.open), session, model)
    }

    private func refresh() {
        guard let model = front?.model else { return }
        let project = route?.place.project.map(model.open)
        Task {
            async let projects: Void = model.load()
            async let needs: Void = model.loadNeeds()
            async let open: Void? = project?.load()
            _ = await (projects, needs, open)
        }
    }

    private func perform(_ action: ServiceAction) {
        guard let front, let route = front.route, let toasts = front.toasts, let id = route.place.project,
              let project = front.model?.open(id), let item = project.item(route.place.service) else { return }
        Task { do { try await project.perform(action, on: item, route: route, toasts: toasts) } catch { toasts.fail(error) } }
    }

    private func choose(_ index: Int) {
        guard let front, let route = front.route, let session = front.session, let model = front.model,
              let places = Places(route.place, route: route, session: session, model: model), places.words.indices.contains(index) else { return }
        places.choose(places.words[index].id)
    }
}

/// The keys, in the window (Help › Keyboard Shortcuts).
struct ShortcutsDialog: View {
    private let keys: [(does: String, keys: [String])] = [
        ("Search", ["⌘", "K"]), ("Add", ["⌘", "N"]), ("New project", ["⇧", "⌘", "N"]),
        ("Go to a place in the bar", ["⌘", "1–9"]), ("Step back", ["Esc"]),
        ("Zoom the map", ["⌘", "+ −"]), ("Show everything on the map", ["⇧", "⌘", "0"]),
        ("Deploy changes", ["⇧", "↩"]), ("Search this page", ["/"]), ("Run a query", ["⌘", "↩"]),
        ("Show these shortcuts", ["⌘", "/"]),
    ]

    var body: some View {
        DialogFrame("Keyboard Shortcuts") {
            VStack(spacing: 0) {
                ForEach(keys, id: \.does) { line in
                    HStack(spacing: 4) {
                        Text(line.does).type(.body).foregroundStyle(.fg)
                        Spacer(minLength: 16)
                        ForEach(line.keys, id: \.self) { key in
                            Text(key).type(.caption, .medium).foregroundStyle(.fgMuted)
                                .padding(.horizontal, 6)
                                .frame(minWidth: 24, minHeight: 24)
                                .background(.surface2, in: .rect(cornerRadius: 6, style: .continuous))
                        }
                    }
                    .frame(height: 36)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, -4)
        }
    }
}
