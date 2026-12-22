import SwiftUI

/// What every block of the page shares: how far back it looks, and how it tells services apart.
@MainActor
struct HealthView {
    let project: ProjectModel
    let hours: Int
    /// The services whose lines are shown; none chosen is all of them.
    var chosen: Set<String> = []
    /// By id, in the project's order, which gives each its colour.
    private let services: [String: (name: String, slot: Int)]
    private let volumes: [String: String]

    init(_ project: ProjectModel, hours: Int, chosen: Set<String>) {
        self.project = project
        self.hours = hours
        self.chosen = chosen
        let all = project.services ?? []
        services = Dictionary(all.enumerated().map { ($1.id.uuidString.lowercased(), ($1.service.name, $0)) }) { a, _ in a }
        volumes = Dictionary(all.flatMap { item in (item.volumes ?? []).compactMap { v in v.id.map { ($0.uuidString.lowercased(), item.id.uuidString.lowercased()) } } }) { a, _ in a }
    }

    var several: Bool { services.count > 1 }
    func name(_ service: String) -> String? { services[service]?.name }
    /// The service something is about: the service itself, or the one a volume belongs to.
    func owner(_ id: String) -> String { volumes[id.lowercased()] ?? id.lowercased() }
    /// The colour of a service's lines, and of its volumes'; one alone needs no telling apart.
    func slot(_ id: String) -> Int? { several ? services[owner(id)]?.slot ?? services.count : nil }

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

    static var tall: CGFloat { 212 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if block.kind == HealthBlock.lines, !editing {
                        Button { route.open(logs: view.place(block)) } label: {
                            HStack(spacing: 2) { name; Chevron() }.contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    } else { name }
                    if !block.description.isEmpty {
                        Text(block.description).type(.caption).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                actions.padding(.vertical, -8)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)
            .contentShape(.rect)
            content
                .frame(maxWidth: .infinity, minHeight: Self.tall, maxHeight: .infinity, alignment: .topLeading)
                .disabled(editing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onPane()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(block.shownTitle)
    }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(block.shownTitle).type(.body, .medium).foregroundStyle(.fg).lineLimit(1)
            if let aside = block.metric?.aside { Text(aside).type(.body).foregroundStyle(.fgMuted) }
        }
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var content: some View {
        let ask = view.ask(block)
        let shown = model.shown[ask]
        Group {
            if shown == nil, model.unread.contains(ask) {
                VStack(spacing: 12) {
                    Text("Servera did not answer").type(.caption).foregroundStyle(.fgMuted)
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
            ("Online", u.map { "\($0.running) of \($0.services)" }), ("CPU", u.map { Format.percent($0.cpu * 100) }), ("Memory", u.map { Format.bytes($0.memoryBytes) }),
            ("Volumes", u.map { Format.bytes($0.diskBytes) }), ("Requests", u.map { Format.short($0.requests) }),
            ("Failed", u.map { $0.requests > 0 ? Format.percent($0.errors) : "—" }), ("Data sent", u.map { Format.bytes($0.egressBytes) }),
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 24) {
            ForEach(figures, id: \.0) { name, value in
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).type(.caption).foregroundStyle(.fgMuted)
                    if let value { Text(value).type(.title, .semibold).monospacedDigit().foregroundStyle(.fg).minimumScaleFactor(0.7) } else { Skeleton(width: 56, height: 14).padding(.vertical, 6) }
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxHeight: .infinity)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
    }

    private var several: Bool { (block.services.isEmpty ? view.several : block.services.count > 1) }

    /// The newest lines of the environment's services, or of some of them.
    @ViewBuilder
    private func lines(_ shown: HealthModel.Shown?) -> some View {
        if case .lines(let records)? = shown?.answer {
            if records.isEmpty { quiet(block.errorsOnly && block.query.isEmpty ? "No errors" : "Nothing written") } else {
                LogTail(rows: records.map { r in LogTail.Row(id: r.id, line: r.line, words: several ? [r.serviceName] : []) }) { id in route.open(logs: view.place(block, line: id)) }
            }
        }
    }

    /// The newest requests through the services' domains.
    @ViewBuilder
    private func requests(_ shown: HealthModel.Shown?) -> some View {
        if case .requests(let entries)? = shown?.answer {
            if entries.isEmpty { quiet("No requests") } else {
                LogTail(rows: entries.enumerated().map { i, r in
                    LogTail.Row(id: i, line: .init(id: i, at: r.ts, text: r.path, level: r.status >= 500 ? "error" : nil), words: (several ? [r.service] : []) + ["\(r.method) \(r.status)"])
                }) { i in
                    if entries.indices.contains(i) { route.open(logsOf: entries[i].serviceId, .init(requests: block.status == "5xx" ? "5xx" : "http")) }
                }
            }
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
    let open: (Int) -> Void

    var body: some View {
        // As wide as the longest of them, which is what a column is.
        let widths = (0..<(rows.map(\.words.count).max() ?? 0)).map { i in min(12, rows.map { $0.words.indices.contains(i) ? $0.words[i].count : 0 }.max() ?? 0) }
        VStack(spacing: 0) {
            ForEach(rows) { row in One(row: row, widths: widths) { open(row.id) } }
        }
        .padding(.bottom, 12)
    }

    private struct One: View {
        let row: Row
        let widths: [Int]
        let open: () -> Void

        var body: some View {
            Button(action: open) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(LogClock.text(row.line.at)).foregroundStyle(.fgSubtle)
                    ForEach(Array(row.words.enumerated()), id: \.offset) { i, word in
                        // The widest word of the column, unseen, gives it its width.
                        Text(String(repeating: "0", count: widths[i])).hidden().overlay(alignment: .leading) { Text(word).foregroundStyle(.fgMuted).lineLimit(1) }
                    }
                    (Text(row.line.text.split(separator: "\n").first.map(String.init) ?? "").foregroundStyle(.fg) + Text(row.line.fields.map { "  \($0.name)=\($0.value)" }.joined()).foregroundStyle(.fgSubtle))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .type(.caption, mono: true)
                .lineLimit(1)
                .padding(.horizontal, 20)
                .frame(minHeight: Size.target > 40 ? 30 : 22)
                .overlay(alignment: .leading) { if row.line.fails { Rectangle().fill(.danger).frame(width: 3).padding(.vertical, 1).padding(.leading, 8) } }
                .contentShape(.rect)
            }
            .buttonStyle(RowPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }
    }
}
