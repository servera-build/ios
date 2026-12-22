import SwiftUI

/// A provider's groups that give workspaces. A membership made by hand is never changed by them.
struct GroupsDialog: View {
    let provider: SignInProvider
    let saved: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide
    @State private var proof: Proof?
    @State private var lines: [Line]
    @State private var only: Bool
    @State private var claim: String
    @State private var failure: Error?

    private struct Line: Identifiable { let id = UUID(); var group = ""; var workspace: UUID?; var role = "member" }

    init(provider: SignInProvider, saved: @escaping () -> Void) {
        self.provider = provider
        self.saved = saved
        // Opened without any, it starts with one to fill in.
        _lines = State(initialValue: provider.groupMappings.isEmpty ? [Line()] : provider.groupMappings.map { Line(group: $0.group, workspace: $0.workspaceId, role: $0.role) })
        _only = State(initialValue: provider.requireGroup == true)
        _claim = State(initialValue: provider.groupsClaim ?? "")
    }

    private var named: [GroupMapping] {
        lines.compactMap { line in
            let group = line.group.trimmingCharacters(in: .whitespaces)
            guard !group.isEmpty, let workspace = line.workspace ?? session.workspaces.first?.id else { return nil }
            return GroupMapping(group: group, workspaceId: workspace, role: line.role)
        }
    }

    var body: some View {
        DialogFrame("Groups of \(provider.name)", text: "Whoever joins a group gets its workspace, and loses it on leaving.") {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: wide ? 8 : 16) {
                    ForEach($lines) { $line in row($line) }
                    Button { withAnimation(.panel) { lines.append(Line()) } } label: { Label("Add Group", .plus) }.buttonStyle(.pill(.ghost)).padding(.leading, -14)
                }
                if !named.isEmpty {
                    TickRow("Only people in these groups can sign in", on: only) { only.toggle() } lead: {}
                    FormField(provider.kind == "saml" ? "Groups attribute" : "Groups claim") { name("Groups claim", $claim, "groups") }
                }
                if let failure { Problem(failure, pane: "sign-in") }
            }
            .animation(.panel, value: named.isEmpty)
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Save", .primary) { await save() }.keyboardShortcut(.defaultAction)
        }
        .modifier(Asking(proof: $proof))
    }

    private func name(_ label: String, _ text: Binding<String>, _ prompt: String) -> some View {
        Field(label, text: text, prompt: prompt)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
    }

    private func row(_ line: Binding<Line>) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        let remove = IconButton(.x, "Remove \(line.wrappedValue.group.isEmpty ? "this group" : line.wrappedValue.group)", size: 16) {
            withAnimation(.panel) { lines.removeAll { $0.id == line.wrappedValue.id } }
        }
        return layout {
            HStack(spacing: 8) {
                name("Group", line.group, "engineering")
                if !wide { remove }
            }
            HStack(spacing: 8) {
                PickerButton("Workspace", selection: Binding(get: { line.wrappedValue.workspace ?? session.workspaces.first?.id }, set: { line.wrappedValue.workspace = $0 }),
                             options: session.workspaces.map { (UUID?.some($0.id), $0.name) }, asField: true)
                JoinRolePicker(role: line.role).frame(width: 116)
                if wide { remove }
            }
        }
    }

    private func save() async {
        guard let proof else { return }
        failure = nil
        var body = SaveProvider(provider)
        body.groupMappings = named
        body.requireGroup = !named.isEmpty && only
        body.groupsClaim = claim.trimmingCharacters(in: .whitespaces).isEmpty ? nil : claim.trimmingCharacters(in: .whitespaces)
        do {
            let _: SignInProvider = try await proof.run { [body] in try await session.client.call("PATCH", "/settings/sign-in/providers/\(provider.id.uuidString)", body: body) }
            dismiss()
            saved()
        } catch is CancellationError {} catch { failure = error }
    }
}
