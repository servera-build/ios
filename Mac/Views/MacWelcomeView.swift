import SwiftUI

/// The first screen on the Mac, until an installation is connected: make this Mac the server
/// (ADR 0099, MacHome), or sign in to one there is, as on the dashboard, and the Mac pairs itself
/// with the code the dashboard would show; or paste a pairing link (Account → Phones → Connect); or
/// open the demo.
struct WelcomeView: View {
    let onLink: (PairingLink) -> Void
    let onDemo: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var home = MacHome.shared
    @State private var stage: Stage = .choose
    @State private var address = ""
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var challenge: MacSignIn.Challenge?
    @State private var busy = false
    @State private var failure: String?
    @State private var pasteFailed = false
    @FocusState private var focus: Field?

    enum Field { case address, email, password, code }
    /// Where the person went; what is under way on this Mac comes first (`page`).
    enum Stage { case choose, signIn, thisMac }
    enum Page { case choose, signIn, account, accountOnThisMac, waiting, approve, settingUp, stopped, removing }

    private var page: Page {
        if stage == .signIn { return .signIn }
        if home.isRemoving { return .removing }
        if home.needsApproval { return .approve }
        if home.settingUp, !home.dismissed { return .settingUp }
        if home.stopped, !home.dismissed { return .stopped }
        // Made but not connected: the app was closed before the account, or signed out.
        if home.exists, home.status?.installed == true, model.installations.allSatisfy({ $0.local == nil }) {
            if stage == .thisMac || (home.needsOwner == true && !home.dismissed) {
                guard home.running, let needsOwner = home.needsOwner else { return .waiting }
                return needsOwner ? .account : .accountOnThisMac
            }
            return .choose
        }
        return stage == .thisMac ? .account : .choose
    }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 1024
            HStack(spacing: 0) {
                if wide {
                    hero(proxy.size)
                }
                ZStack {
                    if !wide { MacMarkBackdrop() }
                    VStack(alignment: .leading, spacing: 0) {
                        if !wide {
                            Mark(motion: busy || page == .settingUp ? .loop : .open).foregroundStyle(DS.fg).frame(width: 36, height: 36).padding(.bottom, 24)
                        }
                        content
                        if !wide {
                            Text("Your apps, on your servers.").ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                                .frame(maxWidth: .infinity).padding(.top, 40)
                        }
                    }
                    .frame(maxWidth: 340)
                    .padding(.horizontal, 24).padding(.vertical, 64)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
        }
        .background(DS.bg)
        // The entrance's fields let the dots show through (field at 55%), as the dashboard's do.
        .environment(\.dsFieldOpacity, 0.55)
        .frame(minWidth: 560, minHeight: 620)
        .animation(.dsSoft(DS.Motion.slideIn), value: page)
        // Watched to the end: this Mac is what comes next, also from Connect Another.
        .onChange(of: page) { old, _ in
            guard old == .settingUp, let id = home.paired?.id else { return }
            model.select(id)
            dismiss()
        }
        .dsDialog(isPresented: $pasteFailed) {
            DSDialog(title: "No link to paste", description: "Copy the link under the QR code in your dashboard, then paste it here.") {
                EmptyView()
            } footer: {
                DSButton("OK", variant: .primary) { pasteFailed = false }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func hero(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            MacMarkBackdrop()
            HStack(spacing: 10) {
                Mark(motion: .still).foregroundStyle(DS.fg).frame(width: 28, height: 28)
                Text("Servera").ds(DS.Text.subtitle, .semibold, tracking: -0.01).foregroundStyle(DS.fg)
            }
            .padding(.leading, 36).padding(.top, 52)
            // Two lines of leading-[1.05], each in its own 42-point line box.
            VStack(alignment: .leading, spacing: 0) {
                Text("Your apps,").foregroundStyle(DS.fg)
                    .frame(height: DS.Text.hero * 1.05)
                Text("on your servers.").foregroundStyle(DS.fgMuted)
                    .frame(height: DS.Text.hero * 1.05)
            }
            .font(.system(size: DS.Text.hero, weight: .semibold))
            .tracking(DS.Text.hero * -0.03)
            .frame(maxWidth: 420, alignment: .leading)
            .padding(.leading, 36)
            .padding(.top, size.height * 0.28)
        }
        .frame(width: size.width * 1.1 / 2.1)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .dsHairline(.trailing)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .choose: choose
        case .signIn: signInForm(onThisMac: false)
        case .accountOnThisMac: signInForm(onThisMac: true)
        case .account: accountForm
        case .waiting: MacSetupWaiting(home: home) { leave() }
        case .approve: MacSetupApproval { leave() }
        case .settingUp: MacSetupSteps(home: home) {
            home.dismissed = true // it goes on
            go(.choose)
        }
        case .stopped: MacSetupStopped(home: home) { leave() }
        case .removing:
            MacSetupHeading(title: "Removing Servera")
            DSSpinner().padding(.top, 28).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).ds(DS.Text.heading, .semibold, leading: .tight, tracking: -0.02).foregroundStyle(DS.fg)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: First

    @ViewBuilder
    private var choose: some View {
        heading("Welcome to Servera")
        VStack(spacing: 10) {
            // One Mac holds one Servera: once it is connected, there is nothing to offer.
            if model.installations.allSatisfy({ $0.local == nil }) {
                Button { useThisMac() } label: { MacTallLabel("Use This Mac", icon: .laptop) }
                    .buttonStyle(MacTallPrimary(height: 44))
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("use-this-mac")
            }
            Button { go(.signIn) } label: { MacTallLabel("Sign In to a Server", icon: .server) }
                .buttonStyle(MacTallSecondary())
                .accessibilityIdentifier("sign-in")
        }
        .padding(.top, 32)
        HStack(spacing: 8) {
            MacQuietLink(title: "Paste Pairing Link", action: paste)
                .dsTooltip("Account → Apps → Connect an App on your dashboard copies one.")
            Text("·").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
            MacQuietLink(title: "Try the Demo", action: onDemo)
                .accessibilityIdentifier("try-demo")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 32)
    }

    private func go(_ next: Stage) {
        failure = nil
        password = ""
        stage = next
        focus = next == .signIn && address.isEmpty ? .address : .email
    }

    private func useThisMac() {
        home.dismissed = false
        if email.isEmpty { email = home.email }
        go(.thisMac)
        if home.exists, home.status?.installed == true, home.status?.phase == .stopped { Task { _ = await home.setRunning(true) } }
    }

    private func leave() {
        home.leave()
        go(.choose)
    }

    // MARK: This Mac

    @ViewBuilder
    private var accountForm: some View {
        heading("Create your account")
        VStack(alignment: .leading, spacing: 16) {
            DSField(label: "Email") {
                DSTextField("you@example.com", text: $email, onSubmit: { focus = .password })
                    .textContentType(.username)
                    .focused($focus, equals: .email)
            }
            DSField(label: "Password", hint: "At least 12 characters") {
                DSTextField("", text: $password, secure: true, onSubmit: setUp)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .password)
            }
            Button(home.running ? "Create Account" : "Set Up This Mac", action: setUp)
                .buttonStyle(MacTallPrimary())
                .keyboardShortcut(.defaultAction)
                .disabled(!accountReady)
                .padding(.top, 8)
            MacQuietLink(title: "Back", action: leave).frame(maxWidth: .infinity)
        }
        .padding(.top, 32)
        .onAppear {
            if email.isEmpty { email = home.email }
            focus = email.isEmpty ? .email : .password
        }
    }

    private var accountReady: Bool {
        email.trimmingCharacters(in: .whitespaces).wholeMatch(of: /[^@\s]+@[^@\s]+/) != nil && password.utf8.count >= 12
    }

    private func setUp() {
        guard accountReady else { return }
        stage = .thisMac
        home.setUp(email: email.trimmingCharacters(in: .whitespaces), password: password)
        password = ""
    }

    // MARK: Signing in

    @ViewBuilder
    private func signInForm(onThisMac: Bool) -> some View {
        heading(challenge != nil ? "Two-step sign-in" : onThisMac ? "Sign in to This Mac" : "Sign in to Servera")
        if challenge != nil {
            Text("Enter the six-digit code from your authenticator app, or a recovery code.")
                .ds(DS.Text.lead).foregroundStyle(DS.fgMuted).padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
        }
        VStack(alignment: .leading, spacing: 16) {
            if let challenge {
                DSField(label: "Code") {
                    DSTextField("123456", text: $code, mono: true, onSubmit: { Task { await signIn() } })
                        .focused($focus, equals: .code)
                        .onAppear { focus = .code }
                }
                Text(challenge.email).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
            } else {
                if !onThisMac {
                    DSField(label: "Installation") {
                        DSTextField("servera.example.com", text: $address, onSubmit: { focus = .email })
                            .focused($focus, equals: .address)
                    }
                }
                DSField(label: "Email") {
                    DSTextField("", text: $email, onSubmit: { focus = .password })
                        .textContentType(.username)
                        .focused($focus, equals: .email)
                }
                DSField(label: "Password") {
                    DSTextField("", text: $password, secure: true, onSubmit: { Task { await signIn() } })
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                }
            }
            if let failure { DSErrorState(message: failure) }
            Button(challenge == nil ? "Sign In" : "Continue") { Task { await signIn() } }
                .buttonStyle(MacTallPrimary(loading: busy))
                .keyboardShortcut(.defaultAction)
                .disabled(busy)
                .padding(.top, 8)
            MacQuietLink(title: "Back") {
                if challenge != nil { challenge = nil; code = ""; failure = nil } else { leave() }
            }
            .frame(maxWidth: .infinity)
            if onThisMac, challenge == nil { MacHomeRemove(home: home).frame(maxWidth: .infinity) }
        }
        .padding(.top, 32)
        .onAppear { focus = onThisMac || !address.isEmpty ? .email : .address }
    }

    /// The installation to sign in to: the address typed, or this Mac's own.
    private var target: URL? {
        guard stage == .signIn, let typed = MacSignIn.server(from: address) else { return stage == .signIn ? nil : home.server }
        return home.isOwn(typed) ? home.server : typed
    }

    private var ready: Bool {
        if challenge != nil { return !code.trimmingCharacters(in: .whitespaces).isEmpty }
        return target != nil && email.contains("@") && !password.isEmpty
    }

    private func signIn() async {
        guard ready, !busy, let server = challenge?.server ?? target else { return }
        busy = true
        failure = nil
        defer { busy = false }
        do {
            let link: PairingLink
            if let challenge {
                link = try await MacSignIn.finish(challenge, code: code.trimmingCharacters(in: .whitespaces))
            } else {
                switch try await MacSignIn.start(server: server, email: email.trimmingCharacters(in: .whitespaces), password: password) {
                case .paired(let paired): link = paired
                case .needsCode(let next):
                    challenge = next
                    return
                }
            }
            try await model.pair(link, appsPort: home.appsPort(at: server))
            password = ""
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }

    private func paste() {
        let pasted = UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString
        if let text = pasted, let link = PairingLink(text: text) {
            onLink(link)
        } else {
            pasteFailed = true
        }
    }
}

/// A tall button's label: an icon before its words.
struct MacTallLabel: View {
    let title: String
    let icon: DSIcons
    init(_ title: String, icon: DSIcons) { self.title = title; self.icon = icon }
    var body: some View {
        HStack(spacing: 8) {
            DSIcon(icon, size: 16, stroke: 1.75)
            Text(title)
        }
    }
}

/// The entrance's main button: primary, 40 points, the full width, lead type (h-10 w-full text-lead).
struct MacTallPrimary: ButtonStyle {
    var loading = false
    var height: CGFloat = 40
    func makeBody(configuration: Configuration) -> some View {
        MacTallPrimaryBody(configuration: configuration, loading: loading, height: height)
    }
}

/// The quieter one under it: a hairline and no fill.
struct MacTallSecondary: ButtonStyle {
    var height: CGFloat = 44
    func makeBody(configuration: Configuration) -> some View { MacTallSecondaryBody(configuration: configuration, height: height) }
}

private struct MacTallSecondaryBody: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat
    @State private var hovering = false

    var body: some View {
        configuration.label.ds(DS.Text.lead, .medium, leading: .none)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .foregroundStyle(DS.fg)
            .background(hovering || configuration.isPressed ? DS.surface2 : DS.bg, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .contentShape(.rect)
            .onHover { hovering = $0 }
            .animation(.dsHover, value: hovering)
    }
}

private struct MacTallPrimaryBody: View {
    let configuration: ButtonStyleConfiguration
    let loading: Bool
    let height: CGFloat
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            if loading { DSSpinner(size: 14) }
            configuration.label.ds(DS.Text.lead, .medium, leading: .none)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .foregroundStyle(DS.accentFg)
        .background(hovering || configuration.isPressed ? DS.accentHover : DS.accent,
                    in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .scaleEffect(configuration.isPressed ? 0.98 : 1)
        .opacity(enabled ? 1 : 0.5)
        .contentShape(.rect)
        .onHover { hovering = $0 && enabled }
        .animation(.dsHover, value: hovering)
    }
}

/// A quiet text link (text-caption text-fg-muted, underlined on hover).
struct MacQuietLink: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).ds(DS.Text.caption).underline(hovering).foregroundStyle(hovering ? DS.fg : DS.fgMuted)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Signing in from the Mac (ADR 0075's pairing, done in one step): the person's email and
/// password start a session, as the dashboard's sign-in does; the session asks for a pairing code,
/// as Account → Phones → Connect does; the code becomes this Mac's device token; the session ends.
/// The password is never kept, and the session lives only in this exchange's own cookie jar.
enum MacSignIn {
    struct Challenge: Sendable {
        let server: URL
        let email: String
        fileprivate let id: String
        fileprivate let session: URLSession
    }

    enum Outcome: Sendable {
        case paired(PairingLink)
        case needsCode(Challenge)
    }

    /// The address typed, as the installation's URL: https unless it names a development host.
    static func server(from text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.contains("://") {
            let host = text.split(separator: "/").first.map(String.init) ?? text
            let local = host.hasSuffix("localhost") || host.hasPrefix("localhost") || host.hasPrefix("127.") || host.hasSuffix(".test")
            text = (local ? "http://" : "https://") + text
        }
        guard let url = URL(string: text), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host() != nil else { return nil }
        // Only the origin: the dashboard's address may be pasted with a path.
        var components = URLComponents()
        components.scheme = scheme
        components.host = url.host()
        components.port = url.port
        return components.url
    }

    private struct Login: Encodable { let email: String; let password: String }
    private struct TwoStep: Encodable { let challenge: String; let code: String }
    private struct LoginAnswer: Decodable { let challenge: String?; let twoStep: Bool? }
    private struct Pairing: Decodable { let link: String }
    private struct Failure: Decodable { let error: String? }

    static func start(server: URL, email: String, password: String) async throws -> Outcome {
        let session = URLSession(configuration: .ephemeral)
        let answer: LoginAnswer = try await call(session, server, "POST", "/auth/login", Login(email: email, password: password))
        if answer.twoStep == true, let id = answer.challenge {
            return .needsCode(Challenge(server: server, email: email, id: id, session: session))
        }
        return .paired(try await pair(session, server))
    }

    static func finish(_ challenge: Challenge, code: String) async throws -> PairingLink {
        let _: Empty = try await call(challenge.session, challenge.server, "POST", "/auth/login/two-step",
                                      TwoStep(challenge: challenge.id, code: code))
        return try await pair(challenge.session, challenge.server)
    }

    /// A pairing code from the session, then the session's end. The link names the installation's
    /// public address; the Mac keeps the address it reached it on.
    private static func pair(_ session: URLSession, _ server: URL) async throws -> PairingLink {
        defer { Task { let _: Empty? = try? await call(session, server, "POST", "/auth/logout", Optional<Empty>.none) } }
        let pairing: Pairing = try await call(session, server, "POST", "/account/devices/pairing", Optional<Empty>.none)
        guard let given = PairingLink(text: pairing.link) else {
            throw APIError(status: 0, message: "The installation answered with a link this app cannot read.")
        }
        var components = URLComponents(url: URL(string: pairing.link)!, resolvingAgainstBaseURL: false)!
        components.queryItems = components.queryItems?.map { $0.name == "url" ? URLQueryItem(name: "url", value: server.absoluteString) : $0 }
        var link = components.url.flatMap(PairingLink.init) ?? given
        link.publicURL = given.server
        return link
    }

    private struct Setup: Encodable { let email: String; let password: String; let setupToken: String }
    private struct SetupState: Decodable { let needsSetup: Bool }

    /// Whether an installation waits for its owner account.
    static func needsOwner(_ server: URL) async throws -> Bool {
        let state: SetupState = try await call(URLSession(configuration: .ephemeral), server, "GET", "/setup", Optional<Empty>.none)
        return state.needsSetup
    }

    /// Makes the owner account of a new installation, and pairs with the session that gives.
    static func createOwner(server: URL, token: String, email: String, password: String) async throws -> PairingLink {
        let session = URLSession(configuration: .ephemeral)
        let _: Empty = try await call(session, server, "POST", "/setup", Setup(email: email, password: password, setupToken: token))
        return try await pair(session, server)
    }

    private static func call<T: Decodable, B: Encodable>(_ session: URLSession, _ server: URL, _ method: String, _ path: String, _ body: B?) async throws -> T {
        var request = URLRequest(url: server.appending(path: "/api/v1" + path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError(status: 0, message: "\(server.host() ?? "The installation") could not be reached.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            if status == 404, message == nil { throw APIError(status: status, message: "No Servera installation answers at \(server.host() ?? "that address").") }
            throw APIError(status: status, message: message)
        }
        if data.isEmpty { return try JSONDecoder().decode(T.self, from: Data("{}".utf8)) }
        return try APIClient.jsonDecoder.decode(T.self, from: data)
    }
}
