import SwiftUI

/// Settings → Profile & security (AccountSection.tsx, DevicesCard.tsx): who you are, how you sign
/// in, where you are signed in, and the apps paired with the account. On the Mac all of it is done
/// here, confirming the password where the installation asks (ADR 0079, `MacAccountSecurity.swift`);
/// the iPhone 1.0 opens the dashboard for the name, how the account signs in and its sessions.
struct SetAccountPane: View {
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var model
    @State private var devices: Loadable<[SetDevice]> = .loading
    @State private var unpairing: SetDevice?
    @State private var dashboard: SetDashboardOnly?
    @State private var toast: Toast?
    #if os(macOS)
    @State private var accountSecurity: Loadable<MacAccountSecurity> = .loading
    @State private var gate = MacIdentityGate()
    @State private var changingPassword = false
    @State private var pairing: MacPairing?
    @State private var connectingApp = false
    #endif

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
        #if os(macOS)
        .macConfirmIdentity(gate, twoStep: accountSecurity.value?.twoStep ?? session.user?.twoStep == true, client: session.client)
        .dsDialog(isPresented: $changingPassword) {
            MacChangePasswordDialog(twoStep: accountSecurity.value?.twoStep ?? session.user?.twoStep == true) {
                changingPassword = false
            } changed: {
                changingPassword = false
                toast = Toast(text: "Password changed. Your browser sessions were signed out.")
                Task { await load() }
            }
        }
        #if DEBUG
        // -macAccountPreview pairing: the Connect an App dialog with a made-up code.
        .task {
            if UserDefaults.standard.string(forKey: "macAccountPreview") == "pairing" {
                try? await Task.sleep(for: .seconds(1))
                pairing = MacPairing(link: "servera://pair?code=preview&id=0&url=http%3A%2F%2Fservera.localhost", expiresAt: .now.addingTimeInterval(120))
            }
        }
        #endif
        .dsDialog(item: $pairing) { first in
            MacConnectAppDialog(first: first, known: devices.value?.map(\.id) ?? []) { device in
                pairing = nil
                toast = Toast(text: "\(device.name) connected")
                Task { await load() }
            }
        }
        #endif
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
                MacNameField(toast: $toast)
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
        #if os(macOS)
        SetSection("Security") {
            CardList {
                MacTwoStepRow(security: accountSecurity.value, gate: gate, changed: load, toast: $toast)
                FormRow(label: "Password", detail: "At least 12 characters. Changing it signs you out everywhere but here.") {
                    SmallButton(title: "Change Password") { changingPassword = true }
                }
            }
        }
        #else
        iosSecurity
        #endif
    }

    private var iosSecurity: some View {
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
        #if os(macOS)
        MacSessionsSection(security: accountSecurity, retry: load, changed: load, toast: $toast)
        #else
        iosSessions
        #endif
    }

    private var iosSessions: some View {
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
            #if os(macOS)
            SmallButton(title: "Connect an App", busy: connectingApp) { connectApp() }
                .disabled(session.installation.isPrivate)
                .dsTooltip(session.installation.isPrivate ? "An app can connect once this installation is published." : nil)
            #else
            SmallButton(title: "Connect an App") { dashboard = SetDashboardOnly(title: "Connect an App", pane: "account") }
            #endif
        } content: {
            LoadableView(state: devices, skeletonRows: 1, retry: load) { list in
                CardList {
                    if list.isEmpty { OldEmptyRow(text: "No app yet.") }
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
        let detail = [d.model, "paired \(setRelative(d.createdAt))", d.notifications == true ? "notifications on" : ""].filter { !$0.isEmpty }.joined(separator: " · ") + (used.map { "\n\($0)" } ?? "")
        return SetItemRow(title: d.name, detail: detail) {
            SetMark(name: kind == "Mac" ? "laptopcomputer" : "iphone", size: 18, tone: Theme.fgMuted)
        } trailing: {
            if mine { SetStateLabel(text: "This \(kind)", tone: Theme.success) }
            SetMoreMenu(label: "More for \(d.name)") {
                Button(mine ? "Unpair This \(kind)…" : "Unpair…", systemImage: kind == "Mac" ? "laptopcomputer.slash" : "iphone.slash",
                       role: .destructive) { unpairing = d }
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
        #if os(macOS)
        accountSecurity = setApply(await setFetch(session.client, "/me/security"), to: accountSecurity)
        #endif
        await session.load()
    }

    #if os(macOS)
    /// The first code, after the password is confirmed when the installation asks; then the dialog.
    private func connectApp() {
        connectingApp = true
        Task {
            await gate.run("Connecting an app", failed: { toast = Toast(text: $0.localizedDescription, failed: true) }) {
                pairing = try await session.client.call("POST", "/account/devices/pairing")
            }
            connectingApp = false
        }
    }
    #endif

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
