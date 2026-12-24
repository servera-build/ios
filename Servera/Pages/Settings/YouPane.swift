import SwiftUI

/// Who you are here, how you sign in, and where you are signed in.
struct YouPane: View {
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide
    @State private var security: AccountSecurity?
    @State private var devices: [SetDevice]?
    @State private var passkeys: AccountPasskeys?
    /// Why the browsers, and the apps, are not known.
    @State private var noSecurity: Error?
    @State private var noDevices: Error?
    @State private var noPasskeys: Error?
    @State private var open: Opened?
    @State private var locked = false
    @State private var changed: Changed?

    private enum Opened: String, Identifiable {
        case picture, email, password, twoStepOn, twoStepOff, codes
        var id: Self { self }
    }
    private enum Changed { case email, password }

    /// Fewer recovery codes than this, and it is time to make new ones.
    private static let fewCodes = 3

    var body: some View {
        Groups {
            if let user = session.user, security != nil || noSecurity != nil, devices != nil || noDevices != nil, passkeys != nil || noPasskeys != nil {
                Pane {
                    // The address has a row of its own where it can be changed.
                    let address = user.name.isEmpty || security?.emailFixed != nil ? nil : user.email
                    Row(user.name.isEmpty ? user.email : user.name, lead: PersonPicture(name: user.name.isEmpty ? user.email : user.name, address: user.avatar),
                        note: wide ? nil : address, value: wide ? address : nil) { open = .picture }
                    if inDashboard {
                        EmptyRow("Your password and second step are in the dashboard") { DashboardButton(pane: "you") }
                    } else { signIn(user) }
                    Row("Agents and Tokens") { route.open(settings: .agents) }
                }
                SignedInPane(security: security, devices: devices, noBrowsers: inDashboard ? nil : noSecurity.map(Unread.why), noApps: noDevices.map(Unread.why), reload: load)
            } else if session.user == nil, let failure = session.failure {
                PageError(failure, retry: load)
            } else {
                SkeletonRows(4)
                SkeletonRows(3, marks: true)
            }
        }
        .animation(.surface, value: session.user?.twoStep)
        .task { await load() }
        .whenBack(load)
        .readsAgain(load)
        .dialog(item: $open, locked: locked) { dialog($0) }
        .onChange(of: open) { if open == nil { locked = false } }
    }

    /// An older installation shows none of it to an app.
    private var inDashboard: Bool { security == nil && (noSecurity as? APIError)?.onlyInDashboard == true }

    @ViewBuilder
    private func signIn(_ user: Session.User) -> some View {
        let password = security?.password != false
        if security?.emailFixed != nil {
            Row("Email", value: changed == .email ? nil : user.email, action: { open = .email }) { ending(.email) }
        }
        if password {
            Row("Password", action: { open = .password }) { ending(.password) }
            SwitchRow("Two-step sign-in", isOn: Binding(get: { user.twoStep == true }, set: { open = $0 ? .twoStepOn : .twoStepOff }))
        }
        if password, user.twoStep == true {
            let left = security?.recoveryCodesLeft ?? 10
            Row("Recovery codes", value: left > Self.fewCodes ? nil : left == 0 ? "None left" : "\(left) left") { open = .codes }.valued(.warning)
        }
        if let passkeys, passkeys.shown { PasskeyRows(keys: passkeys, changed: load) } else if let noPasskeys { UnreadRow("Passkeys", Unread.why(noPasskeys), retry: load) }
        ForEach(security?.providers ?? []) { provider in
            if provider.connected {
                Row("Sign In with \(provider.name)", value: "Connected")
            } else {
                // A provider answers a browser that is signed in, never an app.
                Row("Sign In with \(provider.name)") { ConnectProvider(provider: provider) }
            }
        }
    }

    /// Said for a moment at the end of the row whose dialog did it.
    private func ending(_ what: Changed) -> some View {
        HStack(spacing: 6) {
            if changed == what {
                Group {
                    DrawnCheck(size: 14)
                    Text("Changed").type(.body)
                }
                .foregroundStyle(.success)
                .transition(.opacity)
            }
            Chevron()
        }
    }

    private func tell(_ what: Changed) {
        Task {
            withAnimation(.surface) { changed = what }
            await load()
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation(.surface) { changed = nil }
        }
    }

    @ViewBuilder
    private func dialog(_ which: Opened) -> some View {
        switch which {
        case .picture:
            NamePictureDialog("Name and Picture", name: session.user?.name ?? "", address: session.user?.avatar, person: true, longest: 80, save: save)
        case .email: EmailDialog(fixed: security?.emailFixed ?? "") { tell(.email) }
        case .password: PasswordDialog(passkeys: passkeys?.passkeys.isEmpty == false) { tell(.password) }
        case .twoStepOn: TwoStepDialog(ask: .on, locked: $locked, changed: load)
        case .twoStepOff: TwoStepDialog(ask: .off, locked: $locked, changed: load)
        case .codes: TwoStepDialog(ask: .codes, locked: $locked, changed: load)
        }
    }

    private func load() async {
        await session.load()
        let client = session.client
        async let one: Result<AccountSecurity, Error> = Self.answer { try await client.get("/me/security") }
        async let other: Result<[SetDevice], Error> = Self.answer { try await client.get("/account/devices") }
        async let third: Result<AccountPasskeys, Error> = Self.answer {
            // A Servera before passkeys has none.
            do { return try await client.get("/account/passkeys") } catch let error as APIError where error.status == 404 { return AccountPasskeys() }
        }
        let (browsers, apps, keys) = await (one, other, third)
        guard !Task.isCancelled else { return }
        withAnimation(.panel) {
            // What was read stays when it cannot be read again.
            switch browsers {
            case .success(let found): (security, noSecurity) = (found, nil)
            case .failure(let error): if security == nil { noSecurity = error }
            }
            switch apps {
            case .success(let found): (devices, noDevices) = (found, nil)
            case .failure(let error): if devices == nil { noDevices = error }
            }
            switch keys {
            case .success(let found): (passkeys, noPasskeys) = (found, nil)
            case .failure(let error): if passkeys == nil { noPasskeys = error }
            }
        }
    }

    private static func answer<T: Sendable>(_ ask: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await ask()) } catch { return .failure(error) }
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
        InBrowser("Connect") { openURL(session.installation.dashboardURL.appending(path: "settings/you")) }
            .accessibilityLabel("Connect \(provider.name) in the dashboard")
    }
}
