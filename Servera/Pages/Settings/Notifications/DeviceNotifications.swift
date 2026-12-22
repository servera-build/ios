import SwiftUI
import UserNotifications

/// Whether this installation's notifications come to this device (ADR 0077, 0082), and which. Each
/// is sealed to a key only this device holds; what carries it reads nothing.
struct DeviceNotifications: View {
    /// Nothing else is on the page.
    let alone: Bool
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var model
    @Environment(Toasts.self) private var toasts
    @Environment(\.scenePhase) private var phase
    @State private var settings: PhoneNotifications?
    @State private var asked = false
    @State private var on = false
    @State private var working = false
    /// The system has the last word: whether it lets Servera notify at all.
    @State private var refused = false
    /// It was asked for and refused: allowed there, it goes on by itself.
    @State private var wanted = false
    @State private var choosing = false

    #if os(macOS)
    private static let device = "Mac"
    private static let place = "System Settings"
    #else
    private static let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    private static let place = "Settings"
    #endif

    private var installation: Installation { session.installation }
    /// An app built without a relay has no way to be told; what is on can always be turned off.
    private var possible: Bool { settings != nil && (model.push.relay != nil || on) }

    var body: some View {
        Group {
            if possible {
                Pane {
                    if refused, on || wanted {
                        Row("Notifications on this \(Self.device)", note: "Not allowed in \(Self.place)", tone: .warning, stacks: true, trail: {
                            Button("Open \(Self.place)", action: openSystem).buttonStyle(.pill(.secondary, .small))
                        })
                    } else {
                        Row("Notifications on this \(Self.device)", trail: {
                            if working { Spinner().foregroundStyle(.fgMuted) }
                            Toggle(isOn: Binding(get: { on || working }, set: { value in Task { await turn(value) } })) { EmptyView() }
                                .toggleStyle(.design).disabled(working).accessibilityLabel("Notifications on this \(Self.device)")
                        })
                    }
                    if on, let settings { Row("What it gets", value: count(settings)) { choosing = true } }
                }
                .animation(.panel, value: on)
            } else if alone, asked {
                Pane { EmptyRow("An administrator chooses who is told") }
            } else if !asked, alone || model.push.relay != nil {
                SkeletonRows(1)
            }
        }
        .task(id: installation.id) { await load() }
        .onChange(of: phase) { if phase == .active, asked { Task { await returned() } } }
        .dialog(isPresented: $choosing) {
            if let settings { DeviceEvents(device: Self.device, settings: settings, groups: groups(settings), set: set) }
        }
    }

    // MARK: What it gets

    /// What happens to servers is told to the installation's administrators only.
    private func groups(_ settings: PhoneNotifications) -> [(name: String, events: [PhoneNotifications.Event])] {
        settings.catalog.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
            .filter { $0 != "Servers" || settings.admin }
            .map { name in (name, settings.catalog.filter { $0.group == name }) }
    }

    private func count(_ settings: PhoneNotifications) -> String {
        let every = groups(settings).flatMap(\.events)
        let chosen = every.filter { settings.events.contains($0.type) }.count
        return chosen == every.count ? "Everything" : chosen == 0 ? "Nothing" : "\(chosen) of \(every.count) events"
    }

    // MARK: Calls

    private func load() async {
        if let now: PhoneNotifications = try? await installation.client().get("/devices/current/notifications") {
            settings = now
            on = now.enabled && model.push.isOn(installation.id)
        }
        await look()
        asked = true
    }

    private func look() async { refused = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied }

    private func returned() async {
        await look()
        if wanted, !refused { await turn(true) }
    }

    private func turn(_ value: Bool) async {
        working = true
        defer { working = false }
        wanted = value
        if value {
            do {
                var now = try await model.push.turnOn(installation)
                #if os(macOS)
                // The Mac says when a deployment went live, too, unless that is turned off.
                let live = "deployment.succeeded"
                if !now.events.contains(live) { now = try await model.push.update(installation, events: now.events + [live]) }
                #endif
                settings = now
                on = true
                wanted = false
            } catch {
                if (error as? PushRegistry.Failure) == .denied { refused = true } else {
                    wanted = false
                    toasts.fail(error)
                }
            }
        } else {
            await model.push.turnOff(installation)
            on = false
            await load()
        }
    }

    private func set(_ types: [String], _ value: Bool) async {
        guard let before = settings else { return }
        let events = before.events.filter { !types.contains($0) } + (value ? types : [])
        // Shown at once; the installation's answer settles it.
        settings = PhoneNotifications(enabled: before.enabled, events: events, projects: before.projects, catalog: before.catalog, admin: before.admin)
        do { settings = try await model.push.update(installation, events: events) } catch {
            settings = before
            toasts.fail(error)
        }
    }

    private func openSystem() {
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}

/// Every kind of event with its switch, and a test on the way they all come.
private struct DeviceEvents: View {
    let device: String
    let settings: PhoneNotifications
    let groups: [(name: String, events: [PhoneNotifications.Event])]
    let set: ([String], Bool) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DialogFrame("What this \(device) gets") {
            DialogList(cap: 480) { list }
        } footer: {
            WorkButton("Send a Test", done: "Sent") { try await session.client.post("/devices/current/notifications/test") }
            Button("Done") { dismiss() }.modifier(MainDialogButton(leaves: true))
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(groups, id: \.name) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.name).type(.caption, .medium).foregroundStyle(.fgSubtle).accessibilityAddTraits(.isHeader)
                    ForEach(group.events) { event in
                        Toggle(isOn: Binding(get: { settings.events.contains(event.type) }, set: { value in Task { await set([event.type], value) } })) {
                            Text(event.label).type(.body, .medium).foregroundStyle(.fg).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.design)
                        .frame(minHeight: 40)
                        .help(event.description)
                        .accessibilityHint(event.description)
                    }
                }
            }
        }
    }
}
