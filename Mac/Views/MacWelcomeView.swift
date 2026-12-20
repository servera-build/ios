import SwiftUI

/// The first screen on the Mac, until an installation is connected: sign in to it, as on the
/// dashboard, and the Mac pairs itself with the code the dashboard would show; or paste a pairing
/// link (Account → Phones → Connect); or open the demo.
struct WelcomeView: View {
    let onLink: (PairingLink) -> Void
    let onDemo: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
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

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 1024
            HStack(spacing: 0) {
                if wide {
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
                            .padding(.top, proxy.size.height * 0.28)
                    }
                    .frame(width: proxy.size.width * 1.1 / 2.1)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                    .dsHairline(.trailing)
                    .accessibilityHidden(true)
                }
                ZStack {
                    if !wide { MacMarkBackdrop() }
                    VStack(alignment: .leading, spacing: 0) {
                        if !wide {
                            Mark(motion: busy ? .loop : .open).foregroundStyle(DS.fg).frame(width: 36, height: 36).padding(.bottom, 24)
                        }
                        Text(challenge == nil ? "Sign in to Servera" : "Two-step sign-in")
                            .ds(DS.Text.heading, .semibold, leading: .tight, tracking: -0.02).foregroundStyle(DS.fg)
                        if challenge != nil {
                            Text("Enter the six-digit code from your authenticator app, or a recovery code.")
                                .ds(DS.Text.lead).foregroundStyle(DS.fgMuted).padding(.top, 6)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        form.padding(.top, 32)
                        HStack(spacing: 8) {
                            MacQuietLink(title: "Paste Pairing Link", action: paste)
                                .dsTooltip("Account → Apps → Connect an App on your dashboard copies one.")
                            Text("·").ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
                            MacQuietLink(title: "Try the Demo", action: onDemo)
                                .accessibilityIdentifier("try-demo")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 32)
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
        .dsDialog(isPresented: $pasteFailed) {
            DSDialog(title: "No link to paste", description: "Copy the link under the QR code in your dashboard, then paste it here.") {
                EmptyView()
            } footer: {
                DSButton("OK", variant: .primary) { pasteFailed = false }.keyboardShortcut(.defaultAction)
            }
        }
        .onAppear { focus = address.isEmpty ? .address : .email }
    }

    @ViewBuilder
    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            if challenge != nil {
                DSField(label: "Code") {
                    DSTextField("123456", text: $code, mono: true, onSubmit: { Task { await signIn() } })
                        .focused($focus, equals: .code)
                        .onAppear { focus = .code }
                }
                if let challenge {
                    Text(challenge.email).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle)
                }
            } else {
                DSField(label: "Installation") {
                    DSTextField("servera.example.com", text: $address, onSubmit: { focus = .email })
                        .focused($focus, equals: .address)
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
            if challenge != nil {
                MacQuietLink(title: "Back") { challenge = nil; code = ""; failure = nil }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var ready: Bool {
        if challenge != nil { return !code.trimmingCharacters(in: .whitespaces).isEmpty }
        return MacSignIn.server(from: address) != nil && email.contains("@") && !password.isEmpty
    }

    private func signIn() async {
        guard ready, !busy, let server = challenge?.server ?? MacSignIn.server(from: address) else { return }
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
            try await model.pair(link)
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

/// The entrance's main button: primary, 40 points, the full width, lead type (h-10 w-full text-lead).
struct MacTallPrimary: ButtonStyle {
    var loading = false
    func makeBody(configuration: Configuration) -> some View {
        MacTallPrimaryBody(configuration: configuration, loading: loading)
    }
}

private struct MacTallPrimaryBody: View {
    let configuration: ButtonStyleConfiguration
    let loading: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            if loading { DSSpinner(size: 14) }
            configuration.label.ds(DS.Text.lead, .medium, leading: .none)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 40)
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
        return components.url.flatMap(PairingLink.init) ?? given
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
