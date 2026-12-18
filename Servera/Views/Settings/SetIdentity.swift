import CoreImage.CIFilterBuiltins
import SwiftUI

/// Where a paired app confirms its password (ADR 0079). Settings that change how the account or the
/// installation signs in answer an unconfirmed device token with `confirm_identity`; the gate then
/// asks for the password (and a code when two-step sign-in is on), sends it to `/me/confirm`, and
/// runs the request once more. A confirmation lasts ten minutes, so the next one goes straight through.
@MainActor
@Observable
final class IdentityGate {
    struct Ask: Identifiable {
        let id = UUID()
    }

    var ask: Ask?
    @ObservationIgnored private var waiting: ((Bool) -> Void)?

    /// Runs `operation`; when the installation asks for the password first, asks for it and runs it
    /// once more. Throws `CancellationError` when the person cancels.
    func run<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch let error as APIError where error.code == "confirm_identity" {
            finish(false)
            let confirmed = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                waiting = { c.resume(returning: $0) }
                ask = Ask()
            }
            guard confirmed else { throw CancellationError() }
            return try await operation()
        }
    }

    /// Ends the question: `true` once the installation took the password.
    func finish(_ confirmed: Bool) {
        let resume = waiting
        waiting = nil
        resume?(confirmed)
    }
}

extension Error {
    /// The person closed a question the request was waiting on: nothing to report.
    var cancelled: Bool { self is CancellationError }
}

private struct IdentityGateScope: ViewModifier {
    @State private var gate = IdentityGate()

    func body(content: Content) -> some View {
        content
            .environment(gate)
            .sheet(item: $gate.ask, onDismiss: { gate.finish(false) }) { _ in
                IdentityConfirmSheet(gate: gate)
                    #if os(macOS)
                    .frame(width: 420)
                    #endif
            }
    }
}

extension View {
    /// Gives the views inside a gate that asks for the password where they are: a pane, or a sheet
    /// (a sheet cannot show its question from the pane under it).
    func identityGate() -> some View { modifier(IdentityGateScope()) }
}

/// The password, and the code when two-step sign-in is on, for `/me/confirm`.
private struct IdentityConfirmSheet: View {
    let gate: IdentityGate
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var password = ""
    @State private var code = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var dashboardOnly = false

    private var twoStep: Bool { session.user?.twoStep == true }

    var body: some View {
        SetSheet(title: "Confirm your password", onCancel: cancel, action: "Confirm",
                 actionEnabled: !password.isEmpty && (!twoStep || !code.trimmingCharacters(in: .whitespaces).isEmpty) && !dashboardOnly,
                 busy: busy, run: { Task { await confirm() } }) {
            SetIdentityFields(password: $password, code: $code, twoStep: twoStep, focus: true)
                .disabled(dashboardOnly)
            if dashboardOnly {
                VStack(alignment: .leading, spacing: 10) {
                    SetProblemNote(summary: "Make this change in the dashboard.")
                    SmallButton(title: "Open Dashboard", systemImage: "arrow.up.right") {
                        openURL(setDashboardURL(session.installation, pane: "account"))
                    }
                }
            } else if let problem {
                SetProblemNote(summary: problem)
            }
        }
        .onSubmit { if !password.isEmpty, !busy, !dashboardOnly { Task { await confirm() } } }
    }

    private func cancel() {
        gate.finish(false)
        gate.ask = nil
    }

    private func confirm() async {
        busy = true
        problem = nil
        defer { busy = false }
        struct Body: Encodable, Sendable { let password: String; let code: String? }
        struct Until: Decodable, Sendable { let until: Date }
        do {
            let trimmed = code.trimmingCharacters(in: .whitespaces)
            let _: Until = try await session.client.call("POST", "/me/confirm",
                                                         body: Body(password: password, code: trimmed.isEmpty ? nil : trimmed))
            gate.finish(true)
            gate.ask = nil
        } catch let error as APIError where error.status == 409 {
            dashboardOnly = true
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// The password and, with two-step sign-in on, a current code: what confirms the person (the
/// dashboard's Identity fields, for an upgrade or turning two-step sign-in off).
struct SetIdentityFields: View {
    @Binding var password: String
    @Binding var code: String
    var twoStep: Bool
    var focus = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SetField(label: "Password", text: $password, secure: true)
                .textContentType(.password)
                .focused($focused)
            if twoStep {
                SetField(label: "Code from your app, or a recovery code", text: $code, mono: true)
                    .textContentType(.oneTimeCode)
            }
        }
        .onAppear { if focus { focused = true } }
    }
}

/// A QR code drawn here from its text, crisp at any size: the secret never leaves the device.
struct SetQRCode: View {
    let text: String
    var size: CGFloat = 168
    var faded = false

    var body: some View {
        Group {
            if let image = Self.image(text) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                Color.clear
            }
        }
        .padding(8)
        .frame(width: size, height: size)
        .background(.white, in: .rect(cornerRadius: Theme.card))
        .opacity(faded ? 0.2 : 1)
    }

    private static func image(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// A confirmation that carries the password, and a code with two-step sign-in on, in its own
/// request (an upgrade): the dashboard's ConfirmDialog with its Identity fields.
struct SetIdentityConfirmSheet: View {
    let title: String
    let message: String
    let action: String
    let run: (_ password: String, _ code: String?) async throws -> Void
    @Environment(Session.self) private var session
    @State private var password = ""
    @State private var code = ""
    @State private var busy = false
    @State private var problem: String?

    private var twoStep: Bool { session.user?.twoStep == true }

    var body: some View {
        SetSheet(title: title, action: action,
                 actionEnabled: !password.isEmpty && (!twoStep || !code.trimmingCharacters(in: .whitespaces).isEmpty),
                 busy: busy, run: { Task { await confirm() } }) {
            Text(message).font(.subheadline).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
            SetIdentityFields(password: $password, code: $code, twoStep: twoStep, focus: true)
            if let problem { SetProblemNote(summary: problem) }
        }
        .onSubmit { if !password.isEmpty, !busy { Task { await confirm() } } }
        #if os(macOS)
        .frame(width: 440)
        #endif
    }

    private func confirm() async {
        busy = true
        problem = nil
        defer { busy = false }
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        do {
            try await run(password, trimmed.isEmpty ? nil : trimmed)
        } catch {
            problem = error.localizedDescription
        }
    }
}
