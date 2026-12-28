import SwiftUI

/// A server: its name and address, how full it is, and what runs on it. Choosing a meter shows how it
/// went, and who takes it.
struct ServerView: View {
    let node: ServerNode
    let servers: ServersModel
    let told: ServersTold
    /// It was opened from the list, so on a phone the bar has its name.
    var pushed = false
    /// Asks for another server, where this is the only one. The page asks, not this view: with two
    /// servers it is a list, and the command to join with must stay.
    var add: (() -> Void)?
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    /// The meter whose day is open, and what the list under it is sorted by: until one is chosen it
    /// follows the trouble.
    @State private var chosen: ServerMeasure?
    @State private var by: ServerMeasure?
    @State private var asking: ServerQuestion?
    @State private var commanding = false
    @State private var freeing = false
    /// What it just freed, said for a moment.
    @State private var freed: Double?
    /// The move of Servera itself that was seen under way here.
    @State private var saw: String?

    private var others: [ServerNode] { (servers.list ?? []).filter { $0.id != node.id } }
    private var canMove: Bool { others.contains(where: \.takesWork) }

    /// The names that lead to it are looked up one by one, so they are asked for only where they are shown.
    private var showsNames: Bool { servers.home?.wasOn(node.id) == true || node.emptied(servers.contents[node.id]) != nil }

    var body: some View {
        let now = node.standing(told)
        Page {
            Groups {
                head(now)
                if node.joining { ServerJoining(node: node, servers: servers) } else { state(now) }
                #if os(macOS)
                if others.isEmpty { ThisMac() }
                #endif
            }
        }
        .dialog(item: $asking) { question in
            answer(question)
        }
        .dialog(isPresented: $commanding, size: .large) { ServerNewCommand(node: node, servers: servers) }
        .task(id: node.joining) {
            guard !node.joining else { return }
            while !Task.isCancelled {
                await servers.loadContents(node.id)
                try? await Task.sleep(for: .seconds(servers.contents[node.id]?.emptying?.runs == true ? 4 : 10))
            }
        }
        .task(id: showsNames) {
            while showsNames, !Task.isCancelled {
                await servers.loadNames(node.id)
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: servers.home?.move, initial: true) { _, move in if let move, move.runs { saw = move.attempt } }
        // Part of the address, so that the dialog a server joins with can lead to it.
        .onChange(of: route.place.section, initial: true) { _, section in
            guard section == Place.moveHome, route.place.server == node.id else { return }
            route.settle { $0.section = nil }
            if !node.joining { asking = .home }
        }
    }

    @ViewBuilder
    private func state(_ now: ServerStanding) -> some View {
        let wrong = node.online ? node.troubles(told) : []
        let ofDisk = wrong.contains(where: \.ofDisk)
        let contents = servers.contents[node.id]
        let away = !node.online && !now.busy
        // Data is all there is to show of one that is away when nothing else is on it, or when Servera
        // itself was restarted since and only its volumes are known.
        let onlyData = away && contents.map { $0.services.isEmpty && !$0.volumes.isEmpty } == true
        let offer: (() -> Void)? = ofDisk || !node.online ? nil : { free() }
        let emptied = node.emptied(contents)
        if let home = servers.home {
            HomeMoveRows(node: node, home: home, servers: servers, saw: saw) { asking = .home }
        }
        if let emptying = contents?.emptying { EmptyingRows(node: node, emptying: emptying, volumes: contents?.volumes ?? [], servers: servers) }
        if let emptied { EmptiedRow(node: node, emptying: emptied, names: servers.names[node.id], home: servers.home) { asking = .remove } }
        ServerWrong(node: node, servers: servers.list ?? [], now: now, contents: contents, found: wrong, named: wide || !pushed, canMove: canMove,
                    leaving: emptied != nil || contents?.emptying?.runs == true, freeing: freeing,
                    free: { free() }, move: { asking = .move }, take: { try await servers.take(node, new: true) })
        if !away {
            ServerMeters(node: node, client: servers.client, answers: now.answers, found: wrong, chosen: Binding(get: { chosen }, set: { choose($0) }))
            if node.builds, let contents { ServerBuilding(contents: contents) }
        }
        ServerTakers(node: node, contents: contents, failure: servers.contentsFailure[node.id], away: away, measure: by ?? (ofDisk || onlyData ? .disk : .memory),
                     freeing: freeing, freed: freed, free: offer) { await servers.loadContents(node.id) }
        if let home = servers.home { FormerHome(node: node, home: home, servers: servers, emptied: emptied != nil) }
    }

    @ViewBuilder
    private func answer(_ question: ServerQuestion) -> some View {
        switch question {
        case .details: ServerDetails(node: node)
        case .move: ServerMove(node: node, servers: servers)
        case .home: MoveHomeQuestion(node: node, servers: servers)
        case .endBuilds: ServerEndBuilds(node: node, servers: servers)
        case .remove: ServerRemove(node: node, servers: servers, canMove: canMove) { route.home(.servers) }
        }
    }

    private func choose(_ measure: ServerMeasure?) {
        withAnimation(.panel) {
            chosen = measure
            by = measure
        }
    }

    private func use(_ use: ServerUse) async {
        do {
            switch use {
            case .open, .close: try await servers.take(node, new: use == .open)
            case .build: try await servers.build(node, on: true)
            case .endBuilds(asks: true): asking = .endBuilds
            case .endBuilds(asks: false): try await servers.build(node, on: false)
            }
        } catch { toasts.fail(error) }
    }

    private func free() {
        guard !freeing else { return }
        // The answer stands with what takes the disk.
        withAnimation(.panel) {
            if chosen != nil { chosen = .disk }
            by = .disk
            freeing = true
        }
        Task {
            do { freed = try await servers.freeSpace(node) } catch { toasts.fail(error) }
            freeing = false
            guard freed != nil else { return }
            try? await Task.sleep(for: .seconds(8))
            withAnimation(.surface) { freed = nil }
        }
    }

    // MARK: Its name

    /// Half as high as the capitals of its name: what stands beside it is in the middle of its first line.
    @ScaledMetric(relativeTo: .title) private var rise = 10.0

    private func head(_ now: ServerStanding) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                if wide, pushed, !others.isEmpty {
                    IconButton(.chevronLeft, "All Servers") { route.farther() }.padding(.leading, -10).padding(.trailing, -6)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + rise }
                }
                Dot(now.tone, busy: now.busy, size: 12, label: now.word ?? "Online")
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + rise }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) { names(now) }
                    VStack(alignment: .leading, spacing: 2) { names(now) }
                }
                Spacer(minLength: 0)
            }
            Menu { ServerMenuItems(node: node, uses: node.uses(several: !others.isEmpty, lost: node.buildsLost(others, servers.contents[node.id])), canMove: canMove, canBeHome: node.canBeHome(servers.home), behind: servers.behind(node), ask: { asking = $0 }, command: { commanding = true },
                                   add: others.isEmpty ? add : nil, offer: servers.contents[node.id].offer, free: free) { await use($0) } } label: {
                Icon(.ellipsis).foregroundStyle(.fg).frame(width: Size.button, height: Size.button)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(QuietRound(filled: true))
            .fixedSize()
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + rise }
            .accessibilityLabel("More for \(node.name)")
            .accessibilityIdentifier("server-menu")
        }
    }

    @ViewBuilder
    private func names(_ now: ServerStanding) -> some View {
        // The bar of a phone has the name of a page that was opened; the page then says how it is.
        let state = now.answers && !now.busy ? "Online" : now.word ?? "Online"
        Text(wide || !pushed ? node.name : state)
            .type(.heading, .semibold)
            .foregroundStyle(.fg)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        if now.busy, let word = now.word {
            if wide || !pushed { Text(word).type(.lead).foregroundStyle(.fgMuted) }
        } else if let address = node.publicAddress {
            CopiedText(address)
        } else if let place = node.whereabouts {
            Text(place).type(.lead).foregroundStyle(.fgMuted)
        }
    }
}

/// Words that are copied when they are pressed, and say so.
private struct CopiedText: View {
    let text: String
    @State private var copies = 0
    @State private var said = false
    @State private var hovered = false

    init(_ text: String) { self.text = text }

    var body: some View {
        Button {
            Clipboard.copy(text)
            copies += 1
        } label: {
            Text(said ? "Copied" : text)
                .type(.lead)
                .monospacedDigit()
                .foregroundStyle(hovered ? .fg : .fgMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.opacity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Copy")
        .accessibilityLabel(said ? "Copied" : "Copy \(text)")
        .sensoryFeedback(.success, trigger: copies)
        .task(id: copies) {
            guard copies > 0 else { return }
            withAnimation(.press) { said = true }
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.press) { said = false }
        }
    }
}

// MARK: - What is wrong

/// What is wrong, worst first, each with the button that mends it. Most servers have none of it.
private struct ServerWrong: View {
    let node: ServerNode
    let servers: [ServerNode]
    let now: ServerStanding
    let contents: ServerContents?
    let found: [ServerTrouble]
    /// The page's head says its name, so how it is stands here.
    let named: Bool
    /// There is a server that can take its services.
    let canMove: Bool
    /// It is being emptied, or was: that it takes no new services goes without saying.
    let leaving: Bool
    let freeing: Bool
    let free: () -> Void
    let move: () -> Void
    let take: () async throws -> Void
    @Environment(Route.self) private var route

    var body: some View {
        let away = !node.online && !now.busy
        let paused = node.online && !node.schedulable && !node.builds && !leaving
        let meanwhile = node.meanwhile(contents, canMove: canMove, servers: servers)
        // What can move leaves a server with a public address by itself.
        let waits = canMove && node.behindRouter && contents?.services.isEmpty == false
        if away && (named || meanwhile != nil) || paused || !found.isEmpty {
            Pane {
                if away {
                    // Without its name its dot stands elsewhere already.
                    if named { Row(now.word ?? "Offline", lead: Dot(.danger), note: meanwhile, whole: true) { if waits { elsewhere } } }
                    else { Row(meanwhile ?? "Offline", whole: true) { if waits { elsewhere } } }
                }
                ForEach(found) { trouble in
                    Row(trouble.title, lead: Dot(trouble.tone), note: trouble.detail, whole: true) { mend(trouble) }
                }
                if paused {
                    Row("Takes no new services", lead: Dot(.neutral), whole: true) { WorkButton("Take New Services", .secondary, .small, action: take) }
                }
            }
        }
    }

    private var elsewhere: some View { Button("Move Services…", action: move).buttonStyle(.pill(.secondary, .small)) }

    @ViewBuilder
    private func mend(_ trouble: ServerTrouble) -> some View {
        switch trouble.kind {
        case .disk, .diskSoon: if let words = freeing ? contents.standing : contents.offer { FreeButton(node: node, words: words, working: freeing, free: free) }
        case .version: Button("Update…") { route.open(settings: .updates) }.buttonStyle(.pill(.secondary, .small))
        case .failingDisk, .raid: if canMove { elsewhere }
        case .mesh, .memory, .builds: EmptyView()
        }
    }
}

private struct FreeButton: View {
    let node: ServerNode
    let words: String
    let working: Bool
    let free: () -> Void

    var body: some View {
        Button(action: free) {
            HStack(spacing: 6) {
                if working { Spinner(size: 14) }
                Text(words)
            }
        }
        .buttonStyle(.pill(.secondary, .small))
        .environment(\.isWorking, working)
        .disabled(working || !node.online)
    }
}

// MARK: - How full it is

/// The three meters; the one that is chosen opens its last day under them.
private struct ServerMeters: View {
    let node: ServerNode
    let client: APIClient
    let answers: Bool
    let found: [ServerTrouble]
    @Binding var chosen: ServerMeasure?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        VStack(spacing: 0) {
            layout {
                ForEach(ServerMeasure.allCases) { measure in
                    if measure != .cpu {
                        Rectangle().fill(.border).frame(width: size.isAccessibilitySize ? nil : 1, height: size.isAccessibilitySize ? 1 : nil)
                    }
                    meter(measure)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let chosen {
                ServerDay(node: node, client: client, measure: chosen, answers: answers).transition(.opacity)
            }
        }
        .onPane()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Usage")
    }

    private func meter(_ measure: ServerMeasure) -> some View {
        let value = answers ? node.usage(measure) : nil
        return Button { chosen = chosen == measure ? nil : measure } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(measure.label).type(.caption).foregroundStyle(.fgMuted)
                Text(ServerMeasure.share(value))
                    .type(.heading, .semibold)
                    .monospacedDigit()
                    .foregroundStyle(found.tone(of: measure)?.ink ?? .fg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Meter(value: value, tone: found.tone(of: measure), height: 6).padding(.top, 12)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(chosen == nil || chosen == measure ? 1 : 0.5)
            .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(measure.label)
        .accessibilityValue(ServerMeasure.share(value))
        .accessibilityAddTraits(chosen == measure ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("meter-\(measure.rawValue)")
    }
}

// MARK: - What it builds

/// What a build server builds now, each leading to its deployment.
private struct ServerBuilding: View {
    let contents: ServerContents
    @Environment(Route.self) private var route

    var body: some View {
        let building = contents.building ?? []
        Ticking(every: building.isEmpty ? 60 : 1) { now in
            Pane("Building") {
                ForEach(building, id: \.deploymentId) { b in
                    let time = Format.stopwatch(now.timeIntervalSince(b.startedAt))
                    // Two builds of one service differ only in where it belongs: that is never cut.
                    ViewThatFits(in: .horizontal) {
                        TextRow(title: Text(b.serviceName, of: b.of), value: time, action: { route.go(b.open) }) { mark(b) }
                        TextRow(title: Text(b.serviceName, of: nil), note: b.of, value: time, lines: 2, action: { route.go(b.open) }) { mark(b) }
                    }
                }
                if building.isEmpty { EmptyRow(contents.buildsNothing) }
            }
        }
    }

    private func mark(_ b: ServerContents.Build) -> some View {
        ServiceIcon(kind: b.serviceKind, template: b.serviceTemplate, icon: b.serviceIcon, sourceType: b.sourceType, repo: b.repo, image: b.image, size: 24)
    }
}

// MARK: - What runs on it

/// What takes the measure, the largest first, each leading to its service.
private struct ServerTakers: View {
    let node: ServerNode
    let contents: ServerContents?
    let failure: String?
    /// It does not answer, and is not just restarting.
    let away: Bool
    let measure: ServerMeasure
    let freeing: Bool
    let freed: Double?
    /// Offered here while it answers, unless a problem above offers it already.
    let free: (() -> Void)?
    let retry: () async -> Void
    @Environment(Route.self) private var route
    @State private var all = false
    private let few = 10

    var body: some View {
        if let contents {
            let list = contents.reported || measure == .disk ? ServerTaker.of(node, contents, measure) : []
            let named = list.filter { $0.what != .rest }
            // Old images are what goes first: the button stands with them, or with the rest where they are not told apart.
            let frees = measure != .disk ? nil : list.contains { $0.id == ServerTaker.images } ? ServerTaker.images : "rest"
            // Where the button stands is always in view.
            let shown = all || named.count <= few + 1 ? named : named.enumerated().filter { $0.offset < few || $0.element.id == frees }.map(\.element)
            // Said above: nothing waits for it, or it is there to build.
            if !list.isEmpty || !contents.reported || !away && !node.builds {
                Pane(list.isEmpty || !node.online && measure != .disk ? nil : measure.label) {
                    ForEach(shown) { taker in
                        if taker.id == frees { freeable(taker) } else {
                            TextRow(title: Text(taker.name, of: taker.of), note: taker.trouble?.text, tone: taker.trouble?.tone, value: taker.figure, inLine: true,
                                    action: taker.open.map { open in { route.go(open) } }) { mark(taker) }
                        }
                    }
                    if shown.count < named.count {
                        ActionRow("Show \(named.count - shown.count) More", icon: .chevronDown) { withAnimation(.panel) { all = true } }
                    }
                    ForEach(list.filter { $0.what == .rest }) { taker in
                        if taker.id == frees { freeable(taker) } else { TextRow(title: Text(taker.name, of: nil), value: taker.figure, inLine: true) { mark(taker) } }
                    }
                    if list.isEmpty {
                        EmptyRow(contents.reported ? "Nothing runs here" : "What runs here shows \(node.online ? "in a moment" : "once it is back")")
                    }
                }
                .animation(.panel, value: measure)
            }
        } else if let failure {
            Pane { UnreadRow("What runs here", failure, retry: retry) }
        } else {
            // As many as there will be, where they will be.
            let count = measure == .disk ? (node.volumes ?? 0) + 1 : node.services ?? 0
            SkeletonRows(max(1, min(count, few)), marks: count > 0).padding(.top, count > 0 ? 42 : 0)
        }
    }

    /// What Free Up Space is about, with its button and what it freed.
    private func freeable(_ taker: ServerTaker) -> some View {
        let said = freed.map { $0 > 0 ? "\(Format.bytes($0)) freed" : "Nothing to free" }
        return Group {
            if let free, let words = freeing ? contents.standing : contents.offer {
                TextRow(title: Text(taker.name, of: nil), value: said ?? taker.figure) { mark(taker) } trail: {
                    FreeButton(node: node, words: words, working: freeing, free: free)
                }
            } else {
                TextRow(title: Text(taker.name, of: nil), value: said ?? taker.figure, inLine: true) { mark(taker) }
            }
        }
    }

    @ViewBuilder
    private func mark(_ taker: ServerTaker) -> some View {
        if let s = taker.look {
            ServiceIcon(kind: s.kind, template: s.template, icon: s.icon, sourceType: s.sourceType, repo: s.repo, image: s.image, size: 24)
        } else {
            let glyph: Icons = switch taker.what {
            case .work: .hammer
            case .container: .box
            case .kept: .package
            case .rest: .layers
            case .service, .volume: .hardDrive
            }
            Icon(glyph).foregroundStyle(.fgMuted).frame(width: 24, height: 24)
        }
    }
}

// MARK: - One that has not joined

/// Its command was shown once, when it was added: a new one takes its place.
private struct ServerJoining: View {
    let node: ServerNode
    let servers: ServersModel
    @State private var join: ServerJoin?

    var body: some View {
        if let join {
            ServerCommand(join: join)
        } else {
            Pane {
                EmptyRow("Its join command was shown once") {
                    WorkButton("New Join Command", .primary, .small) { join = try await servers.newCommand(node) }
                }
            }
        }
    }
}
