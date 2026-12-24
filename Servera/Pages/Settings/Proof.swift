import SwiftUI

/// Proves that the person at an app is the account's owner. What changes how someone signs in is not
/// done for a phone that merely lies open: the installation answers `confirm_identity`, this asks for
/// the password (and the second step), and the request runs again. It holds for ten minutes.
@MainActor
@Observable
final class Proof {
    struct Ask: Identifiable {
        let id = UUID()
        /// Known already, because the form had it: only the code is missing.
        let password: String?
        /// Nil: confirmed.
        fileprivate let answer: (Error?) -> Void
    }

    fileprivate(set) var ask: Ask?
    private let session: Session

    init(_ session: Session) { self.session = session }

    fileprivate struct Identity: Encodable, Sendable { let password: String; let code: String }

    fileprivate func confirm(password: String, code: String = "") async throws {
        try await session.client.send("POST", "/me/confirm", body: Identity(password: password, code: code.trimmingCharacters(in: .whitespaces)))
    }

    /// Runs `work`, and once more after the person has confirmed. Leaving the question cancels it.
    func run<Value>(password: String? = nil, _ work: () async throws -> Value) async throws -> Value {
        do { return try await work() } catch let error as URLError where error.code == .cancelled { throw CancellationError() } catch let error as APIError where error.code == "confirm_identity" {
            if let password, session.user?.twoStep != true {
                try await confirm(password: password)
            } else {
                let refused: Error? = await withCheckedContinuation { waiting in ask = Ask(password: password) { waiting.resume(returning: $0) } }
                if let refused { throw refused }
            }
            return try await work()
        }
    }

    fileprivate func close(_ refused: Error? = CancellationError()) {
        guard let open = ask else { return }
        ask = nil
        open.answer(refused)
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
                if let proof { ProofDialog(proof: proof, ask: ask) }
            }
    }
}

private struct ProofDialog: View {
    let proof: Proof
    let ask: Proof.Ask
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var identity = Identity()
    @State private var failure: Error?

    var body: some View {
        DialogFrame("Confirm It Is You", text: "It counts for ten minutes, on this device.") {
            VStack(alignment: .leading, spacing: 20) {
                IdentityFields(identity: $identity, password: ask.password == nil, code: session.user?.twoStep == true)
                if let failure { Problem(failure) }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Confirm", .primary) { await confirm() }
                .keyboardShortcut(.defaultAction)
        }
    }

    private func confirm() async {
        failure = nil
        do {
            try await proof.confirm(password: ask.password ?? identity.password, code: identity.code)
            proof.close(nil)
        } catch {
            // The password is the form's below: it says there that it is wrong.
            if ask.password != nil, error.localizedDescription.contains("password") { proof.close(error) } else { failure = error }
        }
    }
}

/// The password, and a code of the second step.
struct Identity: Encodable, Sendable, Equatable {
    var password = ""
    var code = ""

    var trimmed: Identity { Identity(password: password, code: code.trimmingCharacters(in: .whitespaces)) }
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
