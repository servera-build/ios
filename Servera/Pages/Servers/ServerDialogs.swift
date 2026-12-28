import SwiftUI

/// What a server's menu, or a problem on its page, opens.
enum ServerQuestion: String, Identifiable {
    case details, move, home, endBuilds, remove
    var id: Self { self }
}

/// What can be done with a server, behind ⋯.
struct ServerMenuItems: View {
    let node: ServerNode
    let uses: [ServerUse]
    /// Another server can take its services now.
    let canMove: Bool
    /// Servera itself can move to it.
    let canBeHome: Bool
    /// There is a newer Servera for it.
    let behind: Bool
    let ask: (ServerQuestion) -> Void
    let command: () -> Void
    /// Offered where there is no list to add one to.
    let add: (() -> Void)?
    /// What there is to free, in the button's words; nil when there is nothing.
    let offer: String?
    let free: () -> Void
    let use: (ServerUse) async -> Void
    @Environment(Route.self) private var route

    var body: some View {
        if !node.joining {
            Section {
                Button("Details") { ask(.details) }
                if let offer { Button(offer, action: free).disabled(!node.online) }
                if behind { Button("Update…") { route.open(settings: .updates) } }
            }
            Section {
                ForEach(uses, id: \.self) { use in
                    Button(use.label) { Task { await self.use(use) } }
                }
                if canMove { Button("Move Services…") { ask(.move) } }
                if canBeHome { Button("Move Servera Here…") { ask(.home) } }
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
        add("Private address", node.meshAddress, copies: true)
        add("System", together([c?.os, c?.arch]))
        if let cpus = c?.cpus, cpus > 0 { add("Size", together([Format.cores(cpus), c?.memoryBytes.map { Format.bytes($0) }, c?.diskBytes.map { Format.bytes($0) }])) }
        add("Servera", together([node.version, node.leads ? "runs this dashboard" : nil]))
        add("Docker", c?.docker)
        add("Joined", node.createdAt.map { Format.dateTime($0, seconds: false) })
        for fact in c?.storage?.facts() ?? [] { add(fact.name, fact.says, wrong: fact.wrong) }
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

// MARK: - Builds, move, remove

/// It is the last build server, and services are set to use one, as far as is known.
struct ServerEndBuilds: View {
    let node: ServerNode
    let servers: ServersModel
    /// What it asked with stands until it has closed: by then the server builds no longer.
    @State private var lost: String?
    @Environment(\.dismiss) private var dismiss

    init(node: ServerNode, servers: ServersModel) {
        self.node = node
        self.servers = servers
        _lost = State(initialValue: node.buildsLost(servers.list ?? [], servers.contents[node.id]))
    }

    var body: some View {
        QuestionFrame("Stop Using \(node.name) as Build Server?", text: lost, action: "Stop", danger: false) {
            try await servers.build(node, on: false)
            dismiss()
        }
    }
}

/// Everything on a server moves to another one, its data with it. Off one that is away only what keeps none, and so
/// at an installation from before the data could go along.
struct ServerMove: View {
    let node: ServerNode
    let servers: ServersModel

    var body: some View {
        if node.online, servers.movesHome != false { ServerEmpty(node: node, servers: servers) } else { ServerLeave(node: node, servers: servers) }
    }
}

/// Moves what can move by itself, then names what stays: services whose data is on it.
private struct ServerLeave: View {
    let node: ServerNode
    let servers: ServersModel
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss
    @State private var moved: ServerMoved?

    var body: some View {
        if let moved {
            let count = moved.moved.count
            let stays = !moved.needsVolumeMove.isEmpty
            DialogFrame(count > 0 ? "\(Format.plural(count, "service")) \(count == 1 ? "is" : "are") moving" : stays ? "Nothing could move by itself" : "Nothing runs on it",
                        text: !stays ? "Nothing new starts here until you let it."
                            : node.online ? "These keep data here. Move them one by one: the data is copied first."
                            : "These keep data here. Bring it back, or restore their latest backup on another server.") {
                if stays { Pane { staying(moved.needsVolumeMove) } }
            } footer: {
                Button("Done") { dismiss() }.modifier(MainDialogButton(leaves: true))
            }
        } else {
            QuestionFrame("Move Services From \(node.name)?",
                          text: "They are deployed on your other servers, and it takes no new ones. Services with a volume stay: \(node.online ? "you move those one by one, with their data." : "their data is on it.")",
                          action: "Move", danger: false) {
                let done = try await servers.moveAway(from: node)
                withAnimation(.panel) { moved = done }
            }
        }
    }

    /// Each leads to where it is moved.
    @ViewBuilder
    private func staying(_ names: [String]) -> some View {
        // One name can be a service of several projects, and one service can keep several volumes.
        let kept = (servers.contents[node.id]?.volumes ?? []).filter { $0.serviceId != nil && names.contains($0.serviceName ?? "") }
        let once = kept.indices.filter { i in !kept[..<i].contains { $0.serviceId == kept[i].serviceId && $0.environmentId == kept[i].environmentId } }.map { kept[$0] }
        ForEach(once, id: \.id) { volume in
            TextRow(title: Text(volume.serviceName ?? volume.name, of: volume.projectName), action: {
                dismiss()
                route.go {
                    $0.enter(project: volume.projectId, environment: volume.environmentId)
                    $0.service = volume.serviceId
                    $0.servicePlace = .settings
                    $0.section = "scale"
                }
            }) { EmptyView() }
        }
        ForEach(Set(names).subtracting(once.compactMap(\.serviceName)).sorted(), id: \.self) { Row($0) }
    }
}

struct ServerRemove: View {
    let node: ServerNode
    let servers: ServersModel
    let canMove: Bool
    let removed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var moving = false

    /// What goes with it is known, and what leads to it was asked for.
    private var known: Bool { node.joining || servers.contents[node.id] != nil && (node.leads || servers.namesAsked.contains(node.id)) }

    var body: some View {
        Group {
            #if os(macOS)
            // It may be this Mac.
            AsksAgain { remove in content(remove) }
            #else
            content { try await $0() }
            #endif
        }
        .task { if !node.joining, !node.leads { await servers.loadNames(node.id) } }
    }

    @ViewBuilder
    private func content(_ remove: @escaping @MainActor (@MainActor () async throws -> Void) async throws -> Void) -> some View {
        let contents = servers.contents[node.id]
        let services = contents?.services.count ?? node.services ?? 0, volumes = contents?.volumes.count ?? node.volumes ?? 0
        if moving {
            ServerMove(node: node, servers: servers)
        } else if services + volumes > 0 {
            inUse(services, volumes)
        } else {
            QuestionFrame("Remove \(node.name)?", text: node.joining ? "Its join command stops working." : "It leaves this Servera\(here ? ", and what it ran is deleted from this Mac" : ""). \(contents?.lost ?? "To have it back, add it again.")",
                          action: "Remove", ready: known) {
                try await remove {
                    try await servers.remove(node) {
                        dismiss()
                        removed()
                    }
                }
            } content: {
                if let contents, let lost = node.buildsLost(servers.list ?? [], contents) {
                    Text(lost).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                }
                // A name that leads to a server stops with it.
                if !node.joining, !node.leads, servers.namesAsked.contains(node.id) {
                    let names = servers.names[node.id]
                    ForEach([names?.warning, NodeNames.doubt(names)].compactMap(\.self), id: \.self) {
                        HostName($0).type(.body).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// It is this Mac: its Linux goes with it.
    private var here: Bool {
        #if os(macOS)
        HostClient.shared.status?.nodeID == node.id
        #else
        false
        #endif
    }

    private func inUse(_ services: Int, _ volumes: Int) -> some View {
        let holds = [services > 0 ? Format.plural(services, "service") : nil, volumes > 0 ? Format.plural(volumes, "volume") : nil].compactMap(\.self).joined(separator: " and ")
        let one = services + volumes == 1
        // Data is copied off a server that answers, never off one that is away.
        let stuck = !node.online && volumes > 0
        let movable = canMove && !stuck
        let first = stuck ? "Data is moved only while the server is online: bring it back, or delete what keeps data on it."
            : movable ? "Move \(one ? "it" : "them") to another server first."
            : "No other server can take \(one ? "it" : "them") now."
        return DialogFrame("\(node.name) Is Still in Use", text: "\(holds) \(one ? "is" : "are") on it. \(first)") {} footer: {
            Button(movable ? "Cancel" : "Close") { dismiss() }.dialogButton(leaves: true)
            if movable { Button("Move Services…") { withAnimation(.panel) { moving = true } }.dialogDone() }
        }
    }
}

private extension View {
    /// A main button at the end of a dialog that does no work of its own.
    func dialogDone() -> some View { modifier(MainDialogButton()) }
}

// MARK: - Joining

/// A new join command replaces the one before it: asked first, then shown once.
struct ServerNewCommand: View {
    let node: ServerNode
    let servers: ServersModel
    @State private var join: ServerJoin?

    var body: some View {
        if let join {
            ServerJoinFrame(join: join, servers: servers, here: true)
        } else {
            QuestionFrame("New Join Command for \(node.name)?",
                          text: node.joining ? "The one before it stops working." : "For when it was installed anew. What runs on it now loses its connection at once.",
                          action: "Show", danger: false) { join = try await servers.newCommand(node) }
        }
    }
}

/// The command that makes a machine this server, shown once; then that it has arrived.
struct ServerJoinFrame: View {
    let join: ServerJoin
    let servers: ServersModel
    /// It is shown over its own page: there is nothing to open.
    var here = false
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    /// The next question is asked once this one is gone.
    @State private var goesOn = false

    var body: some View {
        let joined = servers.list?.contains { $0.id == join.id && $0.online } == true
        // Joined to an installation on somebody's computer, it is there for Servera to move to.
        let home = servers.lead
        let moves = home != nil && DialsOut.fromComputer(door: session.door, lead: home) && join.node.public != false && servers.movesHome != false
        Group {
            if joined {
                DialogFrame("\(join.node.name) Joined",
                            text: home.flatMap { moves ? "Servera itself still runs on \($0.name). Move it here, then your projects, and \($0.name) can be switched off." : nil }) {} footer: {
                    Button(moves ? "Not Now" : "Close") { dismiss() }.dialogButton(leaves: true)
                    if moves {
                        Button("Move Servera Here…") {
                            goesOn = true
                            dismiss()
                        }
                        .dialogDone()
                    } else if !here {
                        Button("Open") {
                            dismiss()
                            route.open(server: join.id)
                        }
                        .dialogDone()
                    }
                }
                .done()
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
                    Button("Done") { dismiss() }.dialogButton(leaves: true)
                }
            }
        }
        .sensoryFeedback(.success, trigger: joined) { $1 }
        .onDisappear { if goesOn { route.open(server: join.id, asking: true) } }
        .task { await session.load() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await servers.load()
            }
        }
    }
}

/// One command to copy, and what it needs; whoever shows it sees the machine arrive.
struct ServerCommand: View {
    let join: ServerJoin
    @Environment(Session.self) private var session

    private var needs: String {
        if join.node.public == false { return "Its router needs nothing opened. What runs on it runs while it is on." }
        return DialsOut.from(door: session.door) ? "Its firewall has to let in UDP 51820, and TCP 80 and 443."
            : "UDP 51820 has to be open to your other servers, and TCP 80 and 443 to the internet."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CodeBlock(join.joinCommand, title: "As root, on Ubuntu 24.04 or 26.04")
            Text("\(needs) The command is shown only now.")
                .type(.caption).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Add

/// Add Server: what it is and its name, then one command to run on it. The dialog sees it arrive and
/// says so. A Mac needs no command: the one this runs on is taken here, another from its own app. An
/// installation without an address of its own asks for the server's: it connects to that. On somebody's computer
/// nothing else can join it.
struct AddServerDialog: View {
    let servers: ServersModel
    @Environment(Session.self) private var session
    @Environment(\.isWide) private var wide
    @Environment(\.dismiss) private var dismiss
    @State private var kind = Kind.server
    @State private var name = ""
    @State private var address = ""
    @State private var wrong: String?
    @State private var wrongAddress: String?
    @State private var join: ServerJoin?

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

    /// It has to know where the server is.
    private var byAddress: Bool { DialsOut.from(door: session.door) && kind == .server }
    private var onlyServer: Bool { DialsOut.fromComputer(door: session.door, lead: servers.lead) }

    /// Nothing could join one of these before Servera could move (ADR 0115), and such a server refuses it still.
    private var alone: String? {
        guard servers.movesHome == false else { return nil }
        if session.door == "cloudflare" {
            return "This Servera is reached through a Cloudflare Tunnel, and runs on one server for now."
        }
        return session.isPrivate ? "This Servera is private, on this computer only. Other servers cannot join it." : nil
    }

    var body: some View {
        Group {
            if let join {
                ServerJoinFrame(join: join, servers: servers)
            } else if let alone {
                DialogFrame("Add Server", text: alone) {} footer: { Button("Close") { dismiss() }.dialogButton(leaves: true) }
            } else {
                form
            }
        }
        .task {
            name = ServerNode.nextName((servers.list ?? []).map(\.name))
            // It may be reached another way by now.
            await session.load()
            if DialsOut.from(door: session.door), servers.movesHome == nil { await servers.loadHome() }
        }
    }

    private var form: some View {
        DialogFrame("Add Server") {
            VStack(alignment: .leading, spacing: 20) {
                if !onlyServer {
                    let layout = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
                    layout {
                        ForEach(Kind.allCases) { k in
                            Choice(k.title, text: k.text, on: kind == k) {
                                (wrong, wrongAddress) = (nil, nil)
                                withAnimation(.surface) { kind = k }
                            }
                        }
                    }
                }
                if byAddress {
                    FormField("Public IPv4 address", error: wrongAddress, wants: DialsOut.isAddress(address.trimmed) ? nil : "Enter its address, such as 203.0.113.10") {
                        Field("Public IPv4 address", text: $address, prompt: "203.0.113.10", wrong: wrongAddress != nil, focusesFirst: onlyServer).asIdentifier()
                            #if os(iOS)
                            .keyboardType(.numbersAndPunctuation)
                            #endif
                    }
                }
                if kind != .mac {
                    FormField("Name", error: wrong, wants: name.trimmed.isEmpty ? "Enter a name" : nil) {
                        Field("Name", text: $name, wrong: wrong != nil).asIdentifier()
                    }
                } else {
                    #if os(macOS)
                    // It ends with buttons of its own: the room for the dialog's is not needed.
                    ThisMacForm(servers: servers).padding(.bottom, -24)
                    #else
                    Text("Open **Servera for Mac** on it, go to **Servers** and press **Use This Mac**.")
                        .type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                    #endif
                }
            }
            .onChange(of: onlyServer) { if onlyServer { kind = .server } }
            .onChange(of: name) { (wrong, wrongAddress) = (nil, nil) }
            .onChange(of: address) { (wrong, wrongAddress) = (nil, nil) }
        } footer: {
            if kind != .mac {
                Button("Cancel") { dismiss() }.dialogButton(leaves: true)
                WorkButton("Add", .primary) { try await add() }
            } else {
                #if os(macOS)
                EmptyView()
                #else
                Button("Cancel") { dismiss() }.dialogButton(leaves: true)
                ShareLink(item: URL(string: "https://github.com/servera-build/ios/releases/latest/download/Servera.dmg")!) { Text("Share the Download") }
                    .dialogDone()
                #endif
            }
        }
    }

    private func add() async throws {
        do {
            let added = byAddress ? try await servers.add(name.trimmed, address: address.trimmed) : try await servers.add(name.trimmed, behindRouter: kind == .computer)
            withAnimation(.panel) { join = added }
        } catch let error as APIError {
            // A conflict is a name that is taken; what is wrong with the address is said as such (422).
            if error.status == 409 { wrong = "Another server has this name" } else if byAddress { wrongAddress = error.said } else { wrong = error.said }
        }
    }
}
