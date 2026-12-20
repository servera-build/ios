import SwiftUI

/// A server's actions, behind its menu (NodeActions.tsx): placement, moving services away, a new
/// join token, removal; each but the first asks first.
struct NodeActionsMenu: View {
    let node: NodeInfo
    @Binding var toast: Toast?
    let reload: () async -> Void
    let removed: () -> Void
    @Environment(Session.self) private var session
    @State private var confirmDrain = false
    @State private var confirmToken = false
    @State private var confirmRemove = false
    @State private var drained: NodeDrainResult?
    @State private var join: NodeJoin?

    var body: some View {
        Menu {
            if node.schedulable {
                Button("Stop Taking New Services", systemImage: "nosign") { Task { await cordon(false) } }
            } else {
                Button("Take New Services", systemImage: "checkmark.circle") { Task { await cordon(true) } }
            }
            Button("Move Services Away…", systemImage: "truck.box") { confirmDrain = true }
            Button("New Join Token…", systemImage: "key") { confirmToken = true }
            Divider()
            Button("Remove Server…", systemImage: "trash", role: .destructive) { confirmRemove = true }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Actions for \(node.name)")
        .confirmationDialog("Move services away from \(node.name)?", isPresented: $confirmDrain, titleVisibility: .visible) {
            Button("Move Services") { Task { await drain() } }
        } message: {
            Text("It stops taking new services. Services without volumes are redeployed on other servers; services with volumes stay and are moved one by one from their Settings, so their data is copied safely.")
        }
        .confirmationDialog("New join token for \(node.name)?", isPresented: $confirmToken, titleVisibility: .visible) {
            Button("Issue New Token", role: .destructive) { Task { await rotate() } }
        } message: {
            Text("Use this after reinstalling the server. The current token stops working at once and the agent on the old installation is disconnected.")
        }
        .sheet(isPresented: $confirmRemove) {
            TypeToConfirmSheet(title: "Remove \(node.name)?",
                               message: "It leaves the installation and its token stops working. A server that still runs services or holds volumes cannot be removed: move its services away and its databases first.",
                               name: node.name, action: "Remove Server") {
                try await session.client.delete("/nodes/\(node.id.uuidString)")
                toast = Toast(text: "\(node.name) removed")
                await reload()
                removed()
            }
        }
        .sheet(item: Binding(get: { drained.map { NodeDrainSheet.Item(result: $0) } }, set: { if $0 == nil { drained = nil } })) { item in
            NodeDrainSheet(name: node.name, result: item.result)
        }
        .sheet(item: $join) { join in
            NavigationStack {
                PaneScroll { NodeJoinCommand(join: join) }
                    .navigationTitle("New join command for \(node.name)")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { self.join = nil } } }
            }
            // The command is shown once: it goes when the sheet does.
            .interactiveDismissDisabled()
        }
    }

    private func cordon(_ schedulable: Bool) async {
        struct Body: Encodable, Sendable { let schedulable: Bool }
        do {
            try await session.client.patch("/nodes/\(node.id.uuidString)", body: Body(schedulable: schedulable))
            toast = Toast(text: schedulable ? "\(node.name) accepts new services again" : "\(node.name) cordoned")
            await reload()
        } catch {
            toast = Toast(text: homeMessage(error), failed: true)
        }
    }

    private func drain() async {
        do {
            drained = try await session.client.call("POST", "/nodes/\(node.id.uuidString)/drain", body: Empty())
            await reload()
        } catch {
            toast = Toast(text: homeMessage(error), failed: true)
        }
    }

    private func rotate() async {
        do {
            join = try await session.client.call("POST", "/nodes/\(node.id.uuidString)/token", body: Empty())
        } catch {
            toast = Toast(text: homeMessage(error), failed: true)
        }
    }
}

/// What a drain did: the services redeployed elsewhere, and those that stay with their volumes.
private struct NodeDrainSheet: View {
    struct Item: Identifiable {
        let id = UUID()
        let result: NodeDrainResult
    }
    let name: String
    let result: NodeDrainResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PaneScroll {
                Text("It takes no new services until you allow it again.").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                VStack(alignment: .leading, spacing: 4) {
                    Label { Text("Redeployed on other servers").fontWeight(.medium) } icon: { Circle().fill(Theme.success).frame(width: 8, height: 8) }
                    Text(result.moved.isEmpty ? "No service without a volume was running here." : result.moved.joined(separator: ", "))
                        .foregroundStyle(Theme.fgMuted).padding(.leading, 28)
                }
                if !result.needsVolumeMove.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label { Text("Still here, with their volumes").fontWeight(.medium) } icon: { Circle().fill(Theme.warning).frame(width: 8, height: 8) }
                        Text(result.needsVolumeMove.joined(separator: ", ")).foregroundStyle(Theme.fgMuted).padding(.leading, 28)
                        Text("Move each from its Settings → Scale → Server, which copies its volume to the other server.")
                            .font(.ui.caption).foregroundStyle(Theme.fgSubtle).padding(.leading, 28)
                    }
                }
            }
            .font(.ui.subheadline)
            .foregroundStyle(Theme.fg)
            .navigationTitle("Services moved away from \(name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Adding a server: its name, what the machine needs, then its join command, shown once, and
/// whether the machine has connected with it yet.
struct NodeAddSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var busy = false
    @State private var failure: String?
    @State private var join: NodeJoin?
    /// At home or in an office, with no address of its own (ADR 0085): its command says so.
    @State private var behindRouter = false

    var body: some View {
        NavigationStack {
            PaneScroll {
                if let join {
                    NodeJoinCommand(join: join)
                } else {
                    CardList {
                        FieldRow(label: "Name", detail: "Lowercase letters, digits and dashes", text: $name, placeholder: behindRouter ? "home-box" : "worker-2", mono: true)
                        ToggleRow(label: "Behind a router", detail: "At home or in an office. Nothing to open.", isOn: $behindRouter)
                    }
                    NodeRequirements(behindRouter: behindRouter)
                    if let failure { HomeErrorLine(text: failure) }
                    Button { Task { await create() } } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().tint(Theme.accentFg) }
                            Text("Create Join Command")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("Add a server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if join == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
        // The one-time token is forgotten when the sheet closes: it closes only by Done or Cancel.
        .interactiveDismissDisabled(join != nil)
    }

    private func create() async {
        struct Body: Encodable, Sendable { let name: String; let noPublicAddress: Bool }
        busy = true
        defer { busy = false }
        do {
            join = try await session.client.post("/nodes", body: Body(name: name.trimmingCharacters(in: .whitespaces), noPublicAddress: behindRouter))
        } catch {
            failure = homeMessage(error)
        }
    }
}

/// What a machine needs before it can join.
struct NodeRequirements: View {
    var behindRouter = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The machine needs").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
            ForEach(["Ubuntu 24.04 or 26.04, freshly installed, with root or sudo"]
                    + (behindRouter ? ["An internet connection that lets UDP out; no port forwarding",
                                       "To be on when its services should be: they do not move off it"]
                                    : ["UDP 51820 open to the other servers, for the private network",
                                       "TCP 80 and 443 open to the internet, so it can serve domains"]), id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").foregroundStyle(Theme.fgSubtle)
                    Text(line).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
                .font(.ui.subheadline)
            }
        }
    }
}

/// The join command, shown once, and whether the machine has connected with it yet: the servers
/// are read every three seconds while it shows.
struct NodeJoinCommand: View {
    let join: NodeJoin
    @Environment(Session.self) private var session
    @State private var joined = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                StatusDot(tone: joined ? Theme.success : Theme.change, pulsing: !joined)
                if joined {
                    Text("\(Text(join.node.name).fontWeight(.medium)) connected.")
                } else {
                    Text("Waiting for \(Text(join.node.name).fontWeight(.medium)) to connect")
                }
            }
            .font(.ui.body)
            .foregroundStyle(Theme.fg)
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 8) {
                HomeSnippet(code: join.joinCommand, title: "Run as root on the machine")
                Text("The command holds a token that is shown only now; it lets that machine join as \(join.node.name).")
                    .font(.ui.caption).foregroundStyle(Theme.fgMuted)
            }
            if !joined { NodeRequirements(behindRouter: join.joinCommand.contains("--no-public-address")) }
        }
        .sensoryFeedback(.success, trigger: joined)
        .task {
            while !Task.isCancelled, !joined {
                if let nodes: [HomeNodeGlance] = try? await session.client.get("/nodes"),
                   nodes.first(where: { $0.id == join.node.id })?.online == true {
                    withAnimation(.snappy) { joined = true }
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}
