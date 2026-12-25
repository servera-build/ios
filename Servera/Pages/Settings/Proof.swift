import AuthenticationServices
import SwiftUI

/// Proves that the person at an app is the account's owner. What changes how someone signs in is not
/// done for a phone that merely lies open: the installation answers `confirm_identity`, this asks for a
/// passkey or the password (and the second step), and the request runs again. It holds for ten minutes.
@MainActor
@Observable
final class Proof {
    struct Ask: Identifiable {
        let id = UUID()
        /// Known already, because the form had it: only the code is missing.
        let password: String?
    }

    fileprivate(set) var ask: Ask?
    /// What goes on with the answer: nil is confirmed.
    @ObservationIgnored private var waiting: [CheckedContinuation<Error?, Never>] = []
    private let session: Session

    init(_ session: Session) { self.session = session }

    /// Runs `work`, and once more after the person has confirmed. Leaving the question cancels it.
    func run<Value>(password: String? = nil, _ work: () async throws -> Value) async throws -> Value {
        do { return try await work() } catch let error as URLError where error.code == .cancelled { throw CancellationError() } catch let error as APIError where error.code == "confirm_identity" {
            if let password, session.user?.twoStep != true {
                try await session.client.confirm(Identity(password: password))
            } else {
                // Asked already for something else: the answer counts for both.
                let refused: Error? = await withCheckedContinuation {
                    waiting.append($0)
                    if ask == nil { ask = Ask(password: password) }
                }
                if let refused { throw refused }
            }
            return try await work()
        }
    }

    /// Ends the question that is open, or only `asked`: one that is over closes no other.
    func close(_ refused: Error? = CancellationError(), _ asked: Ask? = nil) {
        guard let open = ask, asked == nil || asked?.id == open.id else { return }
        let all = waiting
        (ask, waiting) = (nil, [])
        for one in all { one.resume(returning: refused) }
    }
}

/// Makes the `Proof` of a page or a dialog, and is where it asks. What it is put on stays one and
/// the same view when the proof is there: its work goes on.
struct Asking: ViewModifier {
    @Binding var proof: Proof?
    /// Off while a dialog above asks instead.
    var here = true
    @Environment(Session.self) private var session

    func body(content: Content) -> some View {
        content
            .onAppear { if proof == nil { proof = Proof(session) } }
            .dialog(item: Binding(get: { here ? proof?.ask : nil }, set: { if $0 == nil, here { proof?.close() } }), size: .small) { ask in
                if let proof {
                    IdentityQuestion(password: ask.password) { proof.close($0, ask) }
                        // Gone with the page it was asked on.
                        .onDisappear { proof.close(CancellationError(), ask) }
                }
            }
    }
}

/// Asks who it is: for a passkey where one confirms, or for the password and its code.
struct IdentityQuestion: View {
    enum Way: Equatable {
        case passkey, password

        /// A password the form had already is one the account's way in depends on: no passkey stands in for it.
        init(_ user: Session.User?, known password: String?) {
            self = password == nil && user?.confirmsWithPasskey == true ? .passkey : .password
        }
    }

    /// Known already, because the form had it: only the code is missing.
    let password: String?
    /// Nil: confirmed. It returns once the question can go.
    let answer: (Error?) async -> Void
    @Environment(Session.self) private var session
    @Environment(\.webAuthenticationSession) private var web
    @Environment(\.isWide) private var wide
    @State private var byPassword = false
    @State private var identity = Identity()
    @State private var failure: Error?
    /// The dashboard's page is open over the app.
    @State private var opened: UUID?
    @State private var confirmed = false
    @State private var first = FirstWay()

    private var way: Way { byPassword ? .password : first(session.user, known: password) }

    var body: some View {
        DialogFrame("Confirm It Is You", text: "It counts for ten minutes, on this device.") {
            if way == .password || failure != nil {
                VStack(alignment: .leading, spacing: 20) {
                    if way == .password { IdentityFields(identity: $identity, password: password == nil, code: session.user?.twoStep == true) }
                    if let failure { Problem(failure) }
                }
                .onChange(of: identity) { failure = nil }
            }
        } footer: {
            if way == .password { buttons } else if inRow {
                // Under the row, as in the dashboard: beside the others it would not fit.
                VStack(alignment: .trailing, spacing: 10) {
                    HStack(spacing: 8) { buttons }
                    otherWay
                }
                .padding(.bottom, -10)
            } else {
                otherWay
                buttons
            }
        }
        // Gone, or on to the password: the page closes too.
        .task(id: opened) {
            guard opened != nil else { return }
            await confirm { try await session.client.confirm { try await web.authenticate(using: $0, callback: .customScheme(PasskeyConfirmation.scheme), preferredBrowserSession: Self.browser, additionalHeaderFields: [:]) } }
            if !Task.isCancelled { opened = nil }
        }
    }

    /// On an iPhone they are on top of each other.
    private var inRow: Bool {
        #if os(macOS)
        true
        #else
        wide
        #endif
    }

    private var otherWay: some View { WorkButton("Use Password Instead", .ghost) { usePassword() }.disabled(confirmed) }

    @ViewBuilder
    private var buttons: some View {
        Button("Cancel") { Task { await answer(CancellationError()) } }.dialogButton(leaves: true).disabled(confirmed)
        if way == .passkey {
            WorkButton("Confirm with Passkey", .primary, goesOn: opened != nil) {
                failure = nil
                opened = UUID()
            }
            .keyboardShortcut(.defaultAction)
        } else {
            WorkButton("Confirm", .primary) { await confirm { try await session.client.confirm(Identity(password: password ?? identity.password, code: identity.code)) } }
                .keyboardShortcut(.defaultAction)
        }
    }

    /// The page needs nobody signed in. A Mac's browser keeps some password managers out of its private windows.
    #if os(macOS)
    private static let browser = WebAuthenticationSession.BrowserSession.shared
    #else
    private static let browser = WebAuthenticationSession.BrowserSession.ephemeral
    #endif

    private func usePassword(_ why: Error? = nil) {
        opened = nil
        withAnimation(.panel) { (byPassword, failure) = (true, why) }
        guard let why else { return }
        say(why)
        // What was known of the passkeys is not so any more.
        Task { await session.load() }
    }

    /// VoiceOver is at a button or a field, and would not come by the line that says it.
    private func say(_ error: Error) {
        var words = AttributedString(error.said)
        words.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(words).post()
    }

    private func confirm(_ work: () async throws -> Void) async {
        failure = nil
        do { try await work() } catch is CancellationError { return } catch let error as PasskeyConfirmation.Unusable { return usePassword(error) } catch {
            if Task.isCancelled { return }
            // The password is the form's below: it says there that it is wrong.
            if password != nil, error.localizedDescription.contains("password") { await answer(error) } else {
                failure = error
                say(error)
            }
            return
        }
        confirmed = true
        await answer(nil)
    }
}

/// The way it opened with stays, also when the account is read again under what is being typed.
private final class FirstWay {
    private var way: IdentityQuestion.Way?

    func callAsFunction(_ user: Session.User?, known password: String?) -> IdentityQuestion.Way {
        let first = way ?? .init(user, known: password)
        way = first
        return first
    }
}

/// The password, and a code of the second step.
struct Identity: Encodable, Sendable, Equatable {
    var password = ""
    var code = ""

    var trimmed: Identity { Identity(password: password, code: code.trimmingCharacters(in: .whitespaces)) }
}

/// The password in a dialog that sends it along with what it is about, and what went wrong. Where a passkey
/// confirms there is no field: the installation answers `confirm_identity`, and `Proof` asks.
struct OwnerFields: View {
    @Binding var identity: Identity
    var failure: String?
    /// Nil: as the account has it.
    var code: Bool?
    /// Nothing is asked before them.
    var first = true
    /// Off for what changes a way into the account: that takes the password only.
    var passkey = true
    @Environment(Session.self) private var session
    @State private var opened = FirstWay()

    var body: some View {
        let way = passkey ? opened(session.user, known: nil) : .password
        if way == .password || failure != nil {
            VStack(alignment: .leading, spacing: 20) {
                if way == .password { IdentityFields(identity: $identity, code: code ?? (session.user?.twoStep == true), first: first) }
                RedLine(failure)
            }
        }
    }
}

struct IdentityFields: View {
    @Binding var identity: Identity
    var password = true
    var code = true
    /// Nothing is asked before them.
    var first = true

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if password {
                FormField("Password", wants: identity.password.isEmpty ? "Enter your password" : nil) {
                    Field("Password", text: $identity.password, secure: true, focusesFirst: first)
                        #if os(iOS)
                        .textContentType(.password)
                        #endif
                }
            }
            if code {
                FormField("Code from your app, or a recovery code", wants: identity.trimmed.code.isEmpty ? "Enter a code" : nil) {
                    Field("Code", text: $identity.code, mono: true, focusesFirst: first && !password)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .textContentType(.oneTimeCode)
                        #endif
                }
            }
        }
    }
}
