import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

// Settings → Profile & security on the Mac (AccountSection.tsx, DevicesCard.tsx): the name, two-step
// sign-in, the password, the browsers signed in and connecting another app, done here as the
// dashboard does them. The iPhone 1.0 still opens the dashboard for these.

// MARK: - Confirming the password (ADR 0079)

/// A setting the installation keeps to the dashboard answers a paired app `confirm_identity` until
/// it confirms the account's password (and second step): `run` asks for them once, then runs the
/// request again. The confirmation lasts ten minutes, for this Mac only.
@MainActor @Observable
final class MacIdentityGate {
    struct Ask: Identifiable {
        let id = UUID()
        /// What is being done, as the dialog says it: "Changing your password".
        let what: String
        let retry: () async -> Void
    }

    var ask: Ask?

    func run(_ what: String, failed: @escaping (Error) -> Void, _ op: @escaping () async throws -> Void) async {
        do {
            try await op()
        } catch let error as APIError where error.code == "confirm_identity" {
            ask = Ask(what: what) {
                do { try await op() } catch { failed(error) }
            }
        } catch {
            failed(error)
        }
    }
}

private struct ConfirmBody: Encodable { let password: String; let code: String }

/// The password, and the code when two-step sign-in is on, sent to `POST /me/confirm`.
struct MacConfirmIdentityDialog: View {
    let ask: MacIdentityGate.Ask
    let twoStep: Bool
    let client: APIClient
    let done: () -> Void
    @State private var password = ""
    @State private var code = ""
    @State private var busy = false
    @State private var failure: String?

    private var ready: Bool { !password.isEmpty && (!twoStep || !code.trimmingCharacters(in: .whitespaces).isEmpty) }

    var body: some View {
        DSDialog(title: "Confirm it’s you",
                 description: "\(ask.what) needs your password\(twoStep ? " and a code from your authenticator app" : ""). This Mac stays confirmed for ten minutes.") {
            VStack(alignment: .leading, spacing: 16) {
                DSField(label: "Password") {
                    DSTextField("", text: $password, secure: true, autofocus: true, onSubmit: submit)
                }
                if twoStep {
                    DSField(label: "Code from your app, or a recovery code") {
                        DSTextField("", text: $code, mono: true, onSubmit: submit)
                    }
                }
                if let failure { DSErrorState(message: failure) }
            }
        } footer: {
            DSButton("Cancel", variant: .ghost) { done() }
                .keyboardShortcut(.cancelAction)
            DSButton("Confirm", variant: .primary, loading: busy) { submit() }
                .keyboardShortcut(.defaultAction)
                .disabled(!ready)
        }
    }

    private func submit() {
        guard ready, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await client.send("POST", "/me/confirm", body: ConfirmBody(password: password, code: code.trimmingCharacters(in: .whitespaces)))
                done()
                await ask.retry()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

extension View {
    /// Asks for the password when the gate needs it.
    func macConfirmIdentity(_ gate: MacIdentityGate, twoStep: Bool, client: APIClient) -> some View {
        dsDialog(item: Binding(get: { gate.ask }, set: { gate.ask = $0 }), dismissable: false) { ask in
            MacConfirmIdentityDialog(ask: ask, twoStep: twoStep, client: client) { gate.ask = nil }
        }
    }
}

// MARK: - The account's security

/// `GET /me/security`, as these rows read it.
struct MacAccountSecurity: Decodable, Sendable, Equatable {
    struct Browser: Decodable, Sendable, Equatable, Identifiable {
        let id: String
        let userAgent: String
        let ip: String
        let createdAt: Date
        let lastSeenAt: Date
        let current: Bool
    }

    let twoStep: Bool
    let enabledAt: Date?
    let recoveryCodesLeft: Int
    let sessions: [Browser]
}

/// A QR code drawn here: the secret and the pairing code never go to a QR service.
enum MacQR {
    static func image(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let rep = NSCIImageRep(ciImage: output.transformed(by: CGAffineTransform(scaleX: 8, y: 8)))
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

/// The code on white, square, as the dashboard shows it.
struct MacQRCode: View {
    let text: String
    var side: CGFloat = 168
    var dimmed = false

    var body: some View {
        Group {
            if let image = MacQR.image(text) {
                Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .padding(side > 180 ? 8 : 6)
        .frame(width: side, height: side)
        .background(.white, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
        .opacity(dimmed ? 0.2 : 1)
        .accessibilityLabel("QR code")
    }
}

// MARK: Name

private struct NameBody: Encodable { let name: String }

/// The name in a field that saves when it is left or Return is pressed, as the dashboard's does.
struct MacNameField: View {
    @Environment(Session.self) private var session
    @State private var text = ""
    @State private var saving = false
    @State private var saved = false
    @FocusState private var focused: Bool
    @Binding var toast: Toast?

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .ds(DS.Text.body, leading: .none)
                .foregroundStyle(DS.fg)
                .onSubmit(commit)
            if saving {
                DSSpinner(size: 13)
            } else if saved {
                DSIcon(.check, size: 15, stroke: 2).foregroundStyle(DS.success).transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 288, height: DS.Control.field)
        .contentShape(.rect)
        .onTapGesture { focused = true }
        .dsFieldChrome(focused: focused)
        .accessibilityLabel("Name")
        .onAppear { text = session.user?.name ?? "" }
        .onChange(of: session.user?.name) { _, name in if !focused { text = name ?? "" } }
        .onChange(of: focused) { _, now in if !now { commit() } }
    }

    private func commit() {
        let name = String(text.trimmingCharacters(in: .whitespaces).prefix(80))
        guard !name.isEmpty else { text = session.user?.name ?? ""; return }
        guard name != session.user?.name, !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await session.client.patch("/me", body: NameBody(name: name))
                await session.load()
                withAnimation(.dsSoft(DS.Motion.pop)) { saved = true }
                try? await Task.sleep(for: .seconds(1.8))
                withAnimation(.dsSoft(DS.Motion.pop)) { saved = false }
            } catch {
                text = session.user?.name ?? ""
                toast = Toast(text: error.localizedDescription, failed: true)
            }
        }
    }
}

// MARK: Two-step sign-in

private struct TwoStepSetup: Decodable, Sendable { let secret: String; let uri: String; let account: String }
private struct CodeBody: Encodable { let code: String }
private struct PasswordCodeBody: Encodable { let password: String; let code: String }
private struct RecoveryCodes: Decodable, Sendable { let recoveryCodes: [String] }

/// Two-step sign-in's row: on, with Turn Off and New Recovery Codes; off, with Set Up, which opens
/// the steps under it; and the recovery codes, once, after either.
struct MacTwoStepRow: View {
    let security: MacAccountSecurity?
    let gate: MacIdentityGate
    let changed: () async -> Void
    @Binding var toast: Toast?
    @Environment(Session.self) private var session
    @State private var setup: TwoStepSetup?
    @State private var starting = false
    @State private var code = ""
    @State private var enabling = false
    @State private var failure: String?
    @State private var codes: [String]?
    @State private var asking: Mode?
    @State private var showKey = false

    enum Mode: String, Identifiable { case disable, codes; var id: String { rawValue } }

    private var on: Bool { security?.twoStep ?? session.user?.twoStep == true }

    var body: some View {
        Group {
            if let codes {
                MacRecoveryCodes(codes: codes, host: session.installation.title) { self.codes = nil }
            } else if let setup {
                steps(setup)
            } else {
                row
            }
        }
        .padding(.horizontal, KitInset.row)
        .padding(.vertical, KitInset.settingRow)
        #if DEBUG
        // -macAccountPreview steps|codes: the setup's steps or the recovery codes with made-up values,
        // to look at them without a password.
        .onAppear {
            switch UserDefaults.standard.string(forKey: "macAccountPreview") {
            case "steps": setup = TwoStepSetup(secret: "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP", uri: "otpauth://totp/Servera:admin@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Servera", account: "admin@example.com")
            case "codes": codes = ["4f7k-2m9q", "8x3n-p6tw", "c2vb-7jr4", "m9e1-k5zd", "q8ys-3hn6", "t4wa-9cf2", "v6pd-1xm8", "y3gk-8qs7", "z5hr-2ue9", "b7nm-6lt3"]
            default: break
            }
        }
        #endif
        .dsDialog(item: $asking) { mode in
            MacPasswordCodeDialog(mode: mode) { password, code in
                try await run(mode, password: password, code: code)
            } close: { asking = nil }
        }
    }

    private var row: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text("Two-step sign-in").ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
                    HStack(spacing: 6) {
                        SetDot(tone: on ? Theme.success : Theme.warning)
                        Text(on ? "On" : "Off").ds(DS.Text.caption).foregroundStyle(on ? DS.success : DS.warning)
                    }
                }
                Group {
                    if on, let s = security {
                        let low = s.recoveryCodesLeft <= 3
                        Text((s.enabledAt.map { "On since \(setRelative($0)) · " } ?? "")
                             + "\(s.recoveryCodesLeft) of 10 recovery codes left" + (low ? ": make new ones before they run out" : ""))
                            .foregroundStyle(low ? DS.warning : DS.fgMuted)
                    } else if !on {
                        Text(failure ?? "A password alone signs in. Add a code from an authenticator app on your phone (1Password, Google Authenticator, Authy…).")
                            .foregroundStyle(failure == nil ? DS.fgMuted : DS.danger)
                    }
                }
                .ds(DS.Text.body).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if on {
                DSButton("Turn Off", variant: .ghost) { asking = .disable }
                DSButton("New Recovery Codes") { asking = .codes }
            } else {
                DSButton("Set Up", variant: .primary, loading: starting) { start() }
            }
        }
    }

    private func steps(_ s: TwoStepSetup) -> some View {
        HStack(alignment: .top, spacing: 24) {
            MacQRCode(text: s.uri)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("**1.** Scan the code with your authenticator app.")
                    Text("**2.** Enter the six-digit code it shows.")
                }
                .ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                VStack(alignment: .leading, spacing: 8) {
                    Button(showKey ? "Hide the key" : "Cannot scan? Enter the key instead") { showKey.toggle() }
                        .buttonStyle(.plain).ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                    if showKey {
                        HStack(spacing: 6) {
                            Text(stride(from: 0, to: s.secret.count, by: 4).map { i in
                                let start = s.secret.index(s.secret.startIndex, offsetBy: i)
                                return String(s.secret[start..<(s.secret.index(start, offsetBy: 4, limitedBy: s.secret.endIndex) ?? s.secret.endIndex)])
                            }.joined(separator: " "))
                                .ds(DS.Text.caption, design: .mono).tracking(1).foregroundStyle(DS.fg)
                                .textSelection(.enabled)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(DS.surface3, in: .rect(cornerRadius: DS.Radius.control))
                            DSIconButton(.copy, label: "Copy the key", size: .sm) { copy(s.secret, "Key copied") }
                        }
                        Text("Account: \(s.account) · time-based, 6 digits").ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    DSTextField("6-digit code", text: $code, mono: true, invalid: failure != nil, autofocus: true, onSubmit: enable)
                        .frame(width: 160)
                        .onChange(of: code) { _, new in
                            let digits = String(new.filter(\.isNumber).prefix(6))
                            if digits != new { code = digits }
                            failure = nil
                            if digits.count == 6, !enabling { enable() }
                        }
                    DSButton("Turn On", variant: .primary, loading: enabling) { enable() }
                        .disabled(code.count != 6)
                    DSButton("Cancel", variant: .ghost) { setup = nil; code = ""; failure = nil }
                }
                if let failure { Text(failure).ds(DS.Text.caption).foregroundStyle(DS.danger) }
            }
            .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
        }
    }

    private func start() {
        starting = true
        failure = nil
        Task {
            await gate.run("Setting up two-step sign-in", failed: { failure = $0.localizedDescription }) {
                setup = try await session.client.call("POST", "/me/two-step/setup")
            }
            starting = false
        }
    }

    private func enable() {
        guard code.count == 6, !enabling else { return }
        enabling = true
        Task {
            await gate.run("Turning on two-step sign-in", failed: { failure = $0.localizedDescription }) {
                let r: RecoveryCodes = try await session.client.call("POST", "/me/two-step/enable", body: CodeBody(code: code))
                setup = nil
                code = ""
                codes = r.recoveryCodes
                await session.load()
                await changed()
            }
            enabling = false
        }
    }

    private func run(_ mode: Mode, password: String, code: String) async throws {
        switch mode {
        case .codes:
            let r: RecoveryCodes = try await session.client.call("POST", "/me/two-step/recovery-codes",
                                                                 body: PasswordCodeBody(password: password, code: code))
            asking = nil
            codes = r.recoveryCodes
        case .disable:
            try await session.client.send("POST", "/me/two-step/disable", body: PasswordCodeBody(password: password, code: code))
            asking = nil
            toast = Toast(text: "Two-step sign-in is off. Your browser sessions were signed out.")
            await session.load()
        }
        await changed()
    }

    private func copy(_ text: String, _ said: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        toast = Toast(text: said)
    }
}

/// Turning two-step sign-in off, or new recovery codes: the password and a current code.
struct MacPasswordCodeDialog: View {
    let mode: MacTwoStepRow.Mode
    let submit: (String, String) async throws -> Void
    let close: () -> Void
    @State private var password = ""
    @State private var code = ""
    @State private var busy = false
    @State private var failure: String?

    private var ready: Bool { !password.isEmpty && !code.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        DSDialog(title: mode == .codes ? "New recovery codes" : "Turn off two-step sign-in?",
                 description: mode == .codes ? "The codes you have now stop working, and ten new ones are shown once."
                     : "A password alone will sign in again, and your browser sessions are signed out.") {
            VStack(alignment: .leading, spacing: 16) {
                DSField(label: "Password") { DSTextField("", text: $password, secure: true, autofocus: true, onSubmit: go) }
                DSField(label: "Code from your app, or a recovery code") { DSTextField("", text: $code, mono: true, onSubmit: go) }
                if let failure { DSErrorState(message: failure) }
            }
        } footer: {
            DSButton("Cancel", variant: .ghost) { close() }.keyboardShortcut(.cancelAction)
            DSButton(mode == .codes ? "Make New Codes" : "Turn Off", variant: mode == .codes ? .primary : .danger, loading: busy) { go() }
                .keyboardShortcut(.defaultAction)
                .disabled(!ready)
        }
    }

    private func go() {
        guard ready, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await submit(password, code.trimmingCharacters(in: .whitespaces)) } catch { failure = error.localizedDescription }
        }
    }
}

/// Recovery codes, shown once: each opens the account once when the phone is not at hand.
struct MacRecoveryCodes: View {
    let codes: [String]
    let host: String
    let done: () -> Void
    @State private var copied = false

    private var text: String {
        "Servera recovery codes (\(host))\nEach works once, instead of a code from your authenticator app.\n\n" + codes.joined(separator: "\n") + "\n"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                SetDot(tone: Theme.change)
                Text("Save your recovery codes").ds(DS.Text.lead, .medium).foregroundStyle(DS.fg)
            }
            Text("If you lose your phone, each code signs you in once. They are shown only now: keep them in a password manager or on paper, not on this server.")
                .ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                ForEach(codes, id: \.self) { Text($0).ds(DS.Text.lead, design: .mono).tracking(0.5).foregroundStyle(DS.fg) }
            }
            .textSelection(.enabled)
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(maxWidth: 480, alignment: .leading)
            .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
            .padding(.top, 16)
            HStack(spacing: 8) {
                DSButton(copied ? "Copied" : "Copy", variant: .outline, size: .sm, icon: copied ? .check : .copy) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                }
                DSButton("Download", variant: .outline, size: .sm, icon: .download) { download() }
                Spacer(minLength: 0)
                DSButton("I Saved Them", variant: .primary, size: .sm) { done() }
            }
            .frame(maxWidth: 480)
            .padding(.top, 16)
        }
    }

    private func download() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "servera-recovery-codes-\(host).txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Data(text.utf8).write(to: url)
    }
}

// MARK: Password

private struct PasswordBody: Encodable { let current: String; let new: String }

/// Change your password: the current one, the new one twice. The current one also confirms this
/// Mac, with the code when two-step sign-in is on.
struct MacChangePasswordDialog: View {
    let twoStep: Bool
    let close: () -> Void
    let changed: () -> Void
    @Environment(Session.self) private var session
    @State private var current = ""
    @State private var next = ""
    @State private var again = ""
    @State private var code = ""
    @State private var busy = false
    @State private var failure: String?

    private var short: Bool { !next.isEmpty && next.count < 12 }
    private var mismatch: Bool { !again.isEmpty && again != next }
    private var ready: Bool { !current.isEmpty && next.count >= 12 && next == again && (!twoStep || !code.isEmpty) }

    var body: some View {
        DSDialog(title: "Change your password", description: "Your browser sessions are signed out; this Mac stays signed in.") {
            VStack(alignment: .leading, spacing: 16) {
                DSField(label: "Current password") { DSTextField("", text: $current, secure: true, autofocus: true, onSubmit: go) }
                DSField(label: "New password", error: short ? "At least 12 characters" : nil) {
                    DSTextField("", text: $next, secure: true, invalid: short, onSubmit: go)
                }
                DSField(label: "New password again", error: mismatch ? "Not the same" : nil) {
                    DSTextField("", text: $again, secure: true, invalid: mismatch, onSubmit: go)
                }
                if twoStep {
                    DSField(label: "Code from your app, or a recovery code") { DSTextField("", text: $code, mono: true, onSubmit: go) }
                }
                if let failure { DSErrorState(message: failure) }
            }
        } footer: {
            DSButton("Cancel", variant: .ghost) { close() }.keyboardShortcut(.cancelAction)
            DSButton("Change Password", variant: .primary, loading: busy) { go() }
                .keyboardShortcut(.defaultAction)
                .disabled(!ready)
        }
    }

    private func go() {
        guard ready, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            let client = session.client
            let body = PasswordBody(current: current, new: next)
            do {
                do {
                    try await client.send("POST", "/me/password", body: body)
                } catch let error as APIError where error.code == "confirm_identity" {
                    // The current password confirms this Mac, then the change goes again.
                    try await client.send("POST", "/me/confirm", body: ConfirmBody(password: current, code: code.trimmingCharacters(in: .whitespaces)))
                    try await client.send("POST", "/me/password", body: body)
                }
                changed()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

// MARK: Sessions

/// "Chrome on macOS" from a user agent; the raw string is the tooltip.
func macBrowserName(_ ua: String) -> String {
    if ua.isEmpty { return "Unknown browser" }
    let browser = ua.contains("Edg/") ? "Edge" : ua.contains("Firefox/") ? "Firefox" : ua.contains("Chrome/") ? "Chrome"
        : ua.contains("Safari/") ? "Safari" : ua.contains("curl/") ? "curl" : "A browser"
    let os = (ua.contains("iPhone") || ua.contains("iPad")) ? "iOS" : ua.contains("Android") ? "Android"
        : (ua.contains("Mac OS X") || ua.contains("Macintosh")) ? "macOS" : ua.contains("Windows") ? "Windows" : ua.contains("Linux") ? "Linux" : ""
    return os.isEmpty ? browser : "\(browser) on \(os)"
}

/// The browsers signed in, most recently active first, each signed out on its own or all at once.
struct MacSessionsSection: View {
    let security: Loadable<MacAccountSecurity>
    let retry: () async -> Void
    let changed: () async -> Void
    @Binding var toast: Toast?
    @Environment(Session.self) private var session
    @State private var ending: String?
    @State private var confirmAll = false
    @State private var all = false

    private var list: [MacAccountSecurity.Browser] {
        (security.value?.sessions ?? []).sorted { $0.lastSeenAt > $1.lastSeenAt }
    }

    var body: some View {
        SetSection(title: "Sessions", count: list.isEmpty ? nil : list.count,
                   info: "Browsers signed in to this installation. Signing in from the command line makes an API token instead, listed under API Tokens.") {
            if !list.isEmpty {
                DSButton("Sign Out Everywhere Else", size: .sm) { confirmAll = true }
            }
        } content: {
            LoadableView(state: security, skeletonRows: 2, retry: retry) { _ in
                CardList {
                    if list.isEmpty { OldEmptyRow(text: "No browser is signed in.") }
                    ForEach(all ? list : Array(list.prefix(5))) { s in row(s) }
                    if list.count > 5 { DSMoreRow(hidden: list.count - 5, open: $all) }
                }
            }
        }
        .dsConfirm(isPresented: $confirmAll, title: "Sign out everywhere else?",
                   description: "\(list.count) browser \(list.count == 1 ? "session ends" : "sessions end"). This Mac, your other apps and API tokens keep working.",
                   confirmLabel: "Sign Out", danger: true) {
            Task { await end("others") }
        }
    }

    private func row(_ s: MacAccountSecurity.Browser) -> some View {
        let phone = s.userAgent.contains("iPhone") || s.userAgent.contains("Android")
        return HStack(spacing: 14) {
            DSIcon(phone ? .smartphone : .laptop, size: 18).foregroundStyle(DS.fgMuted)
            VStack(alignment: .leading, spacing: 2) {
                Text(macBrowserName(s.userAgent)).ds(DS.Text.body, .medium).foregroundStyle(DS.fg).lineLimit(1)
                    .help(s.userAgent)
                Text("\(s.ip.isEmpty ? "unknown address" : s.ip) · signed in \(setRelative(s.createdAt))")
                    .ds(DS.Text.caption).foregroundStyle(DS.fgMuted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("Active \(setRelative(s.lastSeenAt))").ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
            DSButton("Sign Out", variant: .ghost, size: .sm, loading: ending == s.id) { Task { await end(s.id) } }
        }
        .padding(.horizontal, 12).padding(.vertical, 12)
    }

    private func end(_ id: String) async {
        ending = id
        defer { ending = nil }
        do {
            try await session.client.delete("/me/sessions/\(id)")
            toast = Toast(text: id == "others" ? "Signed out everywhere else" : "Session signed out")
            confirmAll = false
            await changed()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
}

// MARK: Connect an app

/// `POST /account/devices/pairing`: a link that pairs one app, for two minutes.
struct MacPairing: Decodable, Sendable, Equatable, Identifiable {
    let link: String
    let expiresAt: Date
    var id: String { link }
}

/// A code that pairs one app for two minutes: the QR code for an iPhone, the link for another Mac.
/// It opens with the first code (asked for after the password is confirmed), makes a new one when
/// it runs out, and closes itself once the app arrives.
struct MacConnectAppDialog: View {
    let first: MacPairing
    let known: [UUID]
    let connected: (SetDevice) -> Void
    @Environment(Session.self) private var session
    @State private var pairing: MacPairing?
    @State private var failure: String?
    @State private var loading = false
    @State private var copied = false

    var body: some View {
        DSDialog(title: "Connect an app") {
            VStack(spacing: 16) {
                if let failure {
                    DSErrorState(message: failure) { Task { await renew() } }
                } else if let p = pairing ?? Optional(first), !loading {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let left = max(0, Int(p.expiresAt.timeIntervalSince(context.date).rounded()))
                        VStack(spacing: 16) {
                            MacQRCode(text: p.link, side: 208, dimmed: left == 0)
                            Text("Scan it with your iPhone’s camera. On another Mac, copy the link and paste it in the app there.")
                                .ds(DS.Text.body).foregroundStyle(DS.fgMuted).multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            if left == 0 {
                                DSButton("New Code", size: .sm) { Task { await renew() } }
                            } else {
                                DSButton(copied ? "Copied" : "Copy Link", size: .sm, icon: copied ? .check : .copy) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(p.link, forType: .string)
                                    copied = true
                                }
                                Text("Works for \(left / 60):\(String(format: "%02d", left % 60))")
                                    .ds(DS.Text.caption).monospacedDigit().foregroundStyle(DS.fgSubtle)
                            }
                        }
                    }
                } else {
                    DSSkeleton(height: 208, width: 208, radius: DS.Radius.card)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        }
        // An app that pairs shows in the account's list: the one beyond those known is the new one.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if let list: [SetDevice] = try? await session.client.get("/account/devices"),
                   let fresh = list.first(where: { !known.contains($0.id) }) {
                    connected(fresh)
                    return
                }
            }
        }
    }

    private func renew() async {
        loading = true
        failure = nil
        copied = false
        defer { loading = false }
        do {
            pairing = try await session.client.call("POST", "/account/devices/pairing")
        } catch let error as APIError where error.code == "confirm_identity" {
            failure = "The ten minutes this Mac was confirmed for are over. Close this and choose Connect an App again."
        } catch {
            failure = error.localizedDescription
        }
    }
}
