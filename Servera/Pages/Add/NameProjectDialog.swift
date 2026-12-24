import SwiftUI

/// What an empty project is called: nothing in it says, so a name is offered and can be changed.
struct NameProjectDialog: View {
    let add: AddModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = AddNames.random()
    @State private var problem: String?

    var body: some View {
        DialogFrame("New Empty Project") {
            FormField("Name", error: problem, wants: name.trimmed.isEmpty ? "Enter a name" : nil) {
                Field("Name", text: $name, wrong: problem != nil, focusesFirst: true).asIdentifier()
            }
            .onChange(of: name) { problem = nil }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Create", .primary) {
                do {
                    try await add.makeEmpty(String(name.trimmed.prefix(80)))
                    dismiss()
                } catch { withAnimation(.surface) { problem = error.said } }
            }
            .keyboardShortcut(.defaultAction)
        }
    }
}
