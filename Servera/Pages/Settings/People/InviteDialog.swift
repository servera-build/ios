import SwiftUI

/// Inviting someone: their email and role; then, when Servera sent no email itself, the link to pass on.
struct InviteDialog: View {
    let workspace: Session.Workspace
    let sent: (SetCreatedInvite) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var link: SetCreatedInvite?
    @State private var email = ""
    @State private var role = "member"
    @State private var failure: Error?

    init(workspace: Session.Workspace, link: SetCreatedInvite?, sent: @escaping (SetCreatedInvite) -> Void) {
        self.workspace = workspace
        self.sent = sent
        _link = State(initialValue: link)
    }

    private var typed: String { email.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        if let link {
            let address = session.installation.server.appending(path: "invite/\(link.token)")
            DialogFrame("Invitation Link", closes: false) {
                VStack(alignment: .leading, spacing: 20) {
                    words(link).type(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, -14)
                    CopyField(address.absoluteString, copies: false)
                }
            } footer: {
                Button("Done") { dismiss() }.dialogButton(leaves: true).keyboardShortcut(.cancelAction)
                #if os(iOS)
                ShareLink(item: address) { Text("Share…") }.dialogButton()
                #endif
                WorkButton("Copy Link", .primary, done: "Copied") { Clipboard.copy(address.absoluteString) }
            }
            .dialogStep()
        } else {
            form.dialogStep()
        }
    }

    private var form: some View {
        DialogFrame("Invite to \(workspace.name)") {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 12) {
                        FormField("Email", error: aboutAddress ? failure?.localizedDescription : nil, wants: typed.isEmpty ? "Enter an address" : nil) {
                            Field("Email", text: $email, prompt: "name@example.com", wrong: aboutAddress, focusesFirst: true)
                                .autocorrectionDisabled()
                                #if os(iOS)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                #endif
                        }
                        FormField("Role") {
                            PickerButton("Role", selection: $role, options: PeopleRules.roles(for: workspace.role ?? "viewer").map { ($0.role, $0.label) }, asField: true)
                        }
                        .frame(width: 128)
                    }
                    // What is wrong takes its line, so nothing moves.
                    if !aboutAddress { Text(PeopleRules.roles.first { $0.role == role }?.hint ?? "").type(.caption).foregroundStyle(.fgSubtle).fixedSize(horizontal: false, vertical: true) }
                }
                if let failure, !aboutAddress { Problem(failure, pane: "people") }
            }
            .onChange(of: email) { if aboutAddress { failure = nil } }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Invite", .primary) { await invite() }.keyboardShortcut(.defaultAction)
        }
    }

    /// What is wrong with the address stands under it.
    private var aboutAddress: Bool { failure?.localizedDescription.contains(/valid email|already a member/) == true }

    /// The reason stands where the way out of it does.
    private func words(_ link: SetCreatedInvite) -> Text {
        let why = link.emailError.flatMap { $0.isEmpty ? nil : "\($0.asSentence.trimmingCharacters(in: ["."])). Send the link yourself. " } ?? ""
        return Text(link.emailed ? "Emailed again. " : "").foregroundStyle(.fgMuted) + Text(why).foregroundStyle(.warning)
            + Text("It works for 7 days, and only for \(link.invite.email).").foregroundStyle(.fgMuted)
    }

    private func invite() async {
        failure = nil
        do {
            let answer: SetCreatedInvite = try await session.client.post("/workspaces/\(workspace.id.uuidString)/invites", body: ["email": typed, "role": role])
            sent(answer)
            // Emailed: nothing is left to do.
            if answer.emailed { dismiss() } else { withAnimation(.panel) { link = answer } }
        } catch { failure = error }
    }
}
