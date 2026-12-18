import SwiftUI

/// Settings → Profile & security (AccountSection.tsx, DevicesCard.tsx): who you are, two-step
/// sign-in, the password, the identity providers the account is connected to, where you are signed
/// in, and the apps paired with the account. What changes how the account signs in asks for the
/// password first (IdentityGate, ADR 0079).
struct SetAccountPane: View {
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var model
    @Environment(IdentityGate.self) private var gate
    @Environment(\.openURL) private var openURL
    @State private var security: Loadable<SetAccountSecurity> = .loading
    @State private var devices: Loadable<[SetDevice]> = .loading
    @State private var name: String?
    @State private var savingName = false
    @State private var savedName = false
    @State private var setup: SetTwoStepSetup?
    @State private var settingUp = false
    @State private var setupError: String?
    @State private var codes: [String]?
    @State private var twoStepAction: SetTwoStepAction?
    @State private var changingPassword = false
    @State private var signingOut: String?
    @State private var confirmOthers = false
    @State private var allSessions = false
    @State private var unpairing: SetDevice?
    @State private var pairing: SetDevicePairing?
    @State private var connecting = false
    @State private var toast: Toast?
    @FocusState private var nameFocused: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Room for a row's state beside it (a Mac, an iPad); a phone puts it under the row's title.
    private var wide: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }

    var body: some View {
        SetPaneBody(pane: .account) {
            profile
            securitySection
            sessionsSection
            apps
        }
        .refreshable { await load() }
        .task { await load() }
        .toast($toast)
        .sheet(item: $twoStepAction) { action in
            SetTwoStepConfirmSheet(action: action) { result in
                twoStepAction = nil
                if let result { codes = result } else { toast = Toast(text: "Two-step sign-in is off. Your other sessions were signed out.") }
                Task { await load() }
            }
            .identityGate()
        }
        .sheet(isPresented: $changingPassword) {
            SetPasswordSheet {
                changingPassword = false
                toast = Toast(text: "Password changed. Your other sessions were signed out.")
                Task { await load() }
            }
            .identityGate()
        }
        .sheet(item: $pairing) { p in
            SetConnectAppSheet(first: p, known: devices.value ?? []) { device in
                pairing = nil
                toast = Toast(text: "\(device.name) connected")
                Task { await loadDevices() }
            }
            .identityGate()
        }
    }

    // MARK: Profile

    private var profile: some View {
        let user = session.user
        let value = name ?? user?.name ?? ""
        let label = VStack(alignment: .leading, spacing: 2) {
            Text("Name").font(.subheadline).foregroundStyle(Theme.fg)
            Text("What the people in your workspaces see, on members and invitations.")
                .font(.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
        }
        return CardList {
            let layout = wide ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            layout {
                HStack(spacing: 14) {
                    SetInitials(name: value.isEmpty ? (user?.email ?? "?") : value, size: 48)
                    label
                }
                if wide { Spacer(minLength: 8) }
                HStack(spacing: 6) {
                    TextField("Name", text: Binding(get: { value }, set: { name = String($0.prefix(80)) }))
                        .textContentType(.name)
                        .autocorrectionDisabled()
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .foregroundStyle(Theme.fg)
                        .focused($nameFocused)
                        .onSubmit { Task { await saveName() } }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: wide ? 220 : .infinity, minHeight: 34)
                        .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                        .accessibilityIdentifier("account-name")
                    Group {
                        if savingName {
                            ProgressView().controlSize(.small)
                        } else if savedName {
                            Image(systemName: "checkmark").foregroundStyle(Theme.success).accessibilityLabel("Saved")
                        }
                    }
                    .frame(width: 16)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .onChange(of: nameFocused) { if !nameFocused { Task { await saveName() } } }
            FormRow(label: "Email", detail: "You sign in with it. Ask the installation's administrator to change it.") {
                Text(user?.email ?? "").font(.subheadline).foregroundStyle(Theme.fgMuted).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    // MARK: Security

    private var securitySection: some View {
        SetSection("Security") {
            CardList {
                twoStepRow
                FormRow(label: "Password", detail: "At least 12 characters. Changing it signs you out everywhere but here.") {
                    SmallButton(title: "Change Password") { changingPassword = true }
                }
                ForEach(security.value?.providers ?? []) { providerRow($0) }
            }
        }
    }

    @ViewBuilder
    private var twoStepRow: some View {
        switch security {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 18)
        case .failed(let message):
            FormRow(label: "Two-step sign-in", detail: message) {
                SmallButton(title: "Try Again") { Task { await load() } }
            }
        case .loaded(let sec):
            if let codes {
                SetRecoveryCodesView(codes: codes, host: session.installation.server.host() ?? "") { self.codes = nil }
                    .padding(16)
            } else if sec.twoStep {
                twoStepOn(sec)
            } else if let setup {
                SetTwoStepEnable(setup: setup) { result in
                    self.setup = nil
                    codes = result
                    Task { await load() }
                }
                .padding(16)
            } else {
                twoStepOff
            }
        }
    }

    private func twoStepTitle(on: Bool) -> some View {
        HStack(spacing: 10) {
            Text("Two-step sign-in").font(.subheadline).foregroundStyle(Theme.fg)
            HStack(spacing: 5) {
                SetDot(tone: on ? Theme.success : Theme.warning)
                Text(on ? "On" : "Off").font(.caption).foregroundStyle(on ? Theme.success : Theme.warning)
            }
        }
    }

    private func twoStepOn(_ sec: SetAccountSecurity) -> some View {
        let low = sec.recoveryCodesLeft <= 3
        let line = (sec.enabledAt.map { "On since \(setRelative($0)) · " } ?? "")
            + "\(sec.recoveryCodesLeft) of 10 recovery codes left" + (low ? ": make new ones before they run out" : "")
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                twoStepTitle(on: true)
                Text(line).font(.caption).foregroundStyle(low ? Theme.warning : Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                SmallButton(title: "New Recovery Codes") { twoStepAction = .codes }
                Button("Turn Off") { twoStepAction = .disable }
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.fgMuted)
                    .padding(.horizontal, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var twoStepOff: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                twoStepTitle(on: false)
                Text(setupError ?? "A password alone signs in. Add a code from an authenticator app on your phone (1Password, Google Authenticator, Authy…).")
                    .font(.caption).foregroundStyle(setupError == nil ? Theme.fgMuted : Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SmallButton(title: "Set Up", primary: true, busy: settingUp) { Task { await startSetup() } }
                .accessibilityIdentifier("two-step-setup")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func providerRow(_ p: SetAccountProvider) -> some View {
        SetItemRow(title: p.name) {
            SetMark(name: p.kind == "github" ? "logo-github" : "key", tone: p.kind == "github" ? Theme.fg : Theme.fgMuted)
        } trailing: {
            if p.connected {
                Label("Connected", systemImage: "checkmark")
                    .font(.subheadline)
                    .foregroundStyle(Theme.fgMuted)
                    .labelStyle(SetConnectedLabel())
            } else {
                // Connecting signs in at the provider from a browser, where the dashboard is.
                SmallButton(title: "Connect", systemImage: "arrow.up.right") {
                    openURL(setDashboardURL(session.installation, pane: "account"))
                }
            }
        }
    }

    // MARK: Sessions

    private var sessionList: [SetAccountSession] {
        (security.value?.sessions ?? []).sorted {
            $0.current != $1.current ? $0.current : $0.lastSeenAt > $1.lastSeenAt
        }
    }

    private var sessionsSection: some View {
        let list = sessionList
        let others = list.filter { !$0.current }.count
        let shown = allSessions ? list : Array(list.prefix(5))
        return SetSection(title: "Sessions", count: list.isEmpty ? nil : list.count,
                          info: "Browsers signed in to this installation. Signing in from the command line makes an API token instead, listed under API Tokens.") {
            if others > 0 {
                SmallButton(title: "Sign Out Everywhere Else") { confirmOthers = true }
                    .confirmationDialog("Sign out everywhere else?", isPresented: $confirmOthers, titleVisibility: .visible) {
                        Button("Sign Out", role: .destructive) { Task { await endSession("others") } }
                    } message: {
                        Text("\(others) other \(others == 1 ? "session ends" : "sessions end"). API tokens and paired apps keep working.")
                    }
            }
        } content: {
            switch security {
            case .loading: ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            case .failed: EmptyView()
            case .loaded:
                CardList {
                    if list.isEmpty { EmptyRow(text: "No browser is signed in.") }
                    ForEach(shown) { sessionRow($0) }
                    if list.count > 5 {
                        Button(allSessions ? "Show fewer" : "Show all \(list.count)") { withAnimation { allSessions.toggle() } }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.fgMuted)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private func sessionRow(_ s: SetAccountSession) -> some View {
        let phone = s.userAgent.contains("iPhone") || s.userAgent.contains("Android")
        let state = s.current ? "This browser" : "Active \(setRelative(s.lastSeenAt))"
        var detail = "\(s.ip.isEmpty ? "unknown address" : s.ip) · signed in \(setRelative(s.createdAt))"
        if !wide, !s.current { detail += "\n" + state }
        return SetItemRow(title: SetBrowser.name(s.userAgent), detail: detail) {
            SetMark(name: phone ? "iphone" : "laptopcomputer", size: 18, tone: Theme.fgMuted)
        } trailing: {
            if wide || s.current { SetStateLabel(text: state, tone: s.current ? Theme.success : Theme.fgSubtle) }
            if !s.current {
                SmallButton(title: "Sign Out", busy: signingOut == s.id) { Task { await endSession(s.id) } }
            }
        }
        .help(s.userAgent)
    }

    // MARK: Apps

    private var apps: some View {
        SetSection(title: "Apps", count: devices.value.flatMap { $0.isEmpty ? nil : $0.count },
                   info: "The Servera app on your iPhone or Mac. Each signs in on its own, and stops the moment you unpair it.") {
            SmallButton(title: "Connect an App", busy: connecting) { Task { await connect() } }
                .accessibilityIdentifier("connect-app")
        } content: {
            LoadableView(state: devices, skeletonRows: 1, retry: loadDevices) { list in
                CardList {
                    if list.isEmpty { EmptyRow(text: "No app yet.") }
                    ForEach(sorted(list)) { d in deviceRow(d) }
                }
            }
        }
    }

    /// This app first, then the others as the server lists them (newest first).
    private func sorted(_ list: [SetDevice]) -> [SetDevice] {
        list.filter { $0.id == session.installation.deviceID } + list.filter { $0.id != session.installation.deviceID }
    }

    private var thisApp: String {
        #if os(macOS)
        "This Mac"
        #else
        "This iPhone"
        #endif
    }

    private func deviceRow(_ d: SetDevice) -> some View {
        let mine = d.id == session.installation.deviceID
        let facts = [d.model, "paired \(setRelative(d.createdAt))", d.notifications == true ? "notifications on" : ""].filter { !$0.isEmpty }
        let used = d.lastUsedAt.map { "Active \(setRelative($0))" } ?? "Not used yet"
        return SetItemRow(title: d.name, detail: facts.joined(separator: " · ") + (wide || mine ? "" : "\n" + used)) {
            SetMark(name: d.isMac ? "laptopcomputer" : "iphone", size: 18, tone: Theme.fgMuted)
        } trailing: {
            if mine {
                SetStateLabel(text: thisApp, tone: Theme.success)
            } else if wide {
                Text(used).font(.caption).foregroundStyle(Theme.fgMuted).lineLimit(1)
            }
            SetMoreMenu(label: "More for \(d.name)") {
                Button(mine ? "Unpair \(thisApp)…" : "Unpair…", systemImage: d.isMac ? "laptopcomputer.slash" : "iphone.slash", role: .destructive) { unpairing = d }
            }
        }
        .accessibilityIdentifier(mine ? "device-this" : "device-\(d.id.uuidString)")
        .setConfirm($unpairing, id: d.id, title: "Unpair \(d.name)?", action: "Unpair",
                    message: mine ? "This app signs out of \(session.installation.title) at once. You can connect it again with a new code."
                        : "The app on it signs out at once. You can connect it again with a new code.") {
            Task { await unpair(d) }
        }
    }

    // MARK: Calls

    private func load() async {
        async let s: Result<SetAccountSecurity, Error> = setFetch(session.client, "/me/security")
        async let d: Result<[SetDevice], Error> = setFetch(session.client, "/account/devices")
        security = setApply(await s, to: security)
        devices = setApply(await d, to: devices)
        await session.load()
    }

    private func loadDevices() async {
        devices = setApply(await setFetch(session.client, "/account/devices"), to: devices)
    }

    private func saveName() async {
        guard let name else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != session.user?.name else {
            self.name = nil
            return
        }
        struct Body: Encodable, Sendable { let name: String }
        savingName = true
        defer { savingName = false }
        do {
            try await session.client.patch("/me", body: Body(name: trimmed))
            await session.load()
            self.name = nil
            savedName = true
            try? await Task.sleep(for: .seconds(1.8))
            savedName = false
        } catch {
            self.name = nil
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func startSetup() async {
        settingUp = true
        setupError = nil
        defer { settingUp = false }
        do {
            setup = try await gate.run { try await session.client.call("POST", "/me/two-step/setup", body: Empty()) }
        } catch where !error.cancelled {
            setupError = error.localizedDescription
        } catch {}
    }

    private func endSession(_ id: String) async {
        signingOut = id
        defer { signingOut = nil }
        do {
            try await session.client.delete("/me/sessions/\(id)")
            toast = Toast(text: id == "others" ? "Signed out everywhere else" : "Session signed out")
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private func connect() async {
        connecting = true
        defer { connecting = false }
        do {
            await loadDevices()
            pairing = try await gate.run { try await session.client.call("POST", "/account/devices/pairing", body: Empty()) }
        } catch where !error.cancelled {
            toast = Toast(text: error.localizedDescription, failed: true)
        } catch {}
    }

    private func unpair(_ d: SetDevice) async {
        if d.id == session.installation.deviceID {
            await model.unpair(session.installation)
            return
        }
        do {
            try await session.client.delete("/account/devices/\(d.id.uuidString)")
            toast = Toast(text: "\(d.name) unpaired")
            await loadDevices()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

/// "✓ Connected": the check in green, the words muted.
private struct SetConnectedLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(Theme.success)
            configuration.title
        }
    }
}

/// "Chrome on macOS" from a user agent (AccountSection.tsx, deviceName).
enum SetBrowser {
    static func name(_ ua: String) -> String {
        if ua.isEmpty { return "Unknown browser" }
        let browser = ua.contains("Edg/") ? "Edge" : ua.contains("Firefox/") ? "Firefox" : ua.contains("Chrome/") ? "Chrome"
            : ua.contains("Safari/") ? "Safari" : ua.contains("curl/") ? "curl" : "A browser"
        let os = ua.contains("iPhone") || ua.contains("iPad") ? "iOS" : ua.contains("Android") ? "Android"
            : ua.contains("Mac OS X") || ua.contains("Macintosh") ? "macOS" : ua.contains("Windows") ? "Windows" : ua.contains("Linux") ? "Linux" : ""
        return os.isEmpty ? browser : "\(browser) on \(os)"
    }
}
