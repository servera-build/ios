import SwiftUI

/// Turning two-step sign-in off, or new recovery codes: both ask for the password and a current code.
enum SetTwoStepAction: String, Identifiable {
    case disable, codes
    var id: String { rawValue }
}

/// The dashboard's ConfirmIdentity dialog: the password and a code, then the action. Gives the new
/// codes back, or nothing when two-step sign-in was turned off.
struct SetTwoStepConfirmSheet: View {
    let action: SetTwoStepAction
    let done: ([String]?) -> Void
    @Environment(Session.self) private var session
    @State private var password = ""
    @State private var code = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        SetSheet(title: action == .codes ? "New recovery codes" : "Turn off two-step sign-in?",
                 action: action == .codes ? "Make New Codes" : "Turn Off",
                 actionEnabled: !password.isEmpty && !code.trimmingCharacters(in: .whitespaces).isEmpty,
                 busy: busy, run: { Task { await run() } }) {
            Text(action == .codes ? "The codes you have now stop working, and ten new ones are shown once."
                 : "A password alone will sign in again, and your other sessions are signed out.")
                .font(.subheadline).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
            SetIdentityFields(password: $password, code: $code, twoStep: true, focus: true)
            if let problem { SetProblemNote(summary: problem) }
        }
        .onSubmit { if !password.isEmpty, !code.isEmpty, !busy { Task { await run() } } }
        #if os(macOS)
        .frame(width: 440)
        #endif
    }

    private func run() async {
        busy = true
        problem = nil
        defer { busy = false }
        struct Body: Encodable, Sendable { let password: String; let code: String }
        let body = Body(password: password, code: code.trimmingCharacters(in: .whitespaces))
        do {
            if action == .codes {
                let made: SetRecoveryCodes = try await session.client.call("POST", "/me/two-step/recovery-codes", body: body)
                done(made.recoveryCodes)
            } else {
                try await session.client.send("POST", "/me/two-step/disable", body: body)
                done(nil)
            }
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Change your password (PasswordCard): the current one, the new one twice.
struct SetPasswordSheet: View {
    let done: () -> Void
    @Environment(Session.self) private var session
    @Environment(IdentityGate.self) private var gate
    @State private var current = ""
    @State private var next = ""
    @State private var again = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        SetSheet(title: "Change your password", action: "Change Password",
                 actionEnabled: !current.isEmpty && next.count >= 12 && next == again,
                 busy: busy, run: { Task { await change() } }) {
            Text("Your other sessions are signed out; this app stays signed in.")
                .font(.subheadline).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
            SetField(label: "Current password", text: $current, secure: true).textContentType(.password)
            SetField(label: "New password", text: $next, secure: true,
                     error: !next.isEmpty && next.count < 12 ? "At least 12 characters" : nil)
                .textContentType(.newPassword)
            SetField(label: "New password again", text: $again, secure: true,
                     error: !again.isEmpty && again != next ? "Not the same" : nil)
                .textContentType(.newPassword)
            if let problem { SetProblemNote(summary: problem) }
        }
        #if os(macOS)
        .frame(width: 440)
        #endif
    }

    private func change() async {
        busy = true
        problem = nil
        defer { busy = false }
        struct Body: Encodable, Sendable {
            let current: String
            let new: String
        }
        do {
            try await gate.run { try await session.client.send("POST", "/me/password", body: Body(current: current, new: next)) }
            done()
        } catch where !error.cancelled {
            problem = error.localizedDescription
        } catch {}
    }
}

/// Setting up two-step sign-in (SetUp): the QR code and the key for the authenticator app, then the
/// six-digit code it shows, which turns it on and gives the recovery codes.
struct SetTwoStepEnable: View {
    let setup: SetTwoStepSetup
    let enabled: ([String]) -> Void
    @Environment(Session.self) private var session
    @Environment(IdentityGate.self) private var gate
    @Environment(\.openURL) private var openURL
    @State private var code = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var showKey = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
                SetQRCode(text: setup.uri)
                form
            }
            VStack(alignment: .leading, spacing: 18) {
                SetQRCode(text: setup.uri)
                form
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                step(1, "Scan the code with your authenticator app.")
                step(2, "Enter the six-digit code it shows.")
            }
            #if os(iOS)
            // On the phone that holds the authenticator, the code cannot be scanned: open it instead.
            SmallButton(title: "Open in Authenticator", systemImage: "arrow.up.right") {
                if let url = URL(string: setup.uri) { openURL(url) }
            }
            #endif
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation(.snappy) { showKey.toggle() } } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).rotationEffect(.degrees(showKey ? 90 : 0))
                        Text("Cannot scan? Enter the key instead")
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.fgMuted)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if showKey {
                    SetCopyField(value: Self.grouped(setup.secret), label: "Copy the key")
                        .frame(maxWidth: 360)
                    Text("Account: \(setup.account) · time-based, 6 digits").font(.caption).foregroundStyle(Theme.fgMuted)
                }
            }
            HStack(spacing: 10) {
                SetField(label: "Code", text: Binding(get: { code }, set: { value in
                    code = String(value.filter(\.isNumber).prefix(6))
                    problem = nil
                    if code.count == 6, !busy { Task { await enable() } }
                }), placeholder: "123456", mono: true, keyboard: .numberPad, error: problem)
                .textContentType(.oneTimeCode)
                .frame(maxWidth: 180)
                SmallButton(title: "Turn On", primary: true, busy: busy) { Task { await enable() } }
                    .disabled(code.count != 6)
                    .padding(.top, 20)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        (Text("\(n). ").foregroundStyle(Theme.fg).fontWeight(.medium) + Text(text).foregroundStyle(Theme.fgMuted))
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func grouped(_ secret: String) -> String {
        stride(from: 0, to: secret.count, by: 4).map { i in
            let start = secret.index(secret.startIndex, offsetBy: i)
            return String(secret[start..<(secret.index(start, offsetBy: 4, limitedBy: secret.endIndex) ?? secret.endIndex)])
        }.joined(separator: " ")
    }

    private func enable() async {
        guard code.count == 6 else { return }
        busy = true
        defer { busy = false }
        struct Body: Encodable, Sendable { let code: String }
        do {
            let made: SetRecoveryCodes = try await gate.run {
                try await session.client.call("POST", "/me/two-step/enable", body: Body(code: code))
            }
            enabled(made.recoveryCodes)
        } catch where !error.cancelled {
            problem = error.localizedDescription
        } catch {}
    }
}

/// Recovery codes, shown once (RecoveryCodes): each opens the account once when the phone is not at
/// hand. Copied, saved to a file (the iPhone shares it), then put away.
struct SetRecoveryCodesView: View {
    let codes: [String]
    let host: String
    let done: () -> Void
    @State private var copied = false

    private var text: String {
        "Servera recovery codes (\(host))\nEach works once, instead of a code from your authenticator app.\n\n\(codes.joined(separator: "\n"))\n"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    SetDot(tone: Theme.accent)
                    Text("Save your recovery codes").font(.body.weight(.medium)).foregroundStyle(Theme.fg)
                }
                Text("If you lose your phone, each code signs you in once. They are shown only now: keep them in a password manager or on paper, not on this server.")
                    .font(.subheadline).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                ForEach(codes, id: \.self) { Text($0).font(.body.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled) }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: 420)
            .background(Theme.surface2, in: .rect(cornerRadius: Theme.card))
            HStack(spacing: 8) {
                SmallButton(title: copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = text
                    copied = true
                }
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
                #if os(macOS)
                SmallButton(title: "Download", systemImage: "arrow.down.to.line") {
                    MacSave.text(text, name: "servera-recovery-codes-\(host).txt")
                }
                #else
                ShareLink(item: text) {
                    Label("Share", systemImage: "square.and.arrow.up").font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(Theme.fg)
                #endif
                Spacer(minLength: 8)
                SmallButton(title: "I Saved Them", primary: true, action: done)
            }
        }
    }
}

/// Connect an app (ConnectDialog): a code that pairs one app for two minutes, as a QR code for an
/// iPhone and a link for a Mac. Closes when the app appears in the list; a new code when it runs out.
struct SetConnectAppSheet: View {
    let first: SetDevicePairing
    let known: [SetDevice]
    let connected: (SetDevice) -> Void
    @Environment(Session.self) private var session
    @Environment(IdentityGate.self) private var gate
    @Environment(\.dismiss) private var dismiss
    @State private var pairing: SetDevicePairing?
    @State private var busy = false
    @State private var problem: String?
    @State private var copied = false

    private var current: SetDevicePairing { pairing ?? first }

    var body: some View {
        SetSheet(title: "Connect an app", cancel: "Done") {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = max(0, Int(current.expiresAt.timeIntervalSince(context.date).rounded()))
                VStack(spacing: 16) {
                    SetQRCode(text: current.link, size: 208, faded: left == 0 || busy)
                        .accessibilityLabel("QR code that pairs an app")
                    Text("Scan it with your iPhone’s camera. On a Mac, open the link.")
                        .font(.subheadline).foregroundStyle(Theme.fgMuted).multilineTextAlignment(.center)
                    if let problem { SetProblemNote(summary: problem) }
                    if left == 0 {
                        SmallButton(title: "New Code", busy: busy) { Task { await renew() } }
                    } else {
                        SmallButton(title: copied ? "Copied" : "Copy Link", systemImage: copied ? "checkmark" : "doc.on.doc") {
                            UIPasteboard.general.string = current.link
                            copied = true
                        }
                        Text("Works for \(left / 60):\(String(format: "%02d", left % 60))")
                            .font(.caption).foregroundStyle(Theme.fgSubtle).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        #if os(macOS)
        .frame(width: 420, height: 470)
        #endif
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
        .task { await watch() }
    }

    /// Reads the list every two seconds: an app beyond the ones known when the code was made has paired.
    private func watch() async {
        let before = Set(known.map(\.id))
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            if let list: [SetDevice] = try? await session.client.get("/account/devices"),
               let fresh = list.first(where: { !before.contains($0.id) }) {
                connected(fresh)
                return
            }
        }
    }

    private func renew() async {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            pairing = try await gate.run { try await session.client.call("POST", "/account/devices/pairing", body: Empty()) }
        } catch where !error.cancelled {
            problem = error.localizedDescription
        } catch {}
    }
}
