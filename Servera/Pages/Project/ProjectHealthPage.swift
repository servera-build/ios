import SwiftUI

/// How an environment does over time: it draws itself, and is always live.
struct ProjectHealthPage: View {
    let project: ProjectModel

    var body: some View {
        if let failure = project.failure, project.services == nil {
            PageError(failure) { await project.load() }
        } else if project.services?.isEmpty == true {
            EmptyState("Nothing runs here yet")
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
    @State private var chosen: Set<String> = []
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
        ScrollViewReader { reader in
            Page(.wide) {
                if board.failed {
                    EmptyState("Servera did not answer") { WorkButton("Try Again") { await board.load() } }
                } else {
                    VStack(alignment: .leading, spacing: 20) {
                        if editing, let blocks { editBar(blocks, reader) } else { head(view, blocks) }
                        if model.ready, let blocks {
                            VStack(alignment: .leading, spacing: 0) {
                                HealthTrouble(model: model, view: view).modifier(Aside(on: editing))
                                HealthBoardView(blocks: blocks, view: view, model: model, board: board, editing: editing)
                                HealthActivityList(project: project).padding(.top, 40).modifier(Aside(on: editing))
                            }
                            .transition(.opacity)
                        } else { waiting }
                    }
                }
            }
        }
        .environment(\.chartClock, clock)
        .onChange(of: domains, initial: true) { board.domains = domains }
        .task { await board.load() }
        .task(id: Reads(asks: Set((blocks ?? []).map(view.ask)), hours: hours, services: (project.services ?? []).map(\.id), domains: domains, asleep: phase == .background)) {
            guard phase != .background, let blocks else { return }
            await model.run(Set(blocks.map(view.ask)), hours: hours, services: (project.services ?? []).map(\.id), domains: domains)
        }
        #if os(macOS)
        .background { if editing { Color.clear.macKey(53, modifiers: []) { withAnimation(.surface) { editing = false } } } }
        #endif
    }

    // MARK: Above the blocks

    @ViewBuilder
    private func head(_ view: HealthView, _ blocks: [HealthBlock]?) -> some View {
        let range = Segmented("Range", selection: Binding { hours } set: { next in route.settle { $0.asked.from = next == 1 ? nil : "\(next)h" } }, options: HealthModel.ranges)
        let names = view.several && model.ready ? legend(view, blocks ?? []) : []
        let lines = HealthLegend(services: names, chosen: $chosen, clock: clock, view: view)
        if wide {
            HStack(alignment: .top, spacing: 24) {
                lines.frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                HStack(spacing: 8) { range; more(blocks) }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack { range; Spacer(minLength: 0); more(blocks) }
                if !names.isEmpty { lines }
            }
        }
    }

    @ViewBuilder
    private func more(_ blocks: [HealthBlock]?) -> some View {
        if session.role != "viewer", blocks != nil {
            LogMenu {
                Button("Edit") { withAnimation(.surface) { editing = true } }
                if board.isArranged { Button("Default Charts") { board.reset(toasts) } }
            }
        }
    }

    private func editBar(_ blocks: [HealthBlock], _ reader: ScrollViewProxy) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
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
        .frame(minHeight: 36)
    }

    /// The services that have a line in one of the charts.
    private func legend(_ view: HealthView, _ blocks: [HealthBlock]) -> [CanvasService] {
        var seen: Set<String> = []
        for block in blocks {
            if let metric = block.metric, case .series(let series)? = model.shown[view.ask(block)]?.answer { seen.formUnion(view.drawn(series, metric).compactMap(\.of)) }
        }
        return (project.services ?? []).filter { seen.contains($0.id.uuidString.lowercased()) }
    }

    /// The charts on their way, in the places they will stand.
    private var waiting: some View {
        BlockGrid {
            ForEach(0..<(domains ? 4 : 2), id: \.self) { _ in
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
    @Binding var chosen: Set<String>
    let clock: ChartClock
    let view: HealthView

    /// As many services as have a colour of their own.
    private static let most = 8

    /// Closer together where five of them hardly share a line.
    private var side: CGFloat { wide ? 12 : 8 }
    @Environment(\.isWide) private var wide

    private func id(_ item: CanvasService) -> String { item.id.uuidString.lowercased() }
    private func toggle(_ id: String) { withAnimation(.press) { if chosen.remove(id) == nil { chosen.insert(id) } } }

    var body: some View {
        let full = services.count > Self.most + 1
        let shown = full ? services.enumerated().filter { $0.offset < Self.most || chosen.contains(id($0.element)) }.map(\.element) : services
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
                    ForEach(services.dropFirst(Self.most)) { item in Toggle(item.service.name, isOn: Binding { chosen.contains(id(item)) } set: { _ in toggle(id(item)) }) }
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
private struct HealthTrouble: View {
    let model: HealthModel
    let view: HealthView
    @State private var all = false
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    /// As many as say what is wrong without pushing the charts away.
    private static let first = 3

    var body: some View {
        let rest = model.failures.count - Self.first
        // Showing one more takes the room of saying so.
        let shown = all || rest == 1 ? model.failures : Array(model.failures.prefix(Self.first))
        if !model.failures.isEmpty || !model.silent.isEmpty {
            Pane {
                ForEach(model.silent, id: \.self) { Row($0, note: "Did not answer, so some requests are missing here", tone: .warning) }
                ForEach(shown) { row($0) }
                if shown.count < model.failures.count { ActionRow("Show \(rest) More", icon: .chevronDown) { withAnimation(.panel) { all = true } } }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Errors")
            .padding(.bottom, 12)
            .transition(.opacity)
        }
    }

    private func row(_ f: HealthFailure) -> some View {
        Button {
            route.open(logsOf: f.service, f.kind == .requests ? .init(requests: "5xx") : .init(q: "@level:error", from: "\(view.hours)h"))
        } label: {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(f.name).type(.body, .medium).foregroundStyle(.fg).lineLimit(1)
                        if !wide { Text(Format.ago(f.at)).type(.caption).monospacedDigit().foregroundStyle(.fgMuted).fixedSize() }
                    }
                    Text(f.words).type(.caption).foregroundStyle(.danger).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if wide { Text([f.times, Format.ago(f.at)].compactMap { $0 }.joined(separator: " · ")).type(.body).monospacedDigit().foregroundStyle(.fgMuted).fixedSize() }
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
