import SwiftUI

/// Who you are here, how you sign in, and where you are signed in.
struct YouPane: View {
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide
    @State private var security: AccountSecurity?
    @State private var devices: [SetDevice]?
    @State private var failure: Error?
    @State private var open: Opened?
    @State private var locked = false
    @State private var changed = false

    private enum Opened: String, Identifiable {
        case picture, password, twoStepOn, twoStepOff, codes
        var id: Self { self }
    }

    /// Fewer recovery codes than this, and it is time to make new ones.
    private static let fewCodes = 3

    var body: some View {
        Groups {
            if let user = session.user, security != nil || failure != nil {
                Pane {
                    Row(user.name.isEmpty ? user.email : user.name, lead: PersonPicture(name: user.name.isEmpty ? user.email : user.name, address: user.avatar),
                        note: wide || user.name.isEmpty ? nil : user.email, value: wide && !user.name.isEmpty ? user.email : nil) { open = .picture }
                    if security != nil { signIn(user) }
                    if let failure, (failure as? APIError)?.onlyInDashboard == true {
                        EmptyRow("Your password and second step are in the dashboard") { DashboardButton(pane: "you") }
                    }
                    Row("Agents and Tokens") { route.open(settings: .agents) }
                }
                if let security, let devices {
                    SignedInPane(security: security, devices: devices, reload: load)
                } else if let failure, (failure as? APIError)?.onlyInDashboard != true {
                    Pane { EmptyRow(failure.localizedDescription) { WorkButton("Try Again", .secondary, .small) { await load() } } }
                }
            } else if let failure {
                PageError(failure.localizedDescription, retry: load)
            } else {
                SkeletonRows(4)
                SkeletonRows(3, marks: true)
            }
        }
        .animation(.surface, value: session.user?.twoStep)
        .task { await load() }
        .whenBack(load)
        .dialog(item: $open, locked: locked) { dialog($0) }
        .onChange(of: open) { if open == nil { locked = false } }
    }

    @ViewBuilder
    private func signIn(_ user: Session.User) -> some View {
        let password = security?.password != false
        if password {
            Row("Password", value: changed ? "Changed" : nil) { open = .password }
            SwitchRow("Two-step sign-in", isOn: Binding(get: { user.twoStep == true }, set: { open = $0 ? .twoStepOn : .twoStepOff }))
        }
        if password, user.twoStep == true {
            let left = security?.recoveryCodesLeft ?? 10
            if left <= Self.fewCodes {
                Row("Recovery codes", action: { open = .codes }) {
                    HStack(spacing: 6) {
                        Text(left == 0 ? "None left" : "\(left) left").type(.body).foregroundStyle(.warning)
                        Chevron()
                    }
                }
            } else {
                Row("Recovery codes") { open = .codes }
            }
        }
        ForEach(security?.providers ?? []) { provider in
            if provider.connected {
                Row(provider.name, value: "Connected")
            } else {
                // A provider answers a browser that is signed in, never an app.
                Row(provider.name) { ConnectProvider(provider: provider) }
            }
        }
    }

    @ViewBuilder
    private func dialog(_ which: Opened) -> some View {
        switch which {
        case .picture:
            NamePictureDialog("Name and Picture", name: session.user?.name ?? "", address: session.user?.avatar, person: true, longest: 80, save: save)
        case .password: PasswordDialog {
            Task {
                changed = true
                await load()
                try? await Task.sleep(for: .seconds(2.4))
                changed = false
            }
        }
        case .twoStepOn: TwoStepDialog(ask: .on, locked: $locked, changed: load)
        case .twoStepOff: TwoStepDialog(ask: .off, locked: $locked, changed: load)
        case .codes: TwoStepDialog(ask: .codes, locked: $locked, changed: load)
        }
    }

    private func load() async {
        await session.load()
        do {
            async let security: AccountSecurity = session.client.get("/me/security")
            async let devices: [SetDevice] = session.client.get("/account/devices")
            let found = try await (security, devices)
            withAnimation(.panel) { (self.security, self.devices) = found }
            failure = nil
        } catch is CancellationError {} catch { if security == nil { failure = error } }
    }

    private func save(name: String?, picture: NamePictureDialog.Picture) async throws {
        switch picture {
        case .kept: break
        case .gone: try await session.client.delete("/me/avatar")
        case .new(let data): try await session.client.upload("PUT", "/me/avatar", data: data, type: "image/jpeg")
        }
        if let name { try await session.client.patch("/me", body: ["name": name]) }
        await session.load()
    }
}

private struct ConnectProvider: View {
    let provider: AccountSecurity.Provider
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(session.installation.dashboardURL.appending(path: "settings/you")) } label: {
            HStack(spacing: 6) {
                Text("Connect")
                Icon(.arrowUpRight, size: 14)
            }
        }
        .buttonStyle(.pill(.secondary, .small))
        .help("Opens the dashboard")
        .accessibilityLabel("Connect \(provider.name) in the dashboard")
    }
}
