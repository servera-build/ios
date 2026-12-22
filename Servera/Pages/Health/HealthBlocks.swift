import SwiftUI

/// What every block of the page shares: how far back it looks, and how it tells services apart.
@MainActor
struct HealthView {
    let project: ProjectModel
    let hours: Int
    /// The services whose lines are shown; none chosen is all of them.
    var chosen: [String] = []
    /// Their names, by id.
    private let services: [String: String]
    /// The services that have a colour: the first ones in the project's order. One of the others that
    /// is chosen takes the place of the last that is not, whose lines are not drawn then.
    private let slots: [String: Int]
    private let volumes: [String: String]

    init(_ project: ProjectModel, hours: Int, chosen: [String]) {
        self.project = project
        self.hours = hours
        self.chosen = chosen
        let all = project.services ?? []
        let ids = all.map { $0.id.uuidString.lowercased() }
        services = Dictionary(zip(ids, all.map(\.service.name))) { a, _ in a }
        var slots = Array(ids.prefix(TimeChart.Series.colored))
        for id in chosen where !slots.contains(id) && ids.contains(id) {
            if let last = slots.lastIndex(where: { !chosen.contains($0) }) { slots[last] = id }
        }
        self.slots = Dictionary(slots.enumerated().map { ($1, $0) }) { a, _ in a }
        volumes = Dictionary(all.flatMap { item in (item.volumes ?? []).compactMap { v in v.id.map { ($0.uuidString.lowercased(), item.id.uuidString.lowercased()) } } }) { a, _ in a }
    }

    var several: Bool { services.count > 1 }
    func name(_ service: String) -> String? { services[service] }
    /// The service something is about: the service itself, or the one a volume belongs to.
    func owner(_ id: String) -> String { volumes[id.lowercased()] ?? id.lowercased() }
    /// The colour of a service's lines, and of its volumes'; one alone needs no telling apart.
    func slot(_ id: String) -> Int? { several ? slots[owner(id)] ?? TimeChart.Series.colored : nil }
    func isColored(_ id: String) -> Bool { slots[owner(id)] != nil }

    /// An answer as its chart draws it, in the unit it is read in, without the lines that say nothing.
    func drawn(_ answer: HealthModel.Series, _ metric: HealthMetric) -> [TimeChart.Series] {
        (answer.series ?? []).compactMap { s in
            let raw = (s.values ?? []).map { $0.map { $0 * metric.scale } }
            let values = metric.isSummed ? ChartSteps.finished(raw) : raw
            // Where requests are counted, a service nobody asked has a zero for every step.
            guard values.contains(where: { v in v.map { !(metric.isSummed && metric.isHTTP) || $0 > 0 } ?? false }) else { return nil }
            return TimeChart.Series(id: s.id, name: s.name, slot: slot(s.id), of: owner(s.id), values: values)
        }
    }

    func ask(_ block: HealthBlock) -> HealthAsk {
        if let metric = block.metric { return .series(metric, block.services) }
        return switch block.kind {
        case HealthBlock.lines: .lines(block.search, block.services)
        case HealthBlock.asked: .requests(block.status, block.services)
        default: .usage
        }
    }

    /// The same lines in Logs. A block for some services asks for them by name.
    func place(_ block: HealthBlock, line: Int? = nil) -> LogPlace {
        let names = block.services.compactMap(name)
        // OR binds less than the rest, so each service brings the whole search with it.
        let q = names.isEmpty ? block.search : names.map { [LogQuery.filter("service", $0), block.search].filter { !$0.isEmpty }.joined(separator: " ") }.joined(separator: " OR ")
        return LogPlace(q: q, span: LogSpan(from: "\(hours)h"), line: line)
    }
}

/// One block of Health: its name on a pane, and what it shows. While it is arranged it is held by
/// its head.
struct HealthBlockView<Actions: View>: View {
    let block: HealthBlock
    let view: HealthView
    let model: HealthModel
    let editing: Bool
    @ViewBuilder var actions: Actions
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    static var tall: CGFloat { 212 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 12) {
                    Group {
                        if block.kind == HealthBlock.lines, !editing {
                            Button { route.open(logs: view.place(block)) } label: {
                                HStack(spacing: 2) { name; Chevron() }.contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        } else { name }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // It is easy to hit and takes no more room than the name.
                    actions.frame(height: 0)
                }
                if !block.description.isEmpty {
                    Text(block.description).type(.caption).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)
            .contentShape(.rect)
            content
                .frame(maxWidth: .infinity, minHeight: Self.tall, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(!editing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onPane()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(block.shownTitle)
    }

    private var name: some View {
        // Very large letters have no room for both on one line.
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(block.shownTitle).type(.body, .medium).foregroundStyle(.fg).lineLimit(size.isAccessibilitySize ? 2 : 1)
            if let aside { Text(aside).type(.body).foregroundStyle(.fgMuted).lineLimit(1) }
        }
        .accessibilityAddTraits(.isHeader)
    }

    /// What its name leaves open, quieter beside it.
    private var aside: String? {
        if block.kind == HealthBlock.usage, case .usage(let u)? = model.shown[.usage]?.answer { return "\(Format.count(u.running)) of \(Format.count(u.services)) online" }
        guard let metric = block.metric else { return nil }
        // Over how long each value of a count is counted: a longer range has longer steps.
        if metric.isSummed, case .series(let series)? = model.shown[view.ask(block)]?.answer { return ChartSteps.per(ChartSteps.seconds(series.step ?? "1m")) }
        return metric.aside
    }

    @ViewBuilder
    private var content: some View {
        let ask = view.ask(block)
        let shown = model.shown[ask]
        Group {
            if shown == nil, let why = model.unread[ask] {
                VStack(spacing: 12) {
                    Text(why).multilineTextAlignment(.center).type(.caption).foregroundStyle(.fgMuted)
                    WorkButton("Try Again", .secondary, .small) { await model.read(ask, hours: view.hours) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 20)
            } else if let metric = block.metric {
                chart(metric, shown)
            } else if block.kind == HealthBlock.usage {
                usage(shown)
            } else if block.kind == HealthBlock.lines {
                lines(shown)
            } else if block.kind == HealthBlock.asked {
                requests(shown)
            } else {
                quiet("Update the app to see this")
            }
        }
        // Until a new range has come the picture of the old one stays.
        .opacity(shown.map { $0.hours == view.hours } ?? true ? 1 : 0.4)
        .animation(.surface.delay(shown.map { $0.hours == view.hours } ?? true ? 0 : 0.2), value: shown?.hours == view.hours)
    }

    private func quiet(_ text: String) -> some View {
        Text(text).type(.caption).foregroundStyle(.fgSubtle).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 16)
    }

    private func chart(_ metric: HealthMetric, _ shown: HealthModel.Shown?) -> some View {
        var answer: HealthModel.Series?
        if case .series(let series)? = shown?.answer { answer = series }
        let hours = shown?.hours ?? view.hours
        let last = answer?.times?.last
        let series = (answer.map { view.drawn($0, metric) } ?? []).filter { view.chosen.isEmpty || view.chosen.contains($0.of ?? $0.id) }
        return TimeChart(block.shownTitle, times: answer?.times ?? [], series: series, unit: metric.unit, step: ChartSteps.seconds(answer?.step ?? "1m"),
                         span: last.map { $0.addingTimeInterval(Double(-hours) * 3600)...$0 }, height: Self.tall, legend: false,
                         empty: answer == nil ? "" : metric.empty, note: metric.isHTTP && hours > 24 ? "Kept for 24 hours" : nil)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
    }

    /// What the environment uses now, and moved in the range.
    private func usage(_ shown: HealthModel.Shown?) -> some View {
        var u: HealthModel.Usage?
        if case .usage(let usage)? = shown?.answer { u = usage }
        let figures: [(String, String?)] = [
            ("CPU", u.map { Format.percent($0.cpu * 100) }), ("Memory", u.map { Format.bytes($0.memoryBytes) }),
            ("Volumes", u.map { Format.bytes($0.diskBytes) }), ("Requests", u.map { Format.short($0.requests) }),
            ("Failed", u.map { $0.requests > 0 ? Format.percent($0.errors) : "—" }), ("Data sent", u.map { Format.bytes($0.egressBytes) }),
        ]
        return Figures {
            ForEach(figures, id: \.0) { name, value in
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).type(.caption).foregroundStyle(.fgMuted)
                    if let value { Text(value).type(.heading, .semibold).monospacedDigit().foregroundStyle(.fg).minimumScaleFactor(0.7) } else { Skeleton(width: 64, height: 14).padding(.vertical, 11) }
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }

    private var several: Bool { (block.services.isEmpty ? view.several : block.services.count > 1) }

    /// The newest lines of the environment's services, or of some of them.
    @ViewBuilder
    private func lines(_ shown: HealthModel.Shown?) -> some View {
        if case .lines(let records)? = shown?.answer {
            if records.isEmpty { quiet(block.errorsOnly && block.query.isEmpty ? "No errors" : "Nothing written") } else {
                LogTail(rows: records.map { r in LogTail.Row(id: r.id, line: r.line, words: several ? [r.serviceName] : []) }, marks: !block.errorsOnly) { id in route.open(logs: view.place(block, line: id)) }
            }
        }
    }

    /// The newest requests through the services' domains.
    @ViewBuilder
    private func requests(_ shown: HealthModel.Shown?) -> some View {
        if case .requests(let entries)? = shown?.answer {
            if entries.isEmpty { quiet("No requests") } else {
                LogTail(rows: entries.enumerated().map { i, r in
                    LogTail.Row(id: i, line: .init(id: i, at: r.ts, text: r.path, level: r.status >= 500 ? "error" : nil), words: (several ? [r.service] : []) + [r.method, String(r.status)] + (wide ? [Format.latency(r.durationMs)] : []))
                }, marks: block.status != "5xx", ends: wide) { i in
                    if entries.indices.contains(i) { route.open(logsOf: entries[i].serviceId, .init(requests: block.status == "5xx" ? "5xx" : "http")) }
                }
            }
        }
    }
}

/// Figures in columns of one width, spread over the height there is.
private struct Figures: Layout {
    private func columns(_ width: CGFloat) -> Int { width >= 408 ? 3 : 2 }
    private func size(_ width: CGFloat, _ subviews: Subviews) -> (wide: CGFloat, tall: CGFloat, rows: Int) {
        let n = columns(width), wide = (width - CGFloat(n - 1) * 16) / CGFloat(n)
        return (wide, subviews.map { $0.sizeThatFits(ProposedViewSize(width: wide, height: nil)).height }.max() ?? 0, (subviews.count + n - 1) / n)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 400, height: 0)).width
        let (_, tall, rows) = size(width, subviews)
        let least = CGFloat(rows) * (tall + 12)
        return CGSize(width: width, height: max(least, proposal.height.map { $0.isFinite ? $0 : least } ?? least))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (wide, tall, rows) = size(bounds.width, subviews), n = columns(bounds.width)
        let gap = (bounds.height - CGFloat(rows) * tall) / CGFloat(rows + 1)
        for (i, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(i % n) * (wide + 16), y: bounds.minY + gap + CGFloat(i / n) * (tall + gap)), proposal: ProposedViewSize(width: wide, height: tall))
        }
    }
}

/// The end of a log, one row a line: each leads to its place there.
struct LogTail: View {
    struct Row: Identifiable {
        let id: Int
        let line: LogView.Line
        /// What stands between its time and its text.
        let words: [String]
    }

    let rows: [Row]
    /// Off where every line is an error, and the name says so.
    var marks = true
    /// Its last word ends where the others do, as numbers do.
    var ends = false
    let open: (Int) -> Void

    /// A frame of a stack trace shares the red of what it goes on from.
    private var failing: [Bool] {
        var mark: LogLayout.Mark = [], last: LogView.Line?, lasts: [String: (LogView.Line, LogLayout.Mark)] = [:]
        return rows.map { row in
            mark = LogLayout.mark(row.line, after: last, mark, own: row.line.place.flatMap { lasts[$0] })
            last = row.line
            if let place = row.line.place { lasts[place] = (row.line, mark) }
            return marks && mark.contains(.fails)
        }
    }

    var body: some View {
        let failing = failing
        // As wide as the longest of them, which is what a column is.
        let widths = (0..<(rows.map(\.words.count).max() ?? 0)).map { i in min(12, rows.map { $0.words.indices.contains(i) ? $0.words[i].count : 0 }.max() ?? 0) }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in One(row: row, widths: widths, fails: failing[i], ends: ends) { open(row.id) } }
        }
        .padding(.bottom, 12)
    }

    private struct One: View {
        let row: Row
        let widths: [Int]
        let fails, ends: Bool
        let open: () -> Void

        var body: some View {
            Button(action: open) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(LogClock.text(row.line.at)).foregroundStyle(.fgSubtle)
                    ForEach(Array(row.words.enumerated()), id: \.offset) { i, word in
                        // The widest word of the column, unseen, gives it its width.
                        Text(String(repeating: "0", count: widths[i])).hidden().overlay(alignment: ends && i == widths.count - 1 ? .trailing : .leading) { Text(word).foregroundStyle(.fgMuted).lineLimit(1) }
                    }
                    (Text(row.line.text.split(separator: "\n").first.map(String.init) ?? "").foregroundStyle(.fg) + Text(row.line.fields.map { "  \($0.name)=\($0.value)" }.joined()).foregroundStyle(.fgSubtle))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .type(.caption, mono: true)
                .lineLimit(1)
                .padding(.horizontal, 20)
                .frame(minHeight: Size.target > 40 ? 30 : 22)
                .overlay(alignment: .leading) { if fails { Rectangle().fill(.danger).frame(width: 3).padding(.vertical, 1).padding(.leading, 8) } }
                .contentShape(.rect)
            }
            .buttonStyle(RowPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }
    }
}
