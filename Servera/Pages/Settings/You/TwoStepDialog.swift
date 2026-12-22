import SwiftUI
import UniformTypeIdentifiers

/// The second step of signing in: turning it on with an authenticator app, off with the password and
/// a code, and its recovery codes, which are shown once and so are not closed by accident.
struct TwoStepDialog: View {
    enum Ask { case on, off, codes }

    let ask: Ask
    /// Codes are there that are shown only once: nothing but their own button ends the dialog.
    @Binding var locked: Bool
    let changed: () async -> Void
    @State private var codes: [String]?

    var body: some View {
        if let codes {
            RecoveryCodes(codes: codes).dialogStep()
        } else if ask == .on {
            SetUpTwoStep { got($0) }.dialogStep()
        } else {
            ConfirmTwoStep(turnsOff: ask == .off) { got($0) }.dialogStep()
        }
    }

    private func got(_ codes: [String]?) {
        locked = codes != nil
        withAnimation(.panel) { self.codes = codes }
        Task { await changed() }
    }
}

private struct Codes: Decodable, Sendable { let recoveryCodes: [String] }

private struct SetUpTwoStep: View {
    let done: ([String]) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.isWide) private var wide
    @State private var proof: Proof?
    @State private var setup: Setup?
    @State private var byHand: Bool?
    @State private var code = ""
    @State private var starting: Error?
    @State private var refused: Error?

    private struct Setup: Decodable, Sendable { let account: String; let secret: String; let uri: String }

    /// A phone cannot scan its own screen: its authenticator app is opened with a link instead.
    private var showsKey: Bool {
        #if os(iOS)
        byHand ?? !wide
        #else
        byHand ?? false
        #endif
    }

    var body: some View {
        DialogFrame("Two-Step Sign-In", text: "Add this to an authenticator app, then enter its code.") {
            if let starting {
                VStack(alignment: .leading, spacing: 16) {
                    Problem(starting)
                    if (starting as? APIError)?.onlyInDashboard != true { WorkButton("Try Again") { await start() } }
                }
            } else {
                VStack(spacing: 24) {
                    if let setup {
                        if showsKey { key(setup) } else { QRCode(text: setup.uri, label: "QR code for an authenticator app") }
                    } else {
                        Skeleton(width: 196, height: 196, radius: Corner.card)
                    }
                    VStack(spacing: 10) {
                        CodeField(code: $code, wrong: refused != nil, focuses: setup != nil && !showsKey) { Task { try? await enable() } }
                            .disabled(setup == nil)
                        if let refused { Text(refused.localizedDescription).type(.caption).foregroundStyle(.danger).multilineTextAlignment(.center) }
                    }
                    Button(showsKey ? "Show QR Code" : "Enter Key by Hand") { withAnimation(.panel) { byHand = !showsKey } }
                        .buttonStyle(.pill(.ghost, .small))
                        .disabled(setup == nil)
                        .padding(.vertical, -8)
                }
                .frame(maxWidth: .infinity)
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton()
            if starting == nil { WorkButton("Turn On", .primary) { try await enable() }.disabled(code.count != 6).keyboardShortcut(.defaultAction) }
        }
        .modifier(Asking(proof: $proof))
        .task {
            if proof == nil { proof = Proof(session) }
            if setup == nil { await start() }
        }
        .onChange(of: code) { if refused != nil { refused = nil } }
    }

    private func key(_ setup: Setup) -> some View {
        VStack(spacing: 16) {
            #if os(iOS)
            if let link = URL(string: setup.uri) { Button("Open Authenticator App") { openURL(link) }.buttonStyle(.pill()) }
            #endif
            VStack(alignment: .leading, spacing: 8) {
                CopyField(setup.secret)
                Text("\(setup.account) · time-based, 6 digits").type(.caption).foregroundStyle(.fgMuted)
            }
        }
    }

    private func start() async {
        guard let proof else { return }
        starting = nil
        do {
            setup = try await proof.run { try await session.client.call("POST", "/me/two-step/setup") }
        } catch is CancellationError { if !Task.isCancelled { dismiss() } } catch { starting = error }
    }

    private func enable() async throws {
        guard code.count == 6, let proof else { return }
        refused = nil
        do {
            let made: Codes = try await proof.run { try await session.client.call("POST", "/me/two-step/enable", body: ["code": code]) }
            done(made.recoveryCodes)
        } catch is CancellationError {} catch { refused = error }
    }
}

/// The password and a current code, for what a stolen phone must not be able to do.
private struct ConfirmTwoStep: View {
    let turnsOff: Bool
    let done: ([String]?) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var identity = Identity()
    @State private var failure: Error?

    var body: some View {
        DialogFrame(turnsOff ? "Turn Off Two-Step Sign-In?" : "New Recovery Codes",
                    text: turnsOff ? "Your password alone signs you in again. Your browsers are signed out." : "The codes you have now stop working.") {
            VStack(alignment: .leading, spacing: 20) {
                IdentityFields(identity: $identity)
                if let failure { Problem(failure) }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton()
            WorkButton(turnsOff ? "Turn Off" : "Make New Codes", turnsOff ? .danger : .primary) { await run() }
                .keyboardShortcut(.defaultAction)
                .disabled(!identity.ready)
        }
    }

    private func run() async {
        failure = nil
        let sent = Identity(password: identity.password, code: identity.code.trimmingCharacters(in: .whitespaces))
        do {
            if turnsOff {
                try await session.client.send("POST", "/me/two-step/disable", body: sent)
                dismiss()
                done(nil)
            } else {
                let made: Codes = try await session.client.call("POST", "/me/two-step/recovery-codes", body: sent)
                done(made.recoveryCodes)
            }
        } catch { failure = error }
    }
}

private struct RecoveryCodes: View {
    let codes: [String]
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false

    private var host: String { session.installation.server.host() ?? "servera" }
    private var text: String {
        "Servera recovery codes (\(host))\nEach works once, instead of a code from your authenticator app.\n\n\(codes.joined(separator: "\n"))\n"
    }

    var body: some View {
        DialogFrame("Save Recovery Codes", text: "Each signs you in once when you do not have your phone. They are not shown again.", closes: false) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(codes, id: \.self) { Text($0).type(.lead, mono: true).foregroundStyle(.fg).lineLimit(1).minimumScaleFactor(0.6) }
            }
            .textSelection(.enabled)
            .padding(.vertical, 20)
            .background(.field, in: .rect(cornerRadius: Corner.card, style: .continuous))
            .fileExporter(isPresented: $saving, document: TextFile(text: text), contentType: .plainText, defaultFilename: "servera-recovery-codes-\(host)") { _ in }
        } footer: {
            WorkButton("Copy", done: "Copied") { Clipboard.copy(text) }
            Button("Save as File…") { saving = true }.dialogButton()
            Button("I Saved Them") { dismiss() }.modifier(MainDialogButton())
        }
    }
}

/// A dialog's main button where there is no work to wait for: "Done".
struct MainDialogButton: ViewModifier {
    @Environment(\.fillsActions) private var fills

    func body(content: Content) -> some View {
        content.buttonStyle(.pill(.primary, fills ? .tall : .regular, fill: fills)).keyboardShortcut(.defaultAction)
    }
}

/// Six digits, a box each. The sixth one sends them.
struct CodeField: View {
    @Binding var code: String
    var wrong = false
    var focuses = false
    let complete: () -> Void
    @FocusState private var focused: Bool

    private static let count = 6

    var body: some View {
        let digits = Array(code)
        ZStack {
            HStack(spacing: 8) {
                ForEach(0..<Self.count, id: \.self) { i in
                    Text(i < digits.count ? String(digits[i]) : " ")
                        .type(.title, .medium, mono: true)
                        .foregroundStyle(.fg)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .modifier(FieldGround(focused: focused && i == min(digits.count, Self.count - 1), wrong: wrong))
                }
            }
            .accessibilityHidden(true)
            // What is typed in is one field over the boxes, so that a code can be pasted or filled in whole.
            TextField("", text: $code)
                .accessibilityLabel("Six-digit code")
                .textFieldStyle(.plain)
                .foregroundStyle(.clear)
                .tint(.clear)
                .focused($focused)
                #if os(iOS)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                #endif
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .frame(maxWidth: 336)
        .frame(height: 52)
        .onTapGesture { focused = true }
        .onAppear { if focuses { focused = true } }
        .onChange(of: focuses) { _, now in if now { focused = true } }
        .onChange(of: code) { old, new in
            let digits = String(new.filter { "0123456789".contains($0) }.prefix(Self.count))
            if digits != new { code = digits } else if digits.count == Self.count, old.count < Self.count { complete() }
        }
    }
}

/// Text that is saved as a file.
struct TextFile: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    let text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
