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
            let newer = made.map { move?.env.replaces($0.expiresAt) == true } == true
            if let made, !newer, time.date <= made.expiresAt || out {
                DialogFrame("Run This on Dokploy’s Server", text: "It sends \(names) here. It works once, within the hour.") {
                    CodeBlock(made.command, title: "Command")
                } footer: { CommandActions(command: made.command) }
                .dialogStep()
            } else {
                DialogFrame(made == nil ? "Copy the Data from Dokploy?" : "Run This on Dokploy’s Server",
                            text: made == nil ? asks(names, again: out) : newer ? newerCommand : "This command is too old by now.") {} footer: {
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

private let newerCommand = "A newer command took the place of this one."

/// What is done with a command that is shown.
private struct CommandActions: View {
    /// Nil while it is on its way.
    let command: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(iOS)
        if let command { ShareLink(item: command) { Text("Share Command") }.dialogButton() }
        #endif
        Button("Done") { dismiss() }.modifier(MainDialogButton(leaves: true))
    }
}

/// What writes on there while everything else has moved.
struct MoveOthers: View {
    let names: [String]

    var body: some View {
        if !names.isEmpty {
            let many = names.count > 1
            Text("\(ImportWords.names(names, max: 4)) \(many ? "were" : "was") not imported and \(many ? "go" : "goes") on running on Dokploy")
                .foregroundStyle(.warning).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The command a switch waits for (ADR 0125 in the main repository): it is run once, and the rest goes by itself. It
/// can be shown again for as long as the switch waits, and closes with that.
struct SwitchCommandDialog: View {
    let follow: MoveFollow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let co = follow.move?.env.cutover, shown = follow.switchCommand
        let says = "\(co?.pause == true ? "The apps there stop and the data comes here" : "It sends the data here"). It works once, within the hour."
        let newer = follow.hasNewerCommand
        DialogFrame("Run This on Dokploy’s Server", text: newer ? newerCommand : shown?.again == true ? "\(says) The command made earlier stops working." : says) {
            if !newer {
                if let others = co?.others, !others.isEmpty { MoveOthers(names: others).type(.body).padding(.bottom, 16) }
                if let made = shown?.made { CodeBlock(made.command, title: "Command") } else if let failure = shown?.failure {
                    PageError(failure) { await follow.makeSwitchCommand() }
                } else { SkeletonRows(1) }
            }
        } footer: {
            if newer {
                Button("Cancel") { dismiss() }.dialogButton(leaves: true)
                WorkButton("Make a New Command", .primary) { await follow.makeSwitchCommand() }.dialogButton().keyboardShortcut(.defaultAction)
            } else { CommandActions(command: shown?.made?.command) }
        }
        // It lives with what follows the move: closed too early, it would be made and never seen.
        .onAppear { follow.showSwitchCommand() }
        // Once it runs, or the switch has ended, there is nothing left to show.
        .onChange(of: co?.waitsForCommand == true, initial: true) { _, waits in if !waits { dismiss() } }
    }
}
