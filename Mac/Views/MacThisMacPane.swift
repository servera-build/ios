import SwiftUI
import UserNotifications

/// What the Settings window shows: one of the dashboard's panes, or this Mac's own.
enum MacSettingsItem: Hashable {
    case pane(SetPane)
    case thisMac
}

extension OpenWindowAction {
    /// Brings the Settings window forward, opening it if it is closed.
    func settings() {
        NSApp.activate()
        callAsFunction(id: MacSettingsWindow.id)
    }
}

/// The pane a screen asked Settings to open on.
@MainActor
@Observable
final class MacSettingsState {
    static let shared = MacSettingsState()
    var pane: MacSettingsItem?
}

/// The Mac's Settings window (⌘,): the dashboard's Settings panes for the installation in view,
/// grouped as the dashboard groups them, and this Mac's notifications and installations.
struct MacSettingsWindow: View {
    static let id = "settings"
    @Environment(AppModel.self) private var model

    init() {
        #if DEBUG
        if let name = MacDebug.settings {
            MacSettingsState.shared.pane = name == "thisMac" ? .thisMac : SetPane(rawValue: name).map(MacSettingsItem.pane)
        }
        #endif
    }

    var body: some View {
        Group {
            if let installation = model.current {
                MacInstallationScope(installation: installation) {
                    MacSettingsContent()
                }
                .id(installation.id)
            } else {
                MacThisMacPane()
            }
        }
        .frame(minWidth: 820, minHeight: 560)
    }
}

private struct MacSettingsContent: View {
    @Environment(Session.self) private var session
    @State private var state = MacSettingsState.shared

    /// The phone's notifications are the iPhone's; the Mac has its own pane.
    private var panes: [SetPane] { SetPane.visible(in: session).filter { $0 != .phone } }

    var body: some View {
        NavigationSplitView {
            List(selection: $state.pane) {
                ForEach(SetPane.Group.allCases, id: \.self) { group in
                    let items = panes.filter { $0.group == group }
                    if !items.isEmpty {
                        Section(group == .workspace ? (session.workspace.map { "Workspace · \($0.name)" } ?? group.rawValue) : group.rawValue) {
                            ForEach(items) { pane in
                                MacSettingsLabel(title: pane.title, icon: pane.icon).tag(MacSettingsItem.pane(pane))
                            }
                        }
                    }
                }
                Section("This Mac") {
                    MacSettingsLabel(title: "Notifications", icon: "bell.badge").tag(MacSettingsItem.thisMac)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
        } detail: {
            NavigationStack {
                switch state.pane ?? panes.first.map(MacSettingsItem.pane) ?? .thisMac {
                case .pane(let pane):
                    SetPaneView(pane: pane).id(pane)
                case .thisMac:
                    MacThisMacPane()
                }
            }
        }
        .navigationTitle("Settings")
    }
}

/// This Mac's own settings: which notifications it shows, and the installations it is paired with.
struct MacThisMacPane: View {
    @Environment(AppModel.self) private var model
    @State private var notifier = LiveNotifier.shared
    @State private var unpairing: Installation?

    var body: some View {
        PaneScroll {
            PaneSection("Notifications") {
                CardList {
                    ToggleRow(label: "A deploy goes live", isOn: $notifier.notifyDeploys)
                    ToggleRow(label: "A deploy fails or a service crashes", isOn: $notifier.notifyFailures)
                    FormRow(label: "On this Mac") {
                        switch notifier.authorization {
                        case .authorized, .provisional:
                            Text("Allowed").foregroundStyle(Theme.fgMuted)
                        case .denied:
                            Button("Open System Settings") {
                                NSWorkspace.shared.open(URL(string: UIApplication.openNotificationSettingsURLString)!)
                            }
                        default:
                            Button("Allow") { Task { await notifier.ask() } }
                        }
                    }
                }
            }
            PaneSection("Appearance") {
                CardList {
                    FormRow(label: "Look") {
                        Picker("Look", selection: Binding(get: { MacAppearance.current }, set: { MacAppearance.current = $0 })) {
                            ForEach(MacAppearance.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            PaneSection("Installations") {
                CardList {
                    if model.installations.isEmpty {
                        EmptyRow(text: "None yet")
                    }
                    ForEach(model.installations) { installation in
                        FormRow(label: installation.title) {
                            HStack(spacing: 12) {
                                Text(installation.userEmail).foregroundStyle(Theme.fgMuted).lineLimit(1)
                                Button(installation.isDemo ? "Leave" : "Unpair", role: .destructive) { unpairing = installation }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("This Mac")
        .background(Theme.bg)
        .task { await notifier.refreshAuthorization() }
        .confirmationDialog("Unpair from \(unpairing?.title ?? "")?", isPresented: Binding(present: $unpairing), titleVisibility: .visible) {
            Button("Unpair", role: .destructive) {
                if let unpairing { Task { await model.unpair(unpairing) } }
            }
        } message: {
            Text("Its token stops working at once. Sign in again to connect this Mac.")
        }
    }
}

/// A pane in the list: its icon bare and quiet, as the dashboard's side list draws it.
private struct MacSettingsLabel: View {
    let title: String
    let icon: String

    var body: some View {
        Label {
            Text(title).foregroundStyle(Theme.fg)
        } icon: {
            Image(systemName: icon).foregroundStyle(Theme.fgMuted)
        }
    }
}
