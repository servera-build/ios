import SwiftUI
import UserNotifications

/// This Mac's own settings, in the settings panes' look (SetSection, SetItemRow): which
/// notifications it shows and whether macOS lets it, how it looks, and the installations it is
/// paired with.
struct MacThisMacPane: View {
    @Environment(AppModel.self) private var model
    @State private var unpairing: Installation?
    /// The look, kept where MacAppearance keeps it, so the choice shows as soon as it is made.
    @AppStorage("appearance") private var appearance = MacAppearance.automatic.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            MacNotificationsSettings()
            SetSection("Appearance") {
                CardList {
                    SetItemRow(title: "Look", detail: "Automatic follows macOS.") {
                        EmptyView()
                    } trailing: {
                        DSSegmented(selection: Binding(get: { MacAppearance(rawValue: appearance) ?? .automatic },
                                                       set: { MacAppearance.current = $0; appearance = $0.rawValue }),
                                    options: MacAppearance.allCases.map { ($0, $0.title) })
                            .fixedSize()
                    }
                }
            }
            SetSection("Installations", count: model.installations.count) {
                CardList {
                    if model.installations.isEmpty { EmptyRow(text: "None yet") }
                    ForEach(model.installations) { installation in
                        SetItemRow(title: installation.title, detail: installation.userEmail) {
                            DSIcon(.server, size: 18).foregroundStyle(DS.fgMuted).frame(width: 24)
                        } trailing: {
                            DSButton(installation.isDemo ? "Leave" : "Unpair", variant: .ghost, size: .sm) { unpairing = installation }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsConfirm(isPresented: Binding(get: { unpairing != nil }, set: { if !$0 { unpairing = nil } }),
                   title: "Unpair from \(unpairing?.title ?? "")?",
                   description: "Its token stops working at once. Sign in again to connect this Mac.",
                   confirmLabel: "Unpair", danger: true) {
            if let unpairing { Task { await model.unpair(unpairing) } }
        }
    }

}

/// This Mac's notifications from the installation in view (ADR 0082), as the iPhone gets them
/// (SetPhonePane): through the relay, sealed so only this Mac reads them, delivered even while
/// Servera is closed. Opening the pane asks macOS once and turns them on once; after that the
/// switch is the person's.
struct MacNotificationsSettings: View {
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var model
    @State private var notifier = LiveNotifier.shared
    @State private var state: Loadable<PhoneNotifications> = .loading
    @State private var on = false
    @State private var busy = false
    @State private var problem: String?
    @State private var denied = false
    @State private var testing = false
    @State private var toast: Toast?

    private var installation: Installation { session.installation }
    /// Whether this pane has turned them on by itself for the installation, so it does it once.
    private var offeredKey: String { "push.offered.\(installation.id.uuidString)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            SetSection("Notifications", info: "\(installation.title)'s events, sealed on the installation so only this Mac can read them, delivered by Apple even while Servera is closed.") {
                switch state {
                case .loading:
                    DSSkeletonRows(rows: 2)
                case .failed(let reason):
                    SetProblemNote(summary: reason)
                case .loaded:
                    CardList { main }
                }
            }
            if on, let settings = state.value { events(settings) }
        }
        .task {
            await load()
            await offer()
        }
        .toast($toast)
    }

    // MARK: On and off

    @ViewBuilder
    private var main: some View {
        SetItemRow(title: "Notifications", detail: on ? nil : "Failed deploys, crashes, offline servers and the rest you choose.") {
            EmptyView()
        } trailing: {
            Toggle("Notifications", isOn: Binding(get: { on }, set: { value in Task { await turn(value) } }))
                .toggleStyle(.ds).labelsHidden()
                // Without a relay it cannot be turned on; it can always be turned off.
                .disabled(busy || (model.push.relay == nil && !on))
        }
        if model.push.relay == nil && !on {
            SetItemRow(title: "This build of the app has no notification relay.") { EmptyView() } trailing: { EmptyView() }
        } else if let problem {
            SetItemRow(title: denied ? "Turned off in System Settings" : "Not turned on", detail: problem) {
                DSIcon(.circleExclamationPoint, size: 16).foregroundStyle(DS.danger)
            } trailing: {
                if denied {
                    DSButton("Open System Settings", variant: .outline, size: .sm) {
                        NSWorkspace.shared.open(URL(string: UIApplication.openNotificationSettingsURLString)!)
                    }
                }
            }
        }
        if on {
            SetItemRow(title: "Send a test", detail: "Through the relay, as every notification goes.") {
                EmptyView()
            } trailing: {
                DSButton("Send", variant: .outline, size: .sm, icon: .send, loading: testing) { Task { await test() } }
            }
        }
    }

    // MARK: Events

    private func events(_ settings: PhoneNotifications) -> some View {
        let groups = settings.catalog.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
            .filter { $0 != "Servers" || settings.admin }
        return VStack(alignment: .leading, spacing: 40) {
            ForEach(groups, id: \.self) { group in
                let kinds = settings.catalog.filter { $0.group == group }
                SetSection(group, count: kinds.filter { settings.events.contains($0.type) }.count) {
                    CardList {
                        ForEach(kinds) { event in
                            SetItemRow(title: event.label, detail: event.description) {
                                EmptyView()
                            } trailing: {
                                Toggle(event.label, isOn: Binding(get: { settings.events.contains(event.type) },
                                                                  set: { value in Task { await set(event.type, value, in: settings) } }))
                                    .toggleStyle(.ds).labelsHidden()
                                    .disabled(busy)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Calls

    private func load() async {
        do {
            let settings: PhoneNotifications = try await installation.client().get("/devices/current/notifications")
            on = settings.enabled && model.push.isOn(installation.id)
            state = .loaded(settings)
        } catch {
            if state.value == nil { state = .failed(error.localizedDescription) }
        }
        await notifier.refreshAuthorization()
    }

    /// The first visit: macOS asks whether Servera may notify, then they are turned on with the
    /// installation's defaults. Once only, so a person who turns them off keeps them off.
    private static let deployed = "deployment.succeeded"

    private func offer() async {
        guard !installation.isDemo, model.push.relay != nil, state.value != nil, !on,
              !UserDefaults.standard.bool(forKey: offeredKey) else { return }
        UserDefaults.standard.set(true, forKey: offeredKey)
        await turn(true)
    }

    private func turn(_ value: Bool) async {
        busy = true
        problem = nil
        denied = false
        defer { busy = false }
        if value {
            do {
                var settings = try await model.push.turnOn(installation)
                // The installation's defaults leave out finished deployments; on the Mac, where they
                // used to come from the app itself, they stay on until the person turns them off.
                if !settings.events.contains(Self.deployed) {
                    settings = try await model.push.update(installation, events: settings.events + [Self.deployed])
                }
                on = true
                withAnimation(.snappy) { state = .loaded(settings) }
            } catch {
                denied = (error as? PushRegistry.Failure) == .denied
                problem = error.localizedDescription
            }
            await notifier.refreshAuthorization()
        } else {
            await model.push.turnOff(installation)
            on = false
            await load()
        }
    }

    private func set(_ type: String, _ value: Bool, in settings: PhoneNotifications) async {
        var chosen = settings.events.filter { $0 != type }
        if value { chosen.append(type) }
        // Shown at once; the installation's answer settles it.
        state = .loaded(PhoneNotifications(enabled: settings.enabled, events: chosen, projects: settings.projects,
                                           catalog: settings.catalog, admin: settings.admin))
        do {
            state = .loaded(try await model.push.update(installation, events: chosen))
        } catch {
            state = .loaded(settings)
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        do {
            try await installation.client().post("/devices/current/notifications/test")
            toast = Toast(text: "Sent. It arrives in a few seconds.")
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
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
