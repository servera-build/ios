import SwiftUI

/// A new password for the one that is known now; every browser is signed out.
struct PasswordDialog: View {
    /// Whoever has one of them can still sign in.
    var passkeys = false
    let changed: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var proof: Proof?
    @State private var current = ""
    @State private var next = ""
    @State private var shown = false
    @State private var failure: Error?
    @FocusState private var onCurrent: Bool

    private static let shortest = 12

    private struct Change: Encodable, Sendable { let current: String; let new: String }
    private enum Part { case current, next, all }

    private var words: String { failure?.localizedDescription ?? "" }
    /// Which field the installation's words are about.
    private var about: Part? {
        guard failure != nil else { return nil }
        let words = words.lowercased()
        if words.contains("new password") { return .next }
        return words.contains("password is not right") ? .current : .all
    }

    var body: some View {
        DialogFrame("Change Password", text: "Your browsers are signed out.\(passkeys ? " Passkeys keep working: remove any that is not yours." : "")") {
            VStack(alignment: .leading, spacing: 20) {
                FormField("Current password", error: about == .current ? words : nil, wants: current.isEmpty ? "Enter the password you have" : nil) {
                    Field("Current password", text: $current, secure: true, wrong: about == .current, focusesFirst: true)
                        .focused($onCurrent)
                        #if os(iOS)
                        .textContentType(.password)
                        #endif
                }
                .onChange(of: current) { if about == .current { failure = nil } }
                FormField("New password", hint: "At least \(Self.shortest) characters", error: about == .next ? words : nil,
                          wants: next.count < Self.shortest ? "Use at least \(Self.shortest) characters" : nil) {
                    ZStack(alignment: .trailing) {
                        // Made anew when it is shown or hidden: the system has two kinds of field.
                        Field("New password", text: $next, secure: !shown, wrong: about == .next)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .textContentType(.newPassword)
                            #endif
                        IconButton(shown ? .eyeOff : .eye, shown ? "Hide" : "Show", size: 16) { shown.toggle() }.padding(.trailing, 4)
                    }
                }
                .onChange(of: next) { if about == .next { failure = nil } }
                if let failure, about == .all { Problem(failure) }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Change", .primary) { await change() }.keyboardShortcut(.defaultAction)
        }
        .modifier(Asking(proof: $proof))
    }

    private func change() async {
        guard let proof else { return }
        failure = nil
        do {
            try await proof.run(password: current) { try await session.client.send("POST", "/me/password", body: Change(current: current, new: next)) }
            dismiss()
            changed()
        } catch is CancellationError {} catch {
            failure = error
            if about == .current { onCurrent = true }
        }
    }
}
