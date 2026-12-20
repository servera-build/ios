import SwiftUI

/// Settings → Profile & security (AccountSection.tsx, DevicesCard.tsx): who you are, how you sign
/// in, where you are signed in, and the phones paired with the account. The server lets only a
/// dashboard session change how an account signs in (and read its sessions), so those actions open
/// the dashboard; the phones are managed here.
struct SetAccountPane: View {
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var model
    @State private var devices: Loadable<[SetDevice]> = .loading
    @State private var unpairing: SetDevice?
    @State private var dashboard: SetDashboardOnly?
    @State private var toast: Toast?

    var body: some View {
        SetPaneBody(pane: .account) {
            profile
            security
            sessions
            phones
        }
        .refreshable { await load() }
        .task { await load() }
        .dashboardOnly($dashboard)
        .toast($toast)
    }

    // MARK: Profile

    private var profile: some View {
        let user = session.user
        return CardList {
            #if os(macOS)
            // SettingRow: the avatar, what the name is for, the name and how to change it.
            HStack(spacing: 24) {
                HStack(spacing: 14) {
                    SetAvatarPicker(name: (user?.name).flatMap { $0.isEmpty ? nil : $0 } ?? user?.email ?? "?", size: 48)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Name").ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
                        Text("What the people in your workspaces see, on members and invitations.")
                            .ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(user?.name ?? "").ds(DS.Text.body).foregroundStyle(DS.fg).lineLimit(1)
                SmallButton(title: "Change") { dashboard = SetDashboardOnly(title: "Change Your Name", pane: "account") }
            }
            .padding(.horizontal, KitInset.row)
            .padding(.vertical, KitInset.settingRow)
            #else
            HStack(spacing: 14) {
                SetAvatarPicker(name: (user?.name).flatMap { $0.isEmpty ? nil : $0 } ?? user?.email ?? "?", size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Name").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                    Text(user?.name ?? " ").font(.ui.body.weight(.medium)).foregroundStyle(Theme.fg)
                    Text("What the people in your workspaces see, on members and invitations.")
                        .font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                SmallButton(title: "Change") { dashboard = SetDashboardOnly(title: "Change Your Name", pane: "account") }
            }
            .padding(.horizontal, KitInset.row)
            .padding(.vertical, KitInset.settingRow)
            #endif
            FormRow(label: "Email", detail: "You sign in with it. Ask the installation's administrator to change it.") {
                Text(user?.email ?? "").font(.ui.subheadline).foregroundStyle(Theme.fgMuted).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    // MARK: Security

    private var security: some View {
        let on = session.user?.twoStep == true
        return SetSection("Security") {
            CardList {
                KitStack {
                    VStack(alignment: .leading, spacing: KitInset.centered ? 4 : 3) {
                        HStack(spacing: 10) {
                            Text("Two-step sign-in").font(KitInset.centered ? .system(size: 14, weight: .semibold) : .ui.subheadline).foregroundStyle(Theme.fg)
                            HStack(spacing: 5) {
                                SetDot(tone: on ? Theme.success : Theme.warning)
                                Text(on ? "On" : "Off").font(.ui.caption).foregroundStyle(on ? Theme.success : Theme.warning)
                            }
                        }
                        if !on {
                            Text("A password alone signs in. Add a code from an authenticator app on your phone (1Password, Google Authenticator, Authy…).")
                                .font(KitInset.centered ? .ui.subheadline : .ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: KitInset.centered ? .infinity : nil, alignment: .leading)
                    HStack(spacing: 8) {
                        if on {
                            SmallButton(title: "New Recovery Codes") { dashboard = SetDashboardOnly(title: "New Recovery Codes", pane: "account") }
                            Button("Turn Off") { dashboard = SetDashboardOnly(title: "Turn Off Two-Step Sign-In", pane: "account") }
                                .font(.ui.subheadline.weight(.medium))
                                .foregroundStyle(Theme.fgMuted)
                                .padding(.horizontal, 6)
                        } else {
                            SmallButton(title: "Set Up", primary: true) { dashboard = SetDashboardOnly(title: "Set Up Two-Step Sign-In", pane: "account") }
                        }
                    }
                }
                .padding(.horizontal, KitInset.row)
                .padding(.vertical, KitInset.settingRow)
                FormRow(label: "Password", detail: "At least 12 characters. Changing it signs you out everywhere but here.") {
                    SmallButton(title: "Change Password") { dashboard = SetDashboardOnly(title: "Change Password", pane: "account") }
                }
            }
        }
    }

    // MARK: Sessions

    private var sessions: some View {
        SetSection("Sessions",
                   info: "Browsers signed in to this installation. Signing in from the command line makes an API token instead, listed under API Tokens.") {
            CardList {
                FormRow(label: "Browsers signed in", detail: "Listed, and signed out one by one or everywhere else, in the dashboard.") {
                    SmallButton(title: "Open", systemImage: "arrow.up.right") {
                        dashboard = SetDashboardOnly(title: "Sessions", pane: "account")
                    }
                }
            }
        }
    }

    // MARK: Apps

    /// The apps paired with the account, on an iPhone, an iPad or a Mac (DevicesCard.tsx).
    private var phones: some View {
        SetSection(title: "Apps", count: devices.value.flatMap { $0.isEmpty ? nil : $0.count },
                   info: "The Servera app on your iPhone or Mac. Each signs in on its own, and stops the moment you unpair it.") {
            SmallButton(title: "Connect an App") { dashboard = SetDashboardOnly(title: "Connect an App", pane: "account") }
        } content: {
            LoadableView(state: devices, skeletonRows: 1, retry: load) { list in
                CardList {
                    if list.isEmpty { EmptyRow(text: "No app yet.") }
                    ForEach(sorted(list)) { d in deviceRow(d) }
                }
            }
        }
    }

    /// This device first, then the others as the server lists them (newest first).
    private func sorted(_ list: [SetDevice]) -> [SetDevice] {
        list.filter { $0.id == session.installation.deviceID } + list.filter { $0.id != session.installation.deviceID }
    }

    private func deviceRow(_ d: SetDevice) -> some View {
        let mine = d.id == session.installation.deviceID
        let kind = Self.kind(of: d)
        let used = mine ? nil : d.lastUsedAt.map { "Active \(setRelative($0))" } ?? "Not used yet"
        let detail = [d.model, "paired \(setRelative(d.createdAt))"].filter { !$0.isEmpty }.joined(separator: " · ") + (used.map { "\n\($0)" } ?? "")
        return SetItemRow(title: d.name, detail: detail) {
            SetMark(name: kind == "Mac" ? "laptopcomputer" : "iphone", size: 18, tone: Theme.fgMuted)
        } trailing: {
            if mine { SetStateLabel(text: "This \(kind)", tone: Theme.success) }
            SetMoreMenu(label: "More for \(d.name)") {
                Button(mine ? "Unpair This \(kind)…" : "Unpair…", systemImage: "iphone.slash", role: .destructive) { unpairing = d }
            }
        }
        .accessibilityIdentifier(mine ? "device-this" : "device-\(d.id.uuidString)")
        .setConfirm($unpairing, id: d.id, title: "Unpair \(d.name)?", action: "Unpair",
                    message: mine ? "This app signs out of \(session.installation.title) at once. You can connect it again with a new code."
                        : "The app on it signs out at once. You can connect it again with a new code.") {
            Task { await unpair(d) }
        }
    }

    /// What an app runs on, from the model it paired with (Mac15,14, iPad17,2, iPhone19,4).
    private static func kind(of d: SetDevice) -> String {
        if d.model.hasPrefix("Mac") || d.model.hasPrefix("iMac") { return "Mac" }
        return d.model.hasPrefix("iPad") ? "iPad" : "iPhone"
    }

    private func load() async {
        devices = setApply(await setFetch(session.client, "/account/devices"), to: devices)
        await session.load()
    }

    private func unpair(_ d: SetDevice) async {
        if d.id == session.installation.deviceID {
            await model.unpair(session.installation)
            return
        }
        do {
            try await session.client.delete("/account/devices/\(d.id.uuidString)")
            toast = Toast(text: "\(d.name) unpaired")
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}
