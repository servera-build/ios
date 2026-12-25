import SwiftUI

// Servera itself on its way from one server to another (ADR 0115), as the dashboard shows it
// (web/src/features/nodes/MoveHome.tsx). What is decided about it is in HomeSteps.swift.

/// Asks whether Servera moves to this server, or says what keeps it from that.
struct MoveHomeQuestion: View {
    let node: ServerNode
    let servers: ServersModel
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var proof: Proof?
    @State private var identity = Identity()
    @State private var check: HomeCheck?
    /// Why it could not be looked at, or the old copy not be deleted.
    @State private var failure: String?
    @Environment(\.dynamicTypeSize) private var size
    private var opens: String? { servers.home?.opens(door: session.door) }

    var body: some View {
        Group {
            if let check, check.clear {
                QuestionFrame("Move Servera to \(node.name)?", text: check.question, action: "Move", danger: false) {
                    guard let proof else { return }
                    try await proof.run { try await servers.moveHome(to: node, identity) }
                    dismiss()
                } content: {
                    if let opens {
                        Text("Your apps and the dashboard then open to everyone at \(Text(verbatim: size.isAccessibilitySize || opens.count > 20 ? opens.breaking : opens).fontWeight(.medium).foregroundStyle(.fg)). The dashboard asks for a sign-in.")
                            .type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                    OwnerFields(identity: $identity)
                }
            } else {
                notYet
            }
        }
        .modifier(Asking(proof: $proof))
        .task { await look() }
    }

    private var notYet: some View {
        DialogFrame(check == nil ? "Move Servera to \(node.name)?" : "Servera Cannot Move to \(node.name) Yet") {
            VStack(alignment: .leading, spacing: 16) {
                if let check {
                    Pane { ForEach(check.problems ?? [], id: \.self) { Row($0, lead: Dot(.warning), whole: true) } }
                } else if failure == nil {
                    SkeletonRows(2)
                }
                if let failure {
                    Text(failure).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            if check?.copyThere == true {
                WorkButton("Delete Old Copy", .danger) {
                    do { try await servers.deleteHomeCopy(on: node) } catch {
                        withAnimation(.panel) { failure = error.said }
                        return
                    }
                    await look()
                }
            } else if check != nil || failure != nil {
                WorkButton("Check Again", .primary) { await look() }.keyboardShortcut(.defaultAction)
            }
        }
        // Its state is of now, whatever the page behind it knows.
        .environment(\.isAway, false)
    }

    private func look() async {
        // Whether it asks for a code, and whom it opens to, is of now too.
        async let me: Void = session.load()
        async let home: Void = servers.loadHome()
        do {
            let fresh = try await servers.checkHome(node)
            _ = await (me, home)
            withAnimation(.panel) { (check, failure) = (fresh, nil) }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            withAnimation(.panel) { failure = error.said }
        }
    }
}

/// The move on the pages of the two servers it is about, until it has come through.
struct HomeMoveRows: View {
    let node: ServerNode
    let home: SystemHome
    let servers: ServersModel
    /// The move this page saw under way: it ticks off its last step before it leaves.
    let saw: String?
    let again: () -> Void
    @Environment(Route.self) private var route

    var body: some View {
        Group {
            if let move = home.move, node.id == move.toId || node.id == move.fromId {
                if move.failedLately(), home.nodeId != move.toId {
                    if node.id == move.toId {
                        Pane {
                            Row("Servera did not move here, and runs on \(move.fromName)", lead: Dot(.danger), note: move.error, whole: true) {
                                Button("Try Again", action: again).buttonStyle(.pill(.secondary, .small))
                            }
                        }
                    } else {
                        Pane { Row("Servera did not move to \(move.toName)", lead: Dot(.danger), note: move.error, whole: true) { route.open(server: move.toId) } }
                        through
                    }
                } else if move.runs || move.state == "done" && saw == move.attempt {
                    // Its steps say how far it is; what is left of the address comes after.
                    steps(move)
                } else {
                    through
                }
            } else {
                through
            }
        }
        // That nobody answers is part of it: what is known of the move is no less true.
        .environment(\.isAway, false)
    }

    /// Visitors reach Servera through the server it was on, until its address has moved too.
    @ViewBuilder
    private var through: some View {
        if let address = home.address, node.id == home.nodeId {
            Pane {
                Row("Visitors still come in through \(address.through)", lead: Dot(address.problem == nil ? .neutral : .warning, busy: address.problem == nil),
                    note: address.note, whole: true)
            }
        }
    }

    private func steps(_ move: HomeMove) -> some View {
        Pane(move.runs ? "Moving Servera to \(move.toName)" : "Servera Runs on \(move.toName)") {
            ForEach(move.steps(away: servers.homeAway)) { step in
                StepRow(title: step.name, state: step.stage, value: step.value, why: step.note, tone: nil)
            }
            if !move.runs, node.id != move.fromId {
                Row("What is left on \(move.fromName)") { route.open(server: move.fromId) }
            }
        } action: {
            if move.cancellable, !servers.homeAway {
                WorkButton("Cancel", .secondary, .small) { try await servers.cancelHomeMove() }
            }
        }
    }
}

/// What still leads to a server that Servera moved away from, or that was emptied, and Servera's old copy there.
struct FormerHome: View {
    let node: ServerNode
    let home: SystemHome
    let servers: ServersModel
    let emptied: Bool
    @Environment(\.isWide) private var wide
    @State private var dropping = false

    var body: some View {
        if home.wasOn(node.id) || emptied, let names = servers.names[node.id], !names.names.isEmpty || names.unread?.isEmpty == false {
            Pane("Names That Lead Here") {
                ForEach(Array(names.names.enumerated()), id: \.offset) { _, name in
                    Row(name.record, lead: EmptyView(), note: name.purpose, value: name.says, whole: true)
                }
                ForEach(names.unread ?? [], id: \.self) { Row($0, lead: EmptyView(), value: "Could not be looked up", whole: true) }
            } action: {
                if names.own, let to = names.toName {
                    WorkButton("Point to \(to)", .secondary, .small) { try await servers.pointNames(of: node) }
                } else if let to = names.to, !to.isEmpty, !names.names.isEmpty {
                    HStack(spacing: 0) {
                        Text(wide ? "Point them to \(to)" : to).type(.caption).foregroundStyle(.fgMuted).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                        CopyButton(to, label: "Copy \(to)").padding(.vertical, -10).padding(.trailing, -12)
                    }
                }
            }
        }
        if home.hasCopy(on: node.id) {
            Pane {
                Row("Servera’s copy from before the move", whole: true) {
                    Button("Delete…") { dropping = true }.buttonStyle(.pill(.secondary, .small)).disabled(!node.online)
                }
            }
            .confirm("Delete the Copy on \(node.name)?", isPresented: $dropping,
                     text: "It is everything Servera had here when it moved to \(home.name). After that the way back is a move back.", action: "Delete") {
                try await servers.deleteHomeCopy(on: node)
            }
        }
    }
}
