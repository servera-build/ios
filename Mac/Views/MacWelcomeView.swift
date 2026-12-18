import SwiftUI

/// The first screen on the Mac, until an installation is connected: sign in to it, as on the
/// dashboard, and the Mac pairs itself with the code the dashboard would show; or paste a pairing
/// link (Profile & security → Apps → Connect an App → Copy Link); or open the demo.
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
        ZStack {
            Theme.bg.ignoresSafeArea()
            DottedGround()
                .ignoresSafeArea()
                .mask(RadialGradient(colors: [.black, .clear], center: .center, startRadius: 60, endRadius: 520))
            VStack(spacing: 0) {
                Mark(motion: busy ? .loop : .open)
                    .frame(width: 56, height: 56)
                    .foregroundStyle(Theme.fg)
                    .padding(.bottom, 24)
                Text(challenge == nil ? "Sign in to Servera" : "Two-step sign-in")
                    .font(.title.weight(.bold))
                    .foregroundStyle(Theme.fg)
                    .padding(.bottom, 24)
                form
                    .padding(20)
                    .frame(width: 380)
                    .background(Theme.surface, in: .rect(cornerRadius: Theme.panel))
                    .overlay(RoundedRectangle(cornerRadius: Theme.panel).strokeBorder(Theme.border, lineWidth: 1))
                    .shadow(color: .black.opacity(0.08), radius: 24, y: 8)
                HStack(spacing: 18) {
                    Button("Paste Pairing Link", action: paste)
                        .help("Connect an App in your dashboard’s Profile & security copies one with Copy Link.")
                    Text("·").foregroundStyle(Theme.fgSubtle)
                    Button("Try the Demo", action: onDemo)
                        .accessibilityIdentifier("try-demo")
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.fgMuted)
                .padding(.top, 22)
                LegalLinks()
                    .padding(.top, 28)
            }
            .padding(32)
        }
        .frame(minWidth: 560, minHeight: 620)
        .alert("No link to paste", isPresented: $pasteFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("In your dashboard, open Profile & security → Connect an App, choose Copy Link, then paste it here.")
        }
        .onAppear { focus = address.isEmpty ? .address : .email }
    }

    @ViewBuilder
    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let challenge {
                ProjField(label: "Code from your authenticator app", hint: "Or one of your recovery codes.",
                          text: $code, placeholder: "123456", mono: true)
                    .focused($focus, equals: .code)
                    .onSubmit { Task { await signIn() } }
                    .onAppear { focus = .code }
                Text(challenge.email)
                    .font(.footnote)
                    .foregroundStyle(Theme.fgSubtle)
            } else {
                ProjField(label: "Installation", text: $address, placeholder: "servera.example.com")
                    .focused($focus, equals: .address)
                    .onSubmit { focus = .email }
                ProjField(label: "Email", text: $email, placeholder: "you@example.com")
                    .textContentType(.username)
                    .focused($focus, equals: .email)
                    .onSubmit { focus = .password }
                ProjField(label: "Password", text: $password, secure: true)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .onSubmit { Task { await signIn() } }
            }
            if let failure {
                Text(failure)
                    .font(.footnote)
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                Task { await signIn() }
            } label: {
                Text(busy ? "Signing In…" : challenge == nil ? "Sign In" : "Continue")
            }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(busy || !ready)
            .padding(.top, 4)
            if challenge != nil {
                Button("Back") { challenge = nil; code = ""; failure = nil }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(Theme.fgMuted)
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
