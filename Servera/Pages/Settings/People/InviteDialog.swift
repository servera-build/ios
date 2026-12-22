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
            DialogFrame("Invitation Link", text: "\(link.emailed ? "Emailed again. " : "")It works for 7 days, and only for \(link.invite.email).") {
                VStack(alignment: .leading, spacing: 8) {
                    CopyField(address.absoluteString)
                    if let error = link.emailError, !error.isEmpty {
                        Text("The email could not be sent: \(error)").type(.caption).foregroundStyle(.warning).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } footer: {
                ShareLink(item: address) { Text("Share…") }.dialogButton()
                Button("Done") { dismiss() }.modifier(MainDialogButton(leaves: true))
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
                        FormField("Email") {
                            Field("Email", text: $email, prompt: "name@example.com", focusesFirst: true)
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
                    Text(PeopleRules.roles.first { $0.role == role }?.hint ?? "").type(.caption).foregroundStyle(.fgSubtle).fixedSize(horizontal: false, vertical: true)
                }
                if let failure { Problem(failure, pane: "people") }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Invite", .primary) { await invite() }.disabled(typed.isEmpty).keyboardShortcut(.defaultAction)
        }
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
