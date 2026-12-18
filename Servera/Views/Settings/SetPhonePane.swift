import SwiftUI
import UserNotifications

/// Settings → Phone notifications (ADR 0077): whether this phone gets this installation's
/// notifications, which ones, and a test. The installation seals each one to a key only this phone
/// holds; the relay and Apple carry ciphertext.
struct SetPhonePane: View {
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var state: Loadable<PhoneNotifications> = .loading
    @State private var on = false
    @State private var busy = false
    @State private var problem: String?
    @State private var denied = false
    @State private var testing = false
    @State private var toast: Toast?

    private var installation: Installation { session.installation }

    var body: some View {
        SetPaneBody(pane: .phone) {
            LoadableView(state: state, skeletonRows: 3, retry: load) { settings in
                VStack(alignment: .leading, spacing: 26) {
                    main(settings)
                    if on { events(settings) }
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .toast($toast)
    }

    // MARK: On and off

    private func main(_ settings: PhoneNotifications) -> some View {
        CardList {
            ToggleRow(label: "Notifications", detail: on ? nil : "Failed deploys, crashes, offline servers and the rest you choose.",
                      isOn: Binding(get: { on }, set: { value in Task { await turn(value) } }),
                      // Without a relay it cannot be turned on; it can always be turned off.
                      disabled: busy || (model.push.relay == nil && !on))
                .accessibilityIdentifier("phone-notifications")
            if model.push.relay == nil && !on {
                note("This build of the app has no notification relay.")
            } else if let problem {
                VStack(alignment: .leading, spacing: 10) {
                    Text(problem).font(.ui.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                    if denied {
                        SmallButton(title: "Open iOS Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KitInset.row)
                .padding(.vertical, 12)
            }
            if on {
                FormRow(label: "Send a test", detail: "Through the relay, as every notification goes.") {
                    SmallButton(title: "Send", systemImage: "paperplane", busy: testing) { Task { await test() } }
                        .accessibilityIdentifier("phone-notifications-test")
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, KitInset.row)
            .padding(.vertical, 12)
    }

    // MARK: Events

    private func events(_ settings: PhoneNotifications) -> some View {
        let groups = settings.catalog.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
            .filter { $0 != "Servers" || settings.admin }
        return VStack(alignment: .leading, spacing: 26) {
            ForEach(groups, id: \.self) { group in
                SetSection(group) {
                    CardList {
                        ForEach(settings.catalog.filter { $0.group == group }) { event in
                            ToggleRow(label: event.label, detail: event.description,
                                      isOn: Binding(get: { settings.events.contains(event.type) },
                                                    set: { value in Task { await set(event.type, value, in: settings) } }),
                                      disabled: busy)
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
            state = .failed(error.localizedDescription)
        }
    }

    private func turn(_ value: Bool) async {
        busy = true
        problem = nil
        denied = false
        defer { busy = false }
        if value {
            do {
                let settings = try await model.push.turnOn(installation)
                on = true
                withAnimation(.snappy) { state = .loaded(settings) }
            } catch {
                denied = (error as? PushRegistry.Failure) == .denied
                problem = error.localizedDescription
            }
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
