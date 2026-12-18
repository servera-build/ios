import SwiftUI
import UserNotifications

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
