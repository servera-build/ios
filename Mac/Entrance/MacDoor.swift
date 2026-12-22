import Observation
import SwiftUI

/// What is typed at the Mac's door, and what is wrong with it: the words of the dashboard's own form.
@MainActor
@Observable
final class MacDoor {
    enum Field: Hashable { case address, email, password, newPassword, recovery }
    /// What went wrong, and the field it stands under; without one it stands under the form.
    struct Trouble: Equatable { var field: Field?; let text: String }

    var address = ""
    var email = ""
    var password = ""
    /// The six digits, or a recovery code.
    var code = ""
    var trouble: Trouble?
    private(set) var busy = false
    private(set) var challenge: MacSignIn.Challenge?
    private(set) var recovering = false

    /// The second step stands in the place of the first.
    func page(_ first: MacFirstRun.Page) -> MacFirstRun.Page { challenge == nil ? first : recovering ? .recovery : .code }

    func reset() { (password, code, trouble, challenge, recovering) = ("", "", nil, nil, false) }

    func turn(recovery: Bool) { (recovering, code, trouble) = (recovery, "", nil) }

    func back(_ why: String? = nil) {
        reset()
        trouble = why.map { Trouble(field: .password, text: $0) }
    }

    func value(_ field: Field) -> Binding<String> {
        switch field {
        case .address: Binding { self.address } set: { self.address = $0 }
        case .email: Binding { self.email } set: { self.email = $0 }
        case .password, .newPassword: Binding { self.password } set: { self.password = $0 }
        case .recovery: Binding { self.code } set: { self.code = $0 }
        }
    }

    /// What is wrong with what stands there, before it is sent.
    func check(_ fields: [Field]) -> Trouble? {
        for field in fields {
            let text: String? = switch field {
            case .address: address.trimmingCharacters(in: .whitespaces).isEmpty ? "Enter the address of its dashboard." : MacSignIn.server(from: address) == nil ? "This is not an address." : nil
            case .email: email.trimmingCharacters(in: .whitespaces).isEmpty ? "Enter your email." : email.trimmingCharacters(in: .whitespaces).wholeMatch(of: /[^@\s]+@[^@\s]+/) == nil ? "This is not an email address." : nil
            case .password: password.isEmpty ? "Enter your password." : nil
            case .newPassword: password.utf8.count < 12 ? "Use at least 12 characters." : nil
            case .recovery: code.filter { $0.isLetter || $0.isNumber }.count < 10 ? "A recovery code has ten letters and digits." : nil
            }
            if let text { return Trouble(field: field, text: text) }
        }
        return nil
    }

    // MARK: Signing in

    /// The installation to sign in to: the address typed, or this Mac's own.
    private func target(here: Bool, _ home: MacHome) -> URL? {
        guard !here, let typed = MacSignIn.server(from: address) else { return here ? home.server : nil }
        return home.isOwn(typed) ? home.server : typed
    }

    func signIn(here: Bool, home: MacHome, model: AppModel, done: (() -> Void)?) async {
        guard !busy, let server = target(here: here, home) else { return }
        busy = true
        trouble = nil
        defer { busy = false }
        do {
            switch try await MacSignIn.start(server: server, email: email.trimmingCharacters(in: .whitespaces), password: password) {
            case .paired(let link): try await enter(link, server, home, model, done)
            case .needsCode(let next): (challenge, code, recovering) = (next, "", false)
            }
        } catch {
            trouble = explain(error, here: here)
        }
    }

    func finish(home: MacHome, model: AppModel, done: (() -> Void)?) async {
        guard !busy, let challenge else { return }
        busy = true
        trouble = nil
        defer { busy = false }
        do {
            try await enter(MacSignIn.finish(challenge, code: code.trimmingCharacters(in: .whitespaces)), challenge.server, home, model, done)
        } catch {
            // The password's answer is good for five minutes: after that the first step is done again.
            if error.localizedDescription.localizedCaseInsensitiveContains("the sign-in expired") { return back("That took a while. Enter your password again.") }
            let recovery = recovering
            trouble = explain(error, here: true)
            if !recovery { code = "" } else if trouble?.field == .recovery { trouble = Trouble(field: .recovery, text: "This code is not right, or it was used before.") }
        }
    }

    private func enter(_ link: PairingLink, _ server: URL, _ home: MacHome, _ model: AppModel, _ done: (() -> Void)?) async throws {
        try await model.pair(link, appsPort: home.appsPort(at: server))
        password = ""
        done?()
    }

    /// The server's answer in words, at the field it is about.
    private func explain(_ error: Error, here: Bool) -> Trouble {
        guard let error = error as? APIError else { return Trouble(text: error.localizedDescription) }
        let text = error.message ?? ""
        func says(_ part: String) -> Bool { text.localizedCaseInsensitiveContains(part) }
        if [404, 502, 503, 504].contains(error.status) || says("could not be reached") {
            if here { return Trouble(text: "Cannot reach Servera. Try again in a moment.") }
            return Trouble(field: .address, text: error.status == 0 ? "Nothing answers at this address." : error.status == 404 ? "This is not a Servera." : "Cannot reach Servera. Try again in a moment.")
        }
        if error.status == 429 { return Trouble(text: says("15 minutes") ? "Too many tries for this account. Try again in 15 minutes." : "Too many tries. Try again in a minute.") }
        if says("email or password") { return Trouble(field: .password, text: "The email or the password is not right.") }
        if says("disabled") { return Trouble(field: .email, text: "This account is disabled. Ask your administrator.") }
        if says("identity provider") { return Trouble(text: "Only administrators sign in with a password here. Paste a pairing link instead.") }
        if says("the code is not right") { return Trouble(field: .recovery, text: "This code is not right.") }
        return Trouble(text: error.localizedDescription)
    }
}

/// The one form of the entrance: its title, its fields, one button, and quiet words under it. What is
/// wrong stands under the field it is about, which takes the keyboard, and goes when it is changed.
struct MacDoorForm<Foot: View>: View {
    let title: String
    let size: CGFloat
    let form: MacDoor
    let fields: [MacDoor.Field]
    let button: String
    /// A pairing link in the place of an address asks to connect at once.
    var offered: ((PairingLink) -> Void)?
    let send: () async -> Void
    @ViewBuilder let foot: Foot
    @FocusState private var focus: MacDoor.Field?

    init(title: String, size: CGFloat, form: MacDoor, fields: [MacDoor.Field], button: String, offered: ((PairingLink) -> Void)? = nil,
         send: @escaping () async -> Void, @ViewBuilder foot: () -> Foot) {
        (self.title, self.size, self.form, self.fields, self.button, self.offered, self.send, self.foot) = (title, size, form, fields, button, offered, send, foot())
    }

    var body: some View {
        VStack(spacing: 0) {
            StageTitle(title, size: size).fixedSize().accessibilityAddTraits(.isHeader).rise(0)
            VStack(spacing: 18) {
                ForEach(Array(fields.enumerated()), id: \.element) { index, field in
                    line(field, last: index == fields.count - 1).rise(Double(index + 1))
                }
            }
            .padding(.top, 28)
            Button(action: go) {
                HStack(spacing: 8) {
                    if form.busy { Spinner(size: 14) }
                    Text(button)
                }
            }
            .buttonStyle(.pill(.primary, .tall, fill: true))
            .environment(\.isWorking, form.busy)
            .disabled(form.busy)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 24)
            .rise(Double(fields.count + 1))
            if let trouble = form.trouble, trouble.field == .password || !fields.contains(where: { $0 == trouble.field }) {
                Text(trouble.text).type(.caption).foregroundStyle(.danger).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .transition(.opacity)
            }
            HStack(spacing: 8) { foot }.padding(.top, 14).rise(Double(fields.count + 2))
        }
        .animation(.surface, value: form.trouble)
        .onAppear { focus = fields.first { form.value($0).wrappedValue.isEmpty } ?? fields.last }
        .onChange(of: form.trouble) { _, now in if let field = now?.field, fields.contains(field) { focus = field } }
    }

    private func line(_ field: MacDoor.Field, last: Bool) -> some View {
        DoorField(label: Self.label(field), name: field, text: value(field), prompt: Self.prompt(field), hint: field == .newPassword ? "At least 12 characters" : nil,
                  // The system's own offer of a password hangs where a word under that field would stand.
                  error: form.trouble?.field == field && field != .password ? form.trouble?.text : nil, wrong: form.trouble?.field == field, secret: [.password, .newPassword].contains(field), mono: field == .recovery,
                  labelled: fields.count > 1, type: Self.type(field), focus: $focus) {
            if last { go() } else if let i = fields.firstIndex(of: field) { focus = fields[i + 1] }
        }
    }

    private func value(_ field: MacDoor.Field) -> Binding<String> {
        let value = form.value(field)
        return Binding { value.wrappedValue } set: { text in
            guard text != value.wrappedValue else { return }
            if field == .address, let offered, let link = PairingLink(text: text) { return offered(link) }
            value.wrappedValue = text
            if form.trouble?.field == nil || form.trouble?.field == field { form.trouble = nil }
        }
    }

    private func go() {
        guard !form.busy else { return }
        if let wrong = form.check(fields) {
            form.trouble = wrong
            focus = wrong.field
            return
        }
        Task { await send() }
    }

    private static func label(_ field: MacDoor.Field) -> String {
        switch field {
        case .address: "Address"
        case .email: "Email"
        case .password, .newPassword: "Password"
        case .recovery: "Recovery code"
        }
    }

    private static func prompt(_ field: MacDoor.Field) -> String {
        switch field {
        case .address: "servera.example.com"
        case .recovery: "abcde-fghjk"
        default: ""
        }
    }

    private static func type(_ field: MacDoor.Field) -> NSTextContentType? {
        switch field {
        case .email: .username
        case .password: .password
        case .newPassword: .newPassword
        case .address: .URL
        case .recovery: nil
        }
    }
}
