import SwiftUI

/// What opens or closes the way to every backup asks who its person is first (ADR 0079 in the main
/// repository); the device then stays confirmed for ten minutes.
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
            answer(CancellationError())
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
            IdentityQuestion(password: nil) { error in
                gate.answer(error)
                // What was asked for is under way: the question stays until it is done.
                while error == nil, gate.asking { do { try await Task.sleep(for: .milliseconds(100)) } catch { return } }
            }
            .onDisappear { gate.answer(CancellationError()) }
        } else { content }
    }
}
