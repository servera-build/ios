import SwiftUI

/// How an environment does over time: it draws itself, and is always live.
struct ProjectHealthPage: View {
    let project: ProjectModel
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session

    var body: some View {
        if let failure = project.failure, project.services == nil {
            PageError(failure) { await project.load() }.frame(maxHeight: .infinity)
        } else if project.services?.isEmpty == true {
            EmptyState("Nothing runs here yet") {
                if session.role != "viewer" { Button("Add a Service") { route.add() }.buttonStyle(.pill()) }
            }
            .frame(maxHeight: .infinity)
        } else if let environment = project.environmentID {
            Health(project: project).id(environment)
        }
    }
}

private struct Health: View {
    let project: ProjectModel
    @State private var model: HealthModel
    @State private var board: HealthBoard
    @State private var clock = ChartClock()
    @State private var chosen: [String] = []
    @State private var editing = false
    @Environment(\.isWide) private var wide
    @Environment(\.scenePhase) private var phase
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts: Toasts?

    init(project: ProjectModel) {
        self.project = project
        _model = State(initialValue: HealthModel(project.client, project: project.id, environment: project.query))
        _board = State(initialValue: HealthBoard(project.client, project: project.id, environment: project.query))
    }

    private var hours: Int {
        let asked = route.place.projectPlace == .health ? route.place.asked.from.flatMap { Int($0.dropLast()) } : nil
        return HealthModel.ranges.first { $0.value == asked }?.value ?? 1
    }
    private var domains: Bool { (project.services ?? []).contains { !($0.domains ?? []).isEmpty } }

    private struct Reads: Hashable { let asks: Set<HealthAsk>; let hours: Int; let services: [UUID]; let domains, asleep: Bool }

    var body: some View {
        let view = HealthView(project, hours: hours, chosen: chosen)
        let blocks = project.services == nil ? nil : board.blocks
        Group {
            if let failure = board.failure {
                PageError(failure, title: Self.unread) { await board.load() }.frame(maxHeight: .infinity)
            } else { page(view, blocks) }
        }
        .environment(\.chartClock, clock)
        .onChange(of: domains, initial: true) { board.domains = domains }
        .task { await board.load() }
        .task(id: Reads(asks: Set((blocks ?? []).map(view.ask)), hours: hours, services: (project.services ?? []).map(\.id), domains: domains, asleep: phase == .background)) {
            guard phase != .background, let blocks else { return }
            await model.run(Set(blocks.map(view.ask)), hours: hours, services: (project.services ?? []).map(\.id), domains: domains)
        }
        #if os(macOS)
        .background { if editing, !route.showingState { Color.clear.macKey(53, modifiers: []) { withAnimation(.surface) { editing = false } } } }
        #endif
    }

    private func page(_ view: HealthView, _ blocks: [HealthBlock]?) -> some View {
        ScrollViewReader { reader in
            Page(.wide) {
                VStack(alignment: .leading, spacing: 20) {
                    if editing, let blocks { editBar(blocks, reader) } else { head(view, blocks) }
                    if model.ready, let blocks {
                        VStack(alignment: .leading, spacing: 0) {
                            HealthTrouble(model: model, view: view, again: { await model.troubleAgain(hours: hours, services: (project.services ?? []).map(\.id), domains: domains) }) {
                                if model.isWrong { legend(view, blocks).padding(.bottom, 12) }
                            }
                            .modifier(Aside(on: editing))
                            let asks = blocks.map(view.ask)
                            // The charts it chose itself stand only where they have something to draw; those a person put there stay.
                            let drawn = editing || board.isArranged ? blocks : blocks.filter { !isEmpty(view, $0) }
                            if let why = model.whyUnread(asks), !editing {
                                PageError(why, title: Self.unread) { await model.again(asks, hours: hours) }
                            } else if drawn.isEmpty, !editing {
                                Text("Nothing measured in this range").type(.body).foregroundStyle(.fgMuted).frame(maxWidth: .infinity, minHeight: 160)
                            } else {
                                HealthBoardView(blocks: drawn, view: view, model: model, board: board, editing: editing)
                            }
                            HealthActivityList(project: project).padding(.top, 40).modifier(Aside(on: editing))
                        }
                        .transition(.opacity)
                    } else { waiting }
                }
            }
        }
    }

    private static let unread = "The charts could not be read"

    /// A chart that was read and has nothing to draw.
    private func isEmpty(_ view: HealthView, _ block: HealthBlock) -> Bool {
        guard let metric = block.metric, case .series(let series)? = model.shown[view.ask(block)]?.answer else { return false }
        return view.drawn(series, metric).isEmpty
    }

    // MARK: Above the blocks

    @ViewBuilder
    private func head(_ view: HealthView, _ blocks: [HealthBlock]?) -> some View {
        // The names stand right above the charts, so under what went wrong.
        let named = !model.isWrong && model.ready
        if wide {
            HStack(alignment: .top, spacing: 24) {
                ZStack(alignment: .leading) { if named { legend(view, blocks ?? []) } }.frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                HStack(spacing: 8) { range; edit(blocks) }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack { range; Spacer(minLength: 0); edit(blocks) }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
                if named { legend(view, blocks ?? []) }
            }
        }
    }

    /// What the charts cover, said and changed as in the logs.
    private var range: some View {
        Menu {
            ForEach(HealthModel.ranges, id: \.value) { range in
                Toggle(range.label, isOn: Binding { range.value == hours } set: { _ in route.settle { $0.asked.from = range.value == 1 ? nil : "\(range.value)h" } })
            }
        } label: {
            HStack(spacing: 6) {
                Text(HealthModel.ranges.first { $0.value == hours }?.label ?? "").lineLimit(1)
                Icon(.chevronDown, size: 16).foregroundStyle(.fgMuted)
            }
            .padding(.trailing, -4)
        }
        .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(.pill())
        .fixedSize()
        .accessibilityLabel("Range").accessibilityValue(HealthModel.ranges.first { $0.value == hours }?.label ?? "")
    }

    @ViewBuilder
    private func edit(_ blocks: [HealthBlock]?) -> some View {
        if session.role != "viewer" {
            Button("Edit") { withAnimation(.surface) { editing = true } }.buttonStyle(.pill()).disabled(blocks == nil)
                .accessibilityIdentifier("health-edit")
        }
    }

    private func editBar(_ blocks: [HealthBlock], _ reader: ScrollViewProxy) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            // There is nothing to bring back while they stand.
            if board.isArranged { Button("Default Charts") { board.reset(toasts) }.buttonStyle(.pill()) }
            Menu {
                ForEach(HealthBlock.kinds, id: \.self) { kind in
                    Button(HealthBlock.inMenu(HealthBlock.name(kind))) {
                        let id = board.add(kind, toasts)
                        Task {
                            // Once it stands there.
                            try? await Task.sleep(for: .milliseconds(120))
                            withAnimation(.travel) { reader.scrollTo(id, anchor: .center) }
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) { Icon(.plus, size: 16); Text("Add") }
            }
            .menuIndicator(.hidden)
            .menuStyle(.button).toggleStyle(.automatic)
            .buttonStyle(.pill())
            .fixedSize()
            .disabled(blocks.count >= 50)
            Button("Done") { withAnimation(.surface) { editing = false } }.buttonStyle(.pill(.primary))
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        // As high as what it takes the place of.
        .frame(height: Size.button)
    }

    @ViewBuilder
    private func legend(_ view: HealthView, _ blocks: [HealthBlock]) -> some View {
        let names = view.several ? drawn(view, blocks) : []
        if !names.isEmpty { HealthLegend(services: names, chosen: $chosen, clock: clock, view: view).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading) }
    }

    /// The services that have a line in one of the charts.
    private func drawn(_ view: HealthView, _ blocks: [HealthBlock]) -> [CanvasService] {
        var seen: Set<String> = []
        for block in blocks {
            if let metric = block.metric, case .series(let series)? = model.shown[view.ask(block)]?.answer { seen.formUnion(view.drawn(series, metric).compactMap(\.of)) }
        }
        return (project.services ?? []).filter { seen.contains($0.id.uuidString.lowercased()) }
    }

    /// The charts on their way, in the places they will stand.
    private var waiting: some View {
        BlockGrid {
            ForEach(0..<4, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 0) {
                    Skeleton(width: 96, height: 12).padding(.top, 20).padding(.horizontal, 20)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 276)
                .onPane()
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

/// What is not arranged steps back while the rest is.
private struct Aside: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { content.opacity(on ? 0.4 : 1).allowsHitTesting(!on).accessibilityHidden(on) }
}

/// The services in the page's charts, once for all of them. Pointing at one lights its lines;
/// pressing it shows it alone, and the next ones with it.
private struct HealthLegend: View {
    let services: [CanvasService]
    @Binding var chosen: [String]
    let clock: ChartClock
    let view: HealthView

    /// Closer together where five of them hardly share a line.
    private var side: CGFloat { wide ? 12 : 8 }
    @Environment(\.isWide) private var wide

    private func id(_ item: CanvasService) -> String { item.id.uuidString.lowercased() }
    private func toggle(_ id: String) { withAnimation(.press) { if chosen.contains(id) { chosen.removeAll { $0 == id } } else { chosen.append(id) } } }

    var body: some View {
        // When there are many, those that have a colour are named and a menu has them all.
        let full = services.count > TimeChart.Series.colored + 1
        let shown = full ? services.filter { view.isColored(id($0)) || chosen.contains(id($0)) } : services
        Flow(spacing: 0, line: 2) {
            ForEach(shown) { item in
                let on = chosen.contains(id(item))
                Button { toggle(id(item)) } label: {
                    HStack(spacing: 8) {
                        Capsule().fill(TimeChart.Series(id: "", name: "", slot: view.slot(id(item)), values: []).ink).frame(width: 12, height: 2).opacity(chosen.isEmpty || on ? 1 : 0.3)
                        Text(item.service.name).type(.caption, .medium).foregroundStyle(on ? .fg : .fgMuted).lineLimit(1).frame(maxWidth: 192).fixedSize()
                    }
                    .padding(.horizontal, side)
                    .frame(height: Size.target > 40 ? 36 : 32)
                    .background { if on { Capsule().fill(.surface2) } }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .onHover { clock.line = $0 ? id(item) : nil }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            if full {
                Menu {
                    ForEach(services) { item in Toggle(item.service.name, isOn: Binding { chosen.contains(id(item)) } set: { _ in toggle(id(item)) }) }
                } label: {
                    HStack(spacing: 4) { Text("\(services.count - shown.count) More").type(.caption, .medium); Icon(.chevronDown, size: 16) }
                        .foregroundStyle(.fgMuted).padding(.horizontal, side).frame(height: 32).contentShape(.capsule)
                }
                .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain).fixedSize()
            }
        }
        .padding(.leading, -side)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Services")
    }
}

/// What went wrong, above the charts and only when something did: a service, what it said, and the
/// way to it.
private struct HealthTrouble<Under: View>: View {
    let model: HealthModel
    let view: HealthView
    let again: () async -> Void
    /// Stands under it.
    @ViewBuilder var under: Under
    @State private var all = false
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var typeSize

    /// As many as say what is wrong without pushing the charts away.
    private static var first: Int { 3 }

    var body: some View {
        let rest = model.failures.count - Self.first
        // Showing one more takes the room of saying so.
        let shown = all || rest == 1 ? model.failures : Array(model.failures.prefix(Self.first))
        if model.isWrong {
            Pane {
                ForEach(model.silent, id: \.self) { Row($0, note: "This server did not answer, its requests are missing here", tone: .warning) }
                ForEach(shown) { row($0) }
                if shown.count < model.failures.count { ActionRow("Show \(rest) More", icon: .chevronDown) { withAnimation(.panel) { all = true } } }
                if model.troubleUnread { Row("Errors cannot be read") { WorkButton("Try Again", .secondary, .small) { await again() } } }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Errors")
            .padding(.bottom, 12)
            .transition(.opacity)
        }
        under
    }

    private func row(_ f: HealthFailure) -> some View {
        Button {
            route.open(logsOf: f.service, f.words == nil ? .init(requests: "5xx") : .init(q: "@level:error", from: "\(view.hours)h"))
        } label: {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    // In the largest words the time stands under the name, which would leave its line.
                    let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                    line {
                        Text(f.name).type(.body, .medium).foregroundStyle(.fg).lineLimit(1)
                        if !wide { Text(Format.ago(f.at)).type(.caption).monospacedDigit().foregroundStyle(.fgMuted).fixedSize() }
                    }
                    Text([f.requests, f.words].compactMap { $0 }.joined(separator: " · ")).type(.caption).foregroundStyle(.danger).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if wide { Text([f.errors, Format.ago(f.at)].compactMap { $0 }.joined(separator: " · ")).type(.body).monospacedDigit().foregroundStyle(.fgMuted).fixedSize() }
                Chevron()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: Size.row)
            .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
    }
}
