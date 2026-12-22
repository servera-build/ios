import SwiftUI

/// What opens or closes the way to every backup asks for its person's password first (ADR 0079 in the
/// main repository); the device then stays confirmed for ten minutes.
@MainActor
@Observable
final class IdentityGate {
    fileprivate(set) var asking = false
    /// An installation from before an app could confirm keeps this to its dashboard.
    fileprivate(set) var closed = false
    @ObservationIgnored private var waiting: CheckedContinuation<Void, Error>?

    /// Does it, or asks who it is first and then does it. It is cancelled when nobody answers.
    func run(_ work: @MainActor () async throws -> Void) async throws {
        do { try await work() } catch let error as APIError where error.status == 403 {
            guard error.code == "confirm_identity" else {
                guard (error.message ?? "").contains("dashboard") else { throw error }
                withAnimation(.panel) { closed = true }
                throw CancellationError()
            }
            withAnimation(.panel) { asking = true }
            defer { withAnimation(.panel) { asking = false } }
            try await withCheckedThrowingContinuation { waiting = $0 }
            try await work()
        }
    }

    fileprivate func answer(_ error: Error? = nil) {
        if let error { waiting?.resume(throwing: error) } else { waiting?.resume() }
        waiting = nil
    }
}

/// A dialog's content, or the question of who it is in its place.
struct Identified<Content: View>: View {
    let gate: IdentityGate
    @ViewBuilder let content: Content
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    init(_ gate: IdentityGate, @ViewBuilder content: () -> Content) {
        self.gate = gate
        self.content = content()
    }

    var body: some View {
        if gate.closed {
            DialogFrame("Only in the Dashboard", text: "This installation lets nobody but a person signed in to its dashboard change this.") { EmptyView() } footer: {
                Button("Close") { dismiss() }.dialogButton(leaves: true)
                WorkButton("Open Dashboard", .primary) {
                    openURL(setDashboardURL(session.installation, pane: "backups"))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        } else if gate.asking {
            IdentityQuestion(gate: gate, twoStep: session.user?.twoStep == true, client: session.client)
        } else { content }
    }
}

private struct IdentityQuestion: View {
    let gate: IdentityGate
    let twoStep: Bool
    let client: APIClient
    @State private var password = ""
    @State private var code = ""
    @State private var failure: String?
    @State private var confirmed = false

    private struct Answer: Encodable, Sendable { let password: String; let code: String }

    var body: some View {
        DialogFrame("Confirm It’s You", text: "Your password, before this is done.") {
            VStack(alignment: .leading, spacing: 20) {
                FormField("Password", error: failure) {
                    Field("Password", text: $password, secure: true, wrong: failure != nil, focusesFirst: true)
                        .textContentType(.password)
                }
                if twoStep {
                    FormField("Code", hint: "From your authenticator, or a recovery code.") {
                        Field("Code", text: $code, mono: true)
                            .textContentType(.oneTimeCode)
                    }
                }
            }
            .onChange(of: password + code) { failure = nil }
        } footer: {
            Button("Cancel") { gate.answer(CancellationError()) }.dialogButton(leaves: true).disabled(confirmed)
            WorkButton("Confirm", .primary) {
                do { try await client.send("POST", "/me/confirm", body: Answer(password: password, code: code.trimmingCharacters(in: .whitespaces))) } catch {
                    failure = error.localizedDescription
                    return
                }
                confirmed = true
                gate.answer()
                // What was asked for is under way: this stays until it is done.
                while gate.asking { try await Task.sleep(for: .milliseconds(100)) }
            }
            .disabled(password.isEmpty || twoStep && code.trimmingCharacters(in: .whitespaces).isEmpty)
            .keyboardShortcut(.defaultAction)
        }
        .onDisappear { if !confirmed { gate.answer(CancellationError()) } }
    }
}
