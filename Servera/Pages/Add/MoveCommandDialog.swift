import SwiftUI

/// Copies from Dokploy (ADR 0123 in the main repository): its databases are not open to the internet, so a
/// person runs a command on its server, which sends them here. How far it is stands in the steps of the move
/// (features/project/CommandDialog.tsx).
struct MoveCommandDialog: View {
    let follow: MoveFollow
    let what: MoveAsks.Command
    /// It holds a token that works once: it is here while the dialog is, and nowhere else.
    @State private var made: Made?
    @Environment(\.dismiss) private var dismiss

    /// Kept as it was asked for: what is copied meanwhile changes neither the list nor the command.
    private struct Made { let command: String; let expiresAt: Date; let list: [Move.Copying] }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { time in
            let move = follow.move, out = move?.env.commandOut(time.date) == true
            let list = made?.list ?? (what == .all ? move?.data : move?.missing) ?? []
            let names = ImportWords.names(list.map(\.name), max: 5)
            if let made, time.date <= made.expiresAt || out {
                DialogFrame("Run This on Dokploy’s Server", text: "It sends \(names) here. It works once, within the hour.") {
                    CodeBlock(made.command, title: "Command")
                } footer: {
                    #if os(iOS)
                    ShareLink(item: made.command) { Text("Share Command") }.dialogButton()
                    #endif
                    Button("Done") { dismiss() }.modifier(MainDialogButton(leaves: true))
                }
                .dialogStep()
            } else {
                DialogFrame(made == nil ? "Copy the Data from Dokploy?" : "Run This on Dokploy’s Server",
                            text: made == nil ? asks(names, again: out) : "This command is too old by now.") {} footer: {
                    Button("Cancel") { dismiss() }.dialogButton(leaves: true)
                    WorkButton(made == nil ? "Make the Command" : "Make a New Command", .primary) { try await make(list) }.dialogButton().keyboardShortcut(.defaultAction)
                }
                .dialogStep()
            }
        }
    }

    private func asks(_ names: String, again: Bool) -> String {
        "Replaces what is in \(names) here. A backup is taken first. Nothing changes on Dokploy, and what is written there after the copy stays there."
            + (again ? " The command made earlier stops working." : "")
    }

    private func make(_ list: [Move.Copying]) async throws {
        let answer = try await follow.command(for: list.map(\.service).reduce(into: []) { if !$0.contains($1) { $0.append($1) } })
        withAnimation(.panel) { made = Made(command: answer.command, expiresAt: answer.expiresAt, list: list) }
    }
}
