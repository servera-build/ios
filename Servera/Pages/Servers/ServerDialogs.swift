import SwiftUI

/// What a server's menu, or a problem on its page, opens.
enum ServerQuestion: String, Identifiable {
    case details, move, remove
    var id: Self { self }
}

/// What can be done with a server, behind ⋯.
struct ServerMenuItems: View {
    let node: ServerNode
    /// The servers there are besides this one.
    let others: [ServerNode]
    /// There is a newer Servera for it.
    let behind: Bool
    let ask: (ServerQuestion) -> Void
    let command: () -> Void
    /// Offered where there is no list to add one to.
    let add: (() -> Void)?
    let free: () -> Void
    let take: (Bool) async -> Void
    @Environment(Route.self) private var route

    var body: some View {
        let joined = others.contains { !$0.joining }
        if !node.joining {
            Section {
                Button("Details") { ask(.details) }
                Button("Free Up Space", action: free).disabled(!node.online)
                if behind { Button("Update…") { route.open(settings: .updates) } }
            }
            Section {
                if joined || !node.schedulable {
                    Button(node.schedulable ? "Stop Taking New Services" : "Take New Services") { Task { await take(!node.schedulable) } }
                }
                if joined { Button("Move Services Away…") { ask(.move) } }
                if !node.leads { Button("New Join Command…", action: command) }
            }
        } else if !node.leads {
            Section { Button("New Join Command…", action: command) }
        }
        if let add { Section { Button("Add Server…", action: add) } }
        if !node.leads {
            Divider()
            Button("Remove…", role: .destructive) { ask(.remove) }
        }
    }
}

// MARK: - Details

/// What a server is: what somebody looks up now and then, so it is not on its page.
struct ServerDetails: View {
    let node: ServerNode

    private struct Fact: Identifiable {
        let id: String
        let value: String
        var copies = false
        var wrong = false
    }

    private var facts: [Fact] {
        let c = node.capacity
        var list: [Fact] = []
        func add(_ name: String, _ value: String?, copies: Bool = false, wrong: Bool = false) {
            if let value, !value.isEmpty { list.append(Fact(id: name, value: value, copies: copies, wrong: wrong)) }
        }
        func together(_ parts: [String?]) -> String { parts.compactMap { $0.flatMap { $0.isEmpty ? nil : $0 } }.joined(separator: " · ") }
        add("Address", node.publicAddress ?? node.whereabouts, copies: node.publicAddress != nil)
        add("Private address", node.meshAddress, copies: true)
        add("System", together([c?.os, c?.arch]))
        if let cpus = c?.cpus, cpus > 0 { add("Size", together([Format.cores(cpus), c?.memoryBytes.map { Format.bytes($0) }, c?.diskBytes.map { Format.bytes($0) }])) }
        if node.online { add("Load", c?.load1.map(Format.short)) }
        add("Servera", together([node.version, node.leads ? "runs this Servera" : nil]))
        add("Docker", c?.docker)
        add("Joined", node.createdAt.map { Format.dateTime($0, seconds: false) })
        for array in c?.storage?.arrays ?? [] {
            add(array.name, together([array.degraded ? "\(array.active) of \(array.devices) disks" : "Healthy",
                                      array.level.uppercased().replacing("RAID", with: "RAID "), array.sync]), wrong: array.degraded)
        }
        for disk in c?.storage?.disks ?? [] {
            add(disk.device, together([disk.failing ? disk.said ?? "Failing" : "Healthy", disk.wearPercent.map { "\($0)% worn" }]), wrong: disk.failing)
        }
        if c?.storage?.disks?.isEmpty == false { add("Disks checked", c?.storage?.smartCheckedAt.map { Format.ago($0) }) }
        return list
    }

    var body: some View {
        DialogFrame(node.name) {
            VStack(spacing: 0) {
                ForEach(facts) { fact in
                    if fact.id != facts.first?.id { Hairline() }
                    HStack(alignment: .firstTextBaseline, spacing: 24) {
                        Text(fact.id).foregroundStyle(.fgMuted).layoutPriority(1)
                        Text(fact.value).foregroundStyle(fact.wrong ? .danger : .fg).monospacedDigit()
                            .multilineTextAlignment(.trailing).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        if fact.copies {
                            CopyButton(fact.value, label: "Copy \(fact.value)").padding(.vertical, -10).padding(.horizontal, -8)
                                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                        }
                    }
                    .type(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 12)
                }
            }
            .padding(.vertical, -8)
        } footer: {}
    }
}

// MARK: - Move, remove

/// Moves what can move by itself, then names what stays: services whose data moves with them, one by one.
struct ServerMove: View {
    let node: ServerNode
    let servers: ServersModel
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss
    @State private var moved: ServerMoved?

    var body: some View {
        if let moved {
            let count = moved.moved.count
            DialogFrame(count > 0 ? "\(Format.plural(count, "service")) \(count == 1 ? "is" : "are") moving" : "Nothing could move by itself",
                        text: moved.needsVolumeMove.isEmpty ? "Nothing new starts here until you let it."
                            : "These keep data here. Move them one by one: the data is copied first.") {
                if !moved.needsVolumeMove.isEmpty { Pane { staying(moved.needsVolumeMove) } }
            } footer: {
                Button("Done") { dismiss() }.dialogDone()
            }
        } else {
            QuestionFrame("Move Services Away From \(node.name)?",
                          text: "They are deployed on your other servers, and it takes no new ones. Services with a volume stay: you move those one by one, with their data.",
                          action: "Move", danger: false) {
                let done = try await servers.moveAway(from: node)
                withAnimation(.panel) { moved = done }
            }
        }
    }

    /// Each leads to where it is moved.
    @ViewBuilder
    private func staying(_ names: [String]) -> some View {
        let volumes = servers.contents[node.id]?.volumes ?? []
        ForEach(names, id: \.self) { name in
            if let volume = volumes.first(where: { $0.serviceName == name && $0.serviceId != nil }) {
                TextRow(title: Text(name, of: volume.projectName), action: {
                    dismiss()
                    route.go {
                        $0.enter(project: volume.projectId, environment: volume.environmentId)
                        $0.service = volume.serviceId
                        $0.servicePlace = .settings
                        $0.section = "scale"
                    }
                }) { EmptyView() }
            } else {
                Row(name)
            }
        }
    }
}

struct ServerRemove: View {
    let node: ServerNode
    let servers: ServersModel
    let canMove: Bool
    let removed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var moving = false

    var body: some View {
        let contents = servers.contents[node.id]
        if moving {
            ServerMove(node: node, servers: servers)
        } else if canMove, let holds = contents?.holds {
            QuestionFrame("\(node.name) is still in use", text: "\(holds) \(holds.hasPrefix("1 ") && !holds.contains(" and ") ? "is" : "are") on it. Move them to your other servers first.",
                          action: "Move Services…", danger: false) { moving = true }
        } else {
            QuestionFrame("Remove \(node.name)?", text: "It leaves this Servera. It can come back later with a new join command.", action: "Remove") {
                try await servers.remove(node)
                dismiss()
                removed()
            }
        }
    }
}

private extension View {
    /// A main button at the end of a dialog that does no work of its own.
    func dialogDone() -> some View { modifier(DialogDone()) }
}

private struct DialogDone: ViewModifier {
    @Environment(\.fillsActions) private var fills
    func body(content: Content) -> some View {
        if fills { content.buttonStyle(.pill(.primary, .tall, fill: true)) } else { content.buttonStyle(.pill(.primary)) }
    }
}

// MARK: - Joining

/// A new join command replaces the one before it: asked first, then shown once.
struct ServerNewCommand: View {
    let node: ServerNode
    let servers: ServersModel
    @State private var join: ServerJoin?

    var body: some View {
        if let join {
            ServerJoinFrame(join: join, servers: servers)
        } else {
            QuestionFrame("New Join Command for \(node.name)?",
                          text: node.joining ? "The one before it stops working." : "For when the machine was installed anew. What runs on it now loses its connection at once.",
                          action: "Show", danger: false) { join = try await servers.newCommand(node) }
        }
    }
}

/// The command that makes a machine this server, shown once; then that it has arrived.
struct ServerJoinFrame: View {
    let join: ServerJoin
    let servers: ServersModel
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss
    /// It answered before the command was shown: then it has to go away first.
    @State private var wasOnline = false

    var body: some View {
        let joined = !wasOnline && servers.list?.contains { $0.id == join.id && $0.online } == true
        Group {
            if joined {
                DialogFrame("\(join.node.name) has joined") {
                    DrawnCheck(size: 28).foregroundStyle(.success)
                } footer: {
                    Button("Close") { dismiss() }.dialogButton()
                    Button("Open") {
                        dismiss()
                        route.open(server: join.id)
                    }
                    .dialogDone()
                }
            } else {
                DialogFrame("Run This on \(join.node.name)") {
                    VStack(alignment: .leading, spacing: 16) {
                        ServerCommand(join: join)
                        HStack(spacing: 10) {
                            Dot(.warning, busy: true)
                            Text("Waiting for it to join").type(.body).foregroundStyle(.fgMuted)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    #if os(iOS)
                    ShareLink(item: join.joinCommand) { Text("Share Command") }.dialogButton()
                    #endif
                    Button("Done") { dismiss() }.dialogButton()
                }
            }
        }
        .sensoryFeedback(.success, trigger: joined) { $1 }
        .task {
            wasOnline = servers.list?.contains { $0.id == join.id && $0.online } == true
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await servers.load()
                if servers.list?.contains(where: { $0.id == join.id && $0.online }) != true { wasOnline = false }
            }
        }
    }
}

/// One command to copy, and what it needs; whoever shows it sees the machine arrive.
struct ServerCommand: View {
    let join: ServerJoin

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CodeBlock(join.joinCommand, title: "As root, on Ubuntu 24.04 or 26.04")
            Text((join.node.public == false ? "Its router needs nothing opened. What runs on it runs while it is on."
                    : "UDP 51820 has to be open to your other servers, and TCP 80 and 443 to the internet.") + " The command is shown only now.")
                .type(.caption).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Add

/// Add Server: what it is and its name, then one command to run on it. The dialog sees it arrive and
/// says so. A Mac needs no command: the one this runs on is taken here, another from its own app.
struct AddServerDialog: View {
    let servers: ServersModel
    @Environment(\.isWide) private var wide
    @Environment(\.dismiss) private var dismiss
    @State private var kind = Kind.server
    @State private var name = ""
    @State private var presses = 0
    @State private var wrong: String?
    @State private var join: ServerJoin?
    @State private var door: String?

    private enum Kind: CaseIterable, Identifiable {
        case server, computer, mac
        var id: Self { self }
        var title: String {
            switch self {
            case .server: "Server"
            case .computer: "Computer"
            #if os(macOS)
            case .mac: "This Mac"
            #else
            case .mac: "Mac"
            #endif
            }
        }
        var text: String {
            switch self {
            case .server: "In a data center, with a public address"
            case .computer: "At home or in an office, behind a router"
            #if os(macOS)
            case .mac: "Its spare CPU and memory, in a Linux VM"
            #else
            case .mac: "The one you use, without a terminal"
            #endif
            }
        }
    }

    /// Installations nothing can join: the server refuses it as well (ADR 0086, 0099).
    private var alone: String? {
        if door == "cloudflare" || servers.list?.contains(where: { $0.tunnel == true }) == true {
            return "This Servera is reached through a Cloudflare Tunnel, and runs on one server for now."
        }
        return door == "none" ? "This Servera is private, on this computer only. Other servers can join once it is published." : nil
    }

    var body: some View {
        Group {
            if let join {
                ServerJoinFrame(join: join, servers: servers)
            } else if let alone {
                DialogFrame("Add Server", text: alone) {} footer: { Button("Close") { dismiss() }.dialogButton() }
            } else {
                form
            }
        }
        .task {
            struct Me: Decodable, Sendable { let door: String? }
            name = ServerNode.nextName((servers.list ?? []).map(\.name))
            door = (try? await servers.client.get("/me") as Me)?.door
        }
    }

    private var form: some View {
        DialogFrame("Add Server") {
            VStack(alignment: .leading, spacing: 20) {
                let layout = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
                layout {
                    ForEach(Kind.allCases) { k in
                        Choice(k.title, text: k.text, on: kind == k) { withAnimation(.surface) { kind = k } }
                    }
                }
                if kind != .mac {
                    FormField("Name", error: wrong) {
                        Field("Name", text: $name, wrong: wrong != nil) { presses += 1 }
                    }
                } else {
                    #if os(macOS)
                    // It ends with buttons of its own: the room for the dialog's is not needed.
                    ThisMacForm(servers: servers).padding(.bottom, -24)
                    #else
                    Text("Open **Servera for Mac** on it, choose **Add Server** in Servers, then **This Mac**.")
                        .type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                    #endif
                }
            }
            .onChange(of: name) { wrong = nil }
        } footer: {
            if kind != .mac {
                Button("Cancel") { dismiss() }.dialogButton()
                WorkButton("Add", .primary, presses: presses) { try await add() }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            } else {
                #if os(macOS)
                EmptyView()
                #else
                Button("Cancel") { dismiss() }.dialogButton()
                ShareLink(item: URL(string: "https://github.com/servera-build/ios/releases/latest/download/Servera.dmg")!) { Text("Share the Download") }
                    .dialogDone()
                #endif
            }
        }
    }

    private func add() async throws {
        do {
            let added = try await servers.add(name.trimmingCharacters(in: .whitespaces), behindRouter: kind == .computer)
            withAnimation(.panel) { join = added }
        } catch let error as APIError {
            wrong = error.status == 409 ? "Another server has this name" : error.localizedDescription
        }
    }
}
