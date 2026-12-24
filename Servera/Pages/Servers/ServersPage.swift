import SwiftUI

/// Every server of the installation. With one, it is that server's page at once.
struct ServersPage: View {
    @Environment(InstallationModel.self) private var model
    @State private var adding = false

    var body: some View {
        let servers = ServersModel.of(model.installation)
        ServersGate(servers: servers) { list in
            let told = servers.told(model.needs)
            if list.isEmpty {
                Page {
                    EmptyState("No servers yet", text: "Your projects run on them.") {
                        Button("Add Server") { adding = true }.buttonStyle(.pill(.primary))
                    }
                }
            } else if list.count == 1 {
                ServerView(node: list[0], servers: servers, told: told, add: { adding = true }).id(list[0].id)
            } else {
                Fleet(list: list.inOrder(told), told: told) { adding = true }
            }
        }
        .dialog(isPresented: $adding, size: .large) { AddServerDialog(servers: servers) }
    }
}

/// One server, at its own address.
struct ServerPage: View {
    let server: UUID
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route

    var body: some View {
        let servers = ServersModel.of(model.installation)
        ServersGate(servers: servers) { list in
            let told = servers.told(model.needs)
            if let node = list.first(where: { $0.id == server }) {
                ServerView(node: node, servers: servers, told: told, pushed: true)
                    .id(server)
                    .onChange(of: node.name, initial: true) { route.names[server] = node.name }
                    .onChange(of: list.count, initial: true) {
                        // The only one is what Servers shows: the way back leads home, not to itself.
                        guard list.count == 1, route.place.server == server else { return }
                        var still = Transaction()
                        still.disablesAnimations = true
                        withTransaction(still) { route.settle { $0.server = nil } }
                    }
            } else {
                Page {
                    EmptyState("This server is not here", text: "It may have been removed.") {
                        Button("Show Servers") { route.home(.servers) }.buttonStyle(.pill())
                    }
                    .notHere { $0.server = nil }
                }
            }
        }
    }
}

/// What a page of servers shows before there are any to show: to whom they are not shown, on their
/// way, and when they could not be read. It keeps them current while it is in view.
private struct ServersGate<Content: View>: View {
    let servers: ServersModel
    @ViewBuilder let content: ([ServerNode]) -> Content
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model

    var body: some View {
        if session.user != nil, !session.isAdmin {
            EmptyState("Only administrators can open this").frame(maxHeight: .infinity)
        } else {
            Group {
                // The list of what needs someone is waited for once, so that nothing moves when it comes.
                if let list = servers.list, model.needs != nil || model.needsUnanswered {
                    content(list)
                } else if servers.list == nil, let failure = servers.failure {
                    Page { PageError(failure) { await servers.load() } }
                } else {
                    ServersShape(count: servers.list?.count ?? servers.lastCount)
                }
            }
            .task { await servers.run() }
            // With its home the way to Servera changes, and with that who can join it.
            .onChange(of: servers.home?.reach) { was, _ in if was != nil { Task { await session.load() } } }
        }
    }
}

/// What the last visit saw, on its way: one server's page, or as many rows.
private struct ServersShape: View {
    let count: Int

    var body: some View {
        Page {
            if count == 1 {
                Groups {
                    Skeleton(width: 200, height: 36, radius: Corner.control)
                    Color.clear.frame(height: 108).frame(maxWidth: .infinity).onPane()
                    SkeletonRows(5, marks: true)
                }
            } else {
                SkeletonRows(min(count, 12))
            }
        }
    }
}

// MARK: - The list

private struct Fleet: View {
    let list: [ServerNode]
    let told: ServersTold
    let add: () -> Void
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size
    /// Those that were waited for while the list was open, and the one that has just joined.
    @State private var waiting: Set<UUID> = []
    @State private var fresh = FreshRow()

    var body: some View {
        Page {
            Groups {
                Pane {
                    if !size.isAccessibilitySize { heads }
                    ForEach(list) { node in
                        FleetRow(node: node, now: node.standing(told), found: node.troubles(told))
                            .fresh(fresh.id == node.id)
                    }
                    ActionRow("Add Server", icon: .plus, action: add)
                }
                #if os(macOS)
                ThisMac()
                #endif
            }
        }
        .onChange(of: list, initial: true) {
            for node in list {
                if node.joining { waiting.insert(node.id) } else if node.online, waiting.remove(node.id) != nil {
                    fresh.mark(node.id)
                }
            }
        }
    }

    /// Over the meters, wherever the rows have them.
    private var heads: some View {
        Figures.columns(wide: wide) { measure in
            Text(measure.label).frame(maxWidth: .infinity, alignment: .leading)
        }
        .type(.caption)
        .foregroundStyle(.fgSubtle)
        .padding(.leading, wide ? 20 : 44)
        .padding(.trailing, 48)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .trailing)
        .accessibilityHidden(true)
    }
}

/// A name and three meters; a word only when it is not simply online.
private struct FleetRow: View {
    let node: ServerNode
    let now: ServerStanding
    let found: [ServerTrouble]
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        Button { route.open(server: node.id) } label: {
            HStack(spacing: 16) {
                Dot(now.tone, busy: now.busy, label: now.word == nil ? "Online" : nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.name).type(.body, .medium).foregroundStyle(.fg).lineLimit(wide ? 1 : 2)
                    if let word = now.word, now.answers || !wide { Text(word).type(.caption).foregroundStyle(ink) }
                    if !wide, now.answers { Figures(node: node, found: found).padding(.top, 4) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if wide {
                    if now.answers { Figures(node: node, found: found) } else if let word = now.word { Text(word).type(.body).foregroundStyle(ink) }
                }
                Chevron()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: Size.row)
            .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Work under way moves its dot; only trouble colours the words.
    private var ink: Ink { !now.busy && (now.tone == .danger || now.tone == .warning) ? now.tone.ink : .fgMuted }
}

/// How full a server is, three times: at the end of a row, or under its name on a phone.
private struct Figures: View {
    let node: ServerNode
    let found: [ServerTrouble]
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Group {
            if size.isAccessibilitySize {
                // Very large type has no room for columns: each figure says what it is of.
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ServerMeasure.allCases) { Text("\($0.label) \(ServerMeasure.share(node.usage($0)))").foregroundStyle(ink($0)) }
                }
            } else {
                Self.columns(wide: wide) { measure in
                    HStack(spacing: 8) {
                        Meter(value: node.usage(measure), tone: found.tone(of: measure), height: 4)
                        Text(ServerMeasure.share(node.usage(measure)))
                            .foregroundStyle(ink(measure))
                            .lineLimit(1)
                            .fixedSize()
                            .frame(minWidth: 36, alignment: .trailing)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(measure.label) \(ServerMeasure.share(node.usage(measure)))")
                }
            }
        }
        .type(.caption)
        .monospacedDigit()
    }

    private func ink(_ measure: ServerMeasure) -> Ink { found.tone(of: measure)?.ink ?? .fgMuted }

    static func columns(wide: Bool, @ViewBuilder _ column: @escaping (ServerMeasure) -> some View) -> some View {
        HStack(spacing: wide ? 24 : 14) {
            ForEach(ServerMeasure.allCases) { column($0).frame(width: wide ? 100 : nil) }
        }
    }
}

/// How full something is.
struct Meter: View {
    /// In percent; nothing is drawn on it where it is not known.
    let value: Double?
    /// That of the trouble it is about.
    var tone: Tone?
    let height: CGFloat

    var body: some View {
        GeometryReader { box in
            Capsule().fill(.surface3)
            if let value {
                Capsule()
                    .fill(tone?.ink ?? .fgMuted)
                    .frame(width: max(min(value / 100, 1) * box.size.width, value > 0 ? 2 : 0))
            }
        }
        .frame(height: height)
        .clipShape(.capsule)
        .animation(.panel, value: value)
        .accessibilityHidden(true)
    }
}
