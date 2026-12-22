import SwiftUI

/// A server: its name and address, how full it is, and what runs on it. Choosing a meter shows how it
/// went, and who takes it.
struct ServerView: View {
    let node: ServerNode
    let servers: ServersModel
    let told: ServersTold
    /// It was opened from the list, so on a phone the bar has its name.
    var pushed = false
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide
    /// The meter whose day is open, and what the list under it is sorted by: until one is chosen it
    /// follows the trouble.
    @State private var chosen: ServerMeasure?
    @State private var by: ServerMeasure?
    @State private var asking: ServerQuestion?
    @State private var commanding = false
    @State private var adding = false
    @State private var freeing = false
    /// What it just freed, said for a moment.
    @State private var freed: Double?

    private var others: [ServerNode] { (servers.list ?? []).filter { $0.id != node.id } }
    private var canMove: Bool { others.contains(where: \.takesWork) }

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
        .dialog(isPresented: $adding, size: .large) { AddServerDialog(servers: servers) }
        .task(id: node.joining) {
            guard !node.joining else { return }
            while !Task.isCancelled {
                await servers.loadContents(node.id)
                try? await Task.sleep(for: .seconds(10))
            }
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
        ServerWrong(node: node, now: now, contents: contents, found: wrong, named: wide || !pushed, canMove: canMove, freeing: freeing,
                    free: { free() }, move: { asking = .move }, take: { try await servers.take(node, new: true) })
        ServerMeters(node: node, client: servers.client, answers: now.answers, chosen: Binding(get: { chosen }, set: { choose($0) }))
        ServerTakers(node: node, contents: contents, failure: servers.contentsFailure[node.id], away: away, measure: by ?? (ofDisk || onlyData ? .disk : .memory),
                     freeing: freeing, freed: freed, free: offer) { await servers.loadContents(node.id) }
    }

    @ViewBuilder
    private func answer(_ question: ServerQuestion) -> some View {
        switch question {
        case .details: ServerDetails(node: node)
        case .move: ServerMove(node: node, servers: servers)
        case .remove: ServerRemove(node: node, servers: servers, canMove: canMove) { route.home(.servers) }
        }
    }

    private func choose(_ measure: ServerMeasure?) {
        withAnimation(.panel) {
            chosen = measure
            by = measure
        }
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
                Dot(wide || !pushed ? now.tone : now.answers && !now.busy ? .success : now.tone, busy: now.busy, size: 12, label: now.word ?? "Online")
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + rise }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) { names(now) }
                    VStack(alignment: .leading, spacing: 2) { names(now) }
                }
                Spacer(minLength: 0)
            }
            Menu { ServerMenuItems(node: node, several: !others.isEmpty, canMove: canMove, behind: servers.behind(node), ask: { asking = $0 }, command: { commanding = true },
                                   add: others.isEmpty ? { adding = true } : nil, free: free) { new in
                do { try await servers.take(node, new: new) } catch { toasts.fail(error) }
            } } label: {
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
    let now: ServerStanding
    let contents: ServerContents?
    let found: [ServerTrouble]
    /// The page's head says its name, so how it is stands here.
    let named: Bool
    /// There is a server that can take its services.
    let canMove: Bool
    let freeing: Bool
    let free: () -> Void
    let move: () -> Void
    let take: () async throws -> Void
    @Environment(Route.self) private var route

    var body: some View {
        let away = !node.online && !now.busy
        let paused = node.online && !node.schedulable
        let meanwhile = node.meanwhile(contents, canMove: canMove)
        // What can move leaves a server with a public address by itself.
        let waits = canMove && node.behindRouter && contents?.services.isEmpty == false
        if away && (named || meanwhile != nil) || paused || !found.isEmpty {
            Pane {
                if away {
                    WrongRow(tone: named ? .danger : nil, title: named ? now.word ?? "Offline" : meanwhile ?? "Offline", note: named ? meanwhile : nil) {
                        if waits { Button("Move Services…", action: move).buttonStyle(.pill(.secondary, .small)) }
                    }
                }
                ForEach(found) { trouble in
                    WrongRow(tone: trouble.tone, title: trouble.title, note: trouble.detail) { mend(trouble) }
                }
                if paused {
                    WrongRow(tone: .neutral, title: "Takes no new services") { WorkButton("Take New Services", .secondary, .small, action: take) }
                }
            }
        }
    }

    @ViewBuilder
    private func mend(_ trouble: ServerTrouble) -> some View {
        switch trouble.kind {
        case .disk, .diskSoon: FreeButton(node: node, working: freeing, free: free)
        case .version: Button("Update…") { route.open(settings: .updates) }.buttonStyle(.pill(.secondary, .small))
        case .failingDisk, .raid: if canMove { Button("Move Services…", action: move).buttonStyle(.pill(.secondary, .small)) }
        case .mesh, .memory: EmptyView()
        }
    }
}

/// One thing that is wrong, read to its end; on a phone its button stands under it.
private struct WrongRow<Action: View>: View {
    /// Without one its dot stands elsewhere already.
    var tone: Tone?
    let title: String
    var note: String?
    @ViewBuilder let action: Action
    @Environment(\.isWide) private var wide

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            if let tone { Dot(tone).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 } }
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).type(.body, .medium).foregroundStyle(.fg)
                    if let note { Text(note).type(.caption).foregroundStyle(.fgMuted) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                action
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(minHeight: Size.row)
    }
}

private struct FreeButton: View {
    let node: ServerNode
    let working: Bool
    let free: () -> Void

    var body: some View {
        Button(action: free) {
            HStack(spacing: 6) {
                if working { Spinner(size: 14) }
                Text("Free Up Space")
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
                    .foregroundStyle(value ?? 0 > ServerMeasure.high ? .danger : .fg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Meter(value: value, height: 6).padding(.top, 12)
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
            let shown = all || named.count <= few + 1 ? named : Array(named.prefix(few))
            // Said above: nothing waits for it.
            if !list.isEmpty || !away || !contents.reported {
                Pane(list.isEmpty || !node.online && measure != .disk ? nil : measure.label) {
                    ForEach(shown) { taker in
                        TextRow(title: Text(taker.name, of: taker.of), note: taker.trouble?.text, tone: taker.trouble?.tone, value: taker.figure, inLine: true,
                                action: taker.open.map { open in { route.go(open) } }) { mark(taker) }
                    }
                    if shown.count < named.count {
                        ActionRow("Show \(named.count - shown.count) More") { withAnimation(.panel) { all = true } }
                    }
                    ForEach(list.filter { $0.what == .rest }) { rest($0) }
                    if list.isEmpty {
                        EmptyRow(contents.reported ? "Nothing runs here" : "What runs here shows \(node.online ? "in a moment" : "once it is back")")
                    }
                }
                .animation(.panel, value: measure)
            }
        } else if let failure {
            Pane { EmptyRow(failure) { WorkButton("Try Again", .secondary, .small) { await retry() } } }
        } else {
            // As many as there will be, where they will be.
            let count = measure == .disk ? (node.volumes ?? 0) + 1 : node.services ?? 0
            SkeletonRows(max(1, min(count, few)), marks: count > 0).padding(.top, count > 0 ? 42 : 0)
        }
    }

    private func rest(_ taker: ServerTaker) -> some View {
        let said = freed.map { $0 > 0 ? "\(Format.bytes($0)) freed" : "Nothing to free" }
        return Group {
            if let free {
                TextRow(title: Text(taker.name, of: nil), value: said ?? taker.figure) { mark(taker) } trail: {
                    FreeButton(node: node, working: freeing, free: free)
                }
            } else {
                TextRow(title: Text(taker.name, of: nil), value: said ?? taker.figure, inLine: true) { mark(taker) }
            }
        }
        .help("Images, builds, logs and the system")
    }

    @ViewBuilder
    private func mark(_ taker: ServerTaker) -> some View {
        if let s = taker.service {
            ServiceIcon(kind: s.serviceKind, template: s.serviceTemplate, icon: s.serviceIcon, sourceType: s.sourceType, repo: s.repo, image: nil, size: 24)
        } else {
            Icon(taker.what == .work ? .hammer : taker.what == .rest ? .layers : .hardDrive).foregroundStyle(.fgMuted).frame(width: 24, height: 24)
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
