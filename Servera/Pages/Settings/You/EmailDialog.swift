import SwiftUI

/// Another address to sign in with, for the password. With an email server it changes once the code
/// mailed to it is entered; `fixed` says why it cannot change at all.
struct EmailDialog: View {
    let fixed: String
    let changed: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var identity = Identity()
    @State private var code = ""
    /// Where the code went: it is asked for.
    @State private var sentTo: String?
    @State private var failure: Error?

    private struct Change: Encodable, Sendable { let email: String; let password: String; let code: String }
    private struct Answer: Decodable, Sendable { let codeSent: Bool }

    private var next: String { address.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        if !fixed.isEmpty {
            DialogFrame("Change Email", text: fixed) { EmptyView() } footer: {
                Button("Close") { dismiss() }.dialogButton(leaves: true)
            }
        } else if let sentTo {
            DialogFrame("Confirm Your Email", text: "Enter the code sent to \(sentTo.breaking).") {
                FormField("Code", hint: "It works for 15 minutes", error: failure?.said, wants: code.trimmed.isEmpty ? "Enter the code from the email" : nil) {
                    Field("Code", text: $code, mono: true, wrong: failure != nil, focusesFirst: true)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .textContentType(.oneTimeCode)
                        #endif
                }
                .onChange(of: code) { failure = nil }
            } footer: {
                Button("Back") { again() }.dialogButton(leaves: true)
                WorkButton("Change", .primary) { await confirm() }.keyboardShortcut(.defaultAction)
            }
        } else {
            DialogFrame("Change Email", text: "You sign in with the new address. Your browsers are signed out.") {
                VStack(alignment: .leading, spacing: 20) {
                    FormField("New email", error: ofAddress ? failure?.said : nil,
                              wants: next.isEmpty ? "Enter the new address" : next == session.user?.email ? "This is the address you have" : nil) {
                        Field("New email", text: $address, wrong: ofAddress, focusesFirst: true)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.emailAddress)
                            .textContentType(.username)
                            #endif
                    }
                    .onChange(of: address) { failure = nil }
                    IdentityFields(identity: $identity, code: session.user?.twoStep == true, first: false)
                        // Not where the spent code was taken out of its field.
                        .onChange(of: identity) { was, now in if !ofAddress, now.password != was.password || !now.code.isEmpty { failure = nil } }
                    if let failure, !ofAddress { Problem(failure) }
                }
            } footer: {
                Button("Cancel") { dismiss() }.dialogButton(leaves: true)
                WorkButton("Change", .primary) { await change() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    /// The installation's words are about the new address, not about the email server's.
    private var ofAddress: Bool {
        guard let words = failure?.said else { return false }
        return words.contains("address") && !words.contains("server's address")
    }

    private func change() async {
        failure = nil
        let sent = identity.trimmed
        do {
            let answer: Answer = try await session.client.call("POST", "/me/email", body: Change(email: next, password: sent.password, code: sent.code))
            if answer.codeSent { withAnimation(.surface) { sentTo = next } } else { finish() }
        } catch is CancellationError {} catch {
            // A code counts once.
            identity.code = ""
            failure = error
        }
    }

    private func confirm() async {
        failure = nil
        do {
            try await session.client.send("POST", "/me/email/confirm", body: ["code": code.trimmed])
            finish()
        } catch is CancellationError {} catch { failure = error }
    }

    private func again() {
        (code, identity.code, failure) = ("", "", nil)
        withAnimation(.surface) { sentTo = nil }
    }

    private func finish() {
        dismiss()
        changed()
    }
}
