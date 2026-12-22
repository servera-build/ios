import SwiftUI

/// Every browser and app signed in as you: this one first, each with its Sign Out.
struct SignedInPane: View {
    let security: AccountSecurity
    let devices: [SetDevice]
    let reload: () async -> Void
    @Environment(AppModel.self) private var app
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @State private var all = false
    @State private var leaving = Set<String>()
    @State private var open: Opened?
    @State private var fresh: String?

    private enum Opened: String, Identifiable {
        case connect, others, this
        var id: Self { self }
    }

    private static let first = 5

    var body: some View {
        let list = SignedIn.all(security.sessions, devices, this: session.installation.deviceID)
        let others = list.count { !$0.current }
        let shown = all || list.count <= Self.first + 1 ? list : Array(list.prefix(Self.first))
        Pane("Where you are signed in") {
            ForEach(shown) { place in
                NamedRow(place.name, value: value(place), at: place.lastSeen) {
                    RowLead { Icon(place.shape == .laptop ? .laptop : place.shape == .tablet ? .tablet : .smartphone, size: 20) }
                } trail: {
                    FactsMenu("More for \(place.name)", facts: place.facts) {
                        if place.current {
                            Button("Sign Out Everywhere Else…") { open = .others }.disabled(others == 0)
                            Button("Sign Out…") { open = .this }
                        } else {
                            Button("Sign Out") { Task { await end(place) } }.disabled(leaving.contains(place.id))
                        }
                    }
                }
                .fresh(fresh == place.id)
            }
            if shown.count < list.count {
                ListAction("Show \(list.count - shown.count) More", .chevronDown) { withAnimation(.panel) { all = true } }
            }
            // A private installation answers on its own computer only: a phone would not find it.
            if session.installation.local != nil {
                EmptyRow("Another device can connect once this installation is published")
            } else {
                ListAction("Connect iPhone or Mac", .plus) { open = .connect }
            }
        }
        .dialog(item: $open, size: .small) { which in
            switch which {
            case .connect:
                ConnectAppDialog(before: Set(devices.map(\.id))) { arrived in
                    fresh = arrived.id.uuidString
                    open = nil
                    Task { await reload() }
                }
            case .others:
                QuestionFrame("Sign Out Everywhere Else?",
                              text: "\(Format.plural(others, "other browser or app is", "other browsers and apps are")) signed out. Agents and tokens keep working.",
                              action: "Sign Out", danger: false) {
                    do {
                        try await session.client.delete("/me/sessions/others")
                        for device in devices where device.id != session.installation.deviceID { try await session.client.delete("/account/devices/\(device.id.uuidString)") }
                    } catch {
                        await reload()
                        throw error
                    }
                    open = nil
                    await reload()
                }
            case .this:
                QuestionFrame("Sign Out of \(session.installation.title)?", text: "Your projects keep running.", action: "Sign Out", danger: false) {
                    open = nil
                    await app.unpair(session.installation)
                }
            }
        }
    }

    private func value(_ place: SignedIn) -> String {
        if place.current { return "This device" }
        if leaving.contains(place.id) { return "Signing out…" }
        return place.lastSeen.map { Format.ago($0) } ?? "Not used yet"
    }

    private func end(_ place: SignedIn) async {
        leaving.insert(place.id)
        defer { leaving.remove(place.id) }
        do {
            try await session.client.delete(place.isApp ? "/account/devices/\(place.id)" : "/me/sessions/\(place.id)")
            await reload()
        } catch { toasts.fail(error) }
    }
}
