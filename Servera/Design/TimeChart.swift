import SwiftUI

/// What someone points at, on every chart of a page at once: hand one to the page
/// (`.environment(\.chartClock, clock)`) and a moment pointed at in one chart is marked in all of them.
@MainActor
@Observable
final class ChartClock {
    /// The moment; nothing while nobody points at a chart.
    fileprivate(set) var at: Date?
    /// The chart it is pointed at in: the only one that says its values.
    fileprivate(set) var chart: UUID?
    /// The line that is lit while the others step back.
    var line: String?

    fileprivate func point(_ at: Date?, in chart: UUID?, line: String?) {
        if self.at != at { self.at = at }
        if self.chart != chart { self.chart = chart }
        if self.line != line { self.line = line }
    }
}

extension EnvironmentValues {
    @Entry var chartClock: ChartClock?
}

/// Lines over time: each point at its time, straight lines between them, and nothing where nothing was
/// measured. The axis begins at zero and steps by round numbers. A pointer on it, or a finger held on
/// it, says every value of that moment, highest first.
struct TimeChart: View {
    struct Series: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        /// Its place among the series colours, the same wherever it is drawn. Beyond the eighth they
        /// would repeat, so the rest are a quiet grey; without a place it has the colour of the text.
        var slot: Int?
        /// What it is about, when that is not itself: a volume's line belongs to its service.
        var of: String?
        let values: [Double?]

        init(id: String, name: String, slot: Int? = nil, of: String? = nil, values: [Double?]) {
            self.id = id
            self.name = name
            self.slot = slot
            self.of = of
            self.values = values
        }

        fileprivate var owner: String { of ?? id }

        var ink: Ink {
            guard let slot else { return .fg }
            return Self.isColored(slot) ? Self.colors[slot] : Self.grey
        }

        private static let grey: Ink = {
            func pale(_ p: Pair) -> Pair { Pair(Shade(p.light.hex, p.light.alpha * 0.4), Shade(p.dark.hex, p.dark.alpha * 0.4)) }
            return Ink(pale(Ink.fgSubtle.page), pane: pale(Ink.fgSubtle.pane), over: pale(Ink.fgSubtle.over), overPane: pale(Ink.fgSubtle.overPane))
        }()
        /// As many lines as have a colour of their own.
        static let colored = colors.count
        private static let colors: [Ink] = [.series1, .series2, .series3, .series4, .series5, .series6, .series7, .series8]
        static func isColored(_ slot: Int) -> Bool { colors.indices.contains(slot) }
        fileprivate var isGrey: Bool { slot.map { !Self.isColored($0) } ?? false }
        /// A grey line that is pointed at stands out from the other grey ones.
        fileprivate func ink(lit: String?) -> Ink { isGrey && lit == owner ? .fg : ink }
    }

    let label: String
    let times: [Date]
    let series: [Series]
    let unit: ChartUnit
    /// How long one value covers.
    var step: TimeInterval = 60
    /// From when to when it reaches, when that is more than what was measured.
    var span: ClosedRange<Date>?
    /// The most there can be: a hairline, and the axis reaches it.
    var limit: Double?
    var height: CGFloat = 220
    /// Names the lines under them, when there are several.
    var legend = true
    var empty = "Nothing measured in this range"
    /// Said in the part before the first measured moment, when that is empty by design.
    var note: String?
    /// Only the line and how high it goes, from edge to edge of its pane, with when it begins and ends
    /// under it: the page itself says the moment pointed at (`chartClock`).
    var bare = false
    /// A value as it is said, "65 MB"; without it, as its unit is.
    var format: ((Double) -> String)?

    @State private var id = UUID()
    @State private var own = ChartClock()
    @State private var allNames = false
    @Environment(\.chartClock) private var shared
    @Environment(\.ground) private var ground
    @ScaledMetric(relativeTo: .caption) private var grown: CGFloat = 1
    /// How large the marks are: they stop growing before they cover a drawing this small.
    private var scale: CGFloat { min(grown, 4 / 3) }
    private var gutter: CGFloat { 54 * scale }
    private var foot: CGFloat { 26 * scale }

    init(_ label: String, times: [Date], series: [Series], unit: ChartUnit, step: TimeInterval = 60, span: ClosedRange<Date>? = nil, limit: Double? = nil,
         height: CGFloat = 220, legend: Bool = true, empty: String = "Nothing measured in this range", note: String? = nil, bare: Bool = false,
         format: ((Double) -> String)? = nil) {
        self.label = label
        self.times = times
        self.series = series
        self.unit = unit
        self.step = step
        self.span = span
        self.limit = limit
        self.height = height
        self.legend = legend
        self.empty = empty
        self.note = note
        self.bare = bare
        self.format = format
    }

    private static let head: CGFloat = 8
    /// How near a line someone points to mean that line.
    private static let near: CGFloat = 26

    private var clock: ChartClock { shared ?? own }
    private var measured: Bool { series.contains { $0.values.contains { $0 != nil } } }
    /// The line that is lit, when it is one of this chart's.
    private var lit: String? { series.contains { $0.owner == clock.line } ? clock.line : nil }
    private func isMeasured(_ i: Int) -> Bool { series.contains { $0.values.indices.contains(i) && $0.values[i] != nil } }

    private func say(_ v: Double) -> String {
        if let format { return format(v) }
        return switch unit {
        case .count: Format.count(Int(v.rounded()))
        case .percent: Format.percent(v)
        case .bytes: Format.bytes(v)
        case .milliseconds: Format.latency(v)
        case .cores: Format.cores(v)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { box in
                let plot = Plot(size: box.size, gutter: bare ? 0 : gutter, head: bare ? foot : Self.head, foot: foot, from: from, until: until, axis: axis)
                ZStack(alignment: .topLeading) {
                    if bare { edges(plot) } else { grid(plot) }
                    if measured {
                        lines(plot)
                        if let note, let first = times.first, plot.x(first) - plot.left > 160 {
                            Text(note).type(.caption).foregroundStyle(.fgSubtle).position(x: (plot.left + plot.x(first)) / 2, y: plot.top + plot.tall / 2)
                        }
                        pointed(plot)
                    } else {
                        Text(empty).type(.caption).foregroundStyle(.fgSubtle)
                            .position(x: plot.left + plot.width / 2, y: plot.top + plot.tall / 2)
                    }
                }
                .contentShape(.rect)
                #if os(macOS)
                .onContinuousHover { phase in
                    if case .active(let p) = phase { point(p, plot) } else { leave() }
                }
                #else
                .gesture(HoldAndSlide { p in if let p { point(p, plot) } else { leave() } })
                .sensoryFeedback(.selection, trigger: clock.chart == id ? clock.at : nil) { $1 != nil }
                #endif
            }
            .frame(height: height)
            // What is not readable at this size is spoken.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .zIndex(1)
            if legend, series.count > 1 { names }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(spoken)
        .accessibilityChartDescriptor(Described(label: label, times: times, series: series, top: axis.top, say: say))
        .onDisappear(perform: leave)
    }

    // MARK: What it spans

    private var from: Date { min(span?.lowerBound ?? .distantFuture, times.first ?? span?.lowerBound ?? .now.addingTimeInterval(-3600)) }
    private var until: Date { max(max(span?.upperBound ?? .distantPast, times.last ?? span?.upperBound ?? .now), from + 1) }
    private var axis: ChartAxis { ChartAxis(upTo: max(series.lazy.flatMap(\.values).compactMap { $0 }.max() ?? 0, limit ?? 0), unit) }

    private var spoken: String {
        guard measured else { return empty }
        return series.prefix(8).compactMap { s in
            guard let last = s.values.last(where: { $0 != nil }) ?? nil, let most = s.values.compactMap({ $0 }).max() else { return nil }
            return "\(series.count > 1 ? s.name + " " : "")\(say(last)), up to \(say(most))"
        }.joined(separator: "; ")
    }

    // MARK: Drawing

    private func grid(_ plot: Plot) -> some View {
        SwiftUI.Canvas { context, _ in
            for tick in measured ? plot.axis.ticks : Array(plot.axis.ticks.prefix(1)) {
                let y = plot.y(tick.at)
                context.fill(Path(CGRect(x: plot.left, y: y.rounded() - 0.5, width: plot.width, height: 1)), with: .style(tick.at == 0 ? Ink.borderStrong : Ink.border))
                if measured { context.draw(Text(tick.label).font(.step(.micro)).monospacedDigit().foregroundStyle(.fgSubtle), at: CGPoint(x: 0, y: y), anchor: .leading) }
            }
            for mark in TimeTicks.marks(from: plot.from, until: plot.until, width: plot.width, room: plot.left, scale: scale, measure: { words(context, $0).measure(in: CGSize(width: 200, height: 40)).width }) {
                context.draw(words(context, mark.name), at: CGPoint(x: plot.left + mark.x, y: plot.top + plot.tall + foot / 2 + 3), anchor: .center)
            }
            if let limit {
                context.fill(Path(CGRect(x: plot.left, y: plot.y(limit).rounded() - 0.5, width: plot.width, height: 1)), with: .style(Ink.fgSubtle))
            }
        }
        .accessibilityHidden(true)
    }

    private func edges(_ plot: Plot) -> some View {
        SwiftUI.Canvas { context, _ in
            func say(_ words: String, _ at: CGPoint, _ anchor: UnitPoint) {
                context.draw(Text(words).font(.step(.micro)).monospacedDigit().foregroundStyle(.fgSubtle), at: at, anchor: anchor)
            }
            for y in [plot.top, plot.top + plot.tall] {
                context.fill(Path(CGRect(x: 0, y: y.rounded() - 0.5, width: plot.width, height: 1)), with: .style(Ink.border))
            }
            guard measured else { return }
            say(self.say(plot.axis.top), CGPoint(x: plot.width - 20, y: plot.top - 5), .bottomTrailing)
            // Over a day both ends have the same time: only their days tell them apart.
            let name = plot.until.timeIntervalSince(plot.from) > 80_000 ? Format.dayTime : { Format.time($0, seconds: false) }
            say(name(plot.from), CGPoint(x: 20, y: plot.top + plot.tall + 8), .topLeading)
            say(name(plot.until), CGPoint(x: plot.width - 20, y: plot.top + plot.tall + 8), .topTrailing)
        }
        .accessibilityHidden(true)
    }

    private func words(_ context: GraphicsContext, _ text: String) -> GraphicsContext.ResolvedText {
        context.resolve(Text(text).font(.step(.micro)).monospacedDigit().foregroundStyle(.fgSubtle))
    }

    private func lines(_ plot: Plot) -> some View {
        SwiftUI.Canvas { context, _ in
            let lit = lit
            // The grey ones are the ground the coloured ones stand on, and the lit one is over all.
            let rank = { (s: Series) in s.owner == lit ? 2 : s.isGrey ? 0 : 1 }
            for s in [0, 1, 2].flatMap({ n in series.filter { rank($0) == n } }) {
                let ink = s.ink(lit: lit)
                var layer = context
                layer.opacity = lit == nil || s.owner == lit ? 1 : 0.2
                for run in ChartSteps.runs(s.values) {
                    let points = run.compactMap { i in times.indices.contains(i) ? s.values[i].map { CGPoint(x: plot.x(times[i]), y: plot.y($0)) } : nil }
                    guard let first = points.first, let last = points.last else { continue }
                    if points.count == 1 {
                        layer.fill(Path(ellipseIn: CGRect(x: first.x - 2, y: first.y - 2, width: 4, height: 4)), with: .style(ink))
                        continue
                    }
                    let line = Path { $0.addLines(points) }
                    if series.count == 1 {
                        var ground = line
                        ground.addLine(to: CGPoint(x: last.x, y: plot.y(0)))
                        ground.addLine(to: CGPoint(x: first.x, y: plot.y(0)))
                        ground.closeSubpath()
                        layer.fill(ground, with: .style(ink.opacity(0.06)))
                    }
                    layer.stroke(line, with: .style(ink), style: StrokeStyle(lineWidth: s.isGrey && s.owner != lit ? 1 : 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Pointing

    private func point(_ p: CGPoint, _ plot: Plot) {
        guard measured, let i = ChartSteps.nearest(times, to: plot.date(p.x), measured: isMeasured) else { return }
        let nearest = series.compactMap { s -> (String, CGFloat)? in
            guard s.values.indices.contains(i), let v = s.values[i] else { return nil }
            return (s.owner, abs(plot.y(v) - p.y))
        }.min { $0.1 < $1.1 }
        clock.point(times[i], in: id, line: series.count > 1 ? nearest.flatMap { $0.1 <= Self.near ? $0.0 : nil } : nil)
    }

    private func leave() {
        if clock.chart == id { clock.point(nil, in: nil, line: nil) }
    }

    @ViewBuilder
    private func pointed(_ plot: Plot) -> some View {
        if let at = clock.at, let i = clock.chart == id ? times.firstIndex(of: at) : ChartSteps.holding(at, in: times, step: step), isMeasured(i) {
            let x = plot.x(times[i])
            Rectangle().fill(.fgSubtle).frame(width: 1, height: plot.tall).offset(x: x - 0.5, y: plot.top)
            ForEach(series) { s in
                if s.values.indices.contains(i), let v = s.values[i], lit == nil || lit == s.owner {
                    Circle().fill(s.ink(lit: lit)).frame(width: 7, height: 7)
                        .background { Circle().fill(ground == .page ? Ink.bg : ground == .over ? Ink.surface : Ink.pane).frame(width: 11, height: 11) }
                        .position(x: x, y: plot.y(v))
                }
            }
            if clock.chart == id, !bare { ChartReading(plot: plot, x: x) { reading(i, plot) } }
        }
    }

    private func reading(_ i: Int, _ plot: Plot) -> some View {
        let said = series.compactMap { s in s.values.indices.contains(i) ? s.values[i].map { (series: s, value: $0) } : nil }.sorted { $0.value > $1.value }
        let most = min(10, max(3, Int(height / 22) - 3))
        var shown = said.count > most + 1 ? Array(said.prefix(most)) : said
        // The one that is pointed at is said even when many are higher.
        if let one = said.first(where: { $0.series.owner == lit }), !shown.contains(where: { $0.series.id == one.series.id }) { shown[shown.count - 1] = one }
        return VStack(alignment: .leading, spacing: 3) {
            Text(ChartSteps.name(times[i], step: step)).foregroundStyle(.fgMuted).padding(.bottom, 1)
            ForEach(shown, id: \.series.id) { entry in
                HStack(spacing: 8) {
                    if series.count > 1 || !legend && entry.series.slot != nil {
                        Capsule().fill(entry.series.ink(lit: lit)).frame(width: 12, height: 2)
                        Text(entry.series.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 140, alignment: .leading)
                        Spacer(minLength: 12)
                    }
                    Text(say(entry.value)).fontWeight(.medium).fixedSize()
                }
                .foregroundStyle(lit == nil || lit == entry.series.owner ? .fg : .fgMuted)
            }
            if shown.count < said.count { Text("\(said.count - shown.count) more").foregroundStyle(.fgMuted) }
            if let limit { Text("of \(say(limit))").foregroundStyle(.fgMuted) }
        }
        .type(.caption).monospacedDigit().fixedSize()
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(.surface).depth(.float, radius: Corner.control) }
        .onOver()
    }

    // MARK: Names

    private var names: some View {
        let shown = allNames || series.count <= 12 ? series : Array(series.prefix(10))
        return Flow(spacing: 16, line: 6) {
            ForEach(shown) { s in
                HStack(spacing: 8) {
                    Capsule().fill(s.ink).frame(width: 12, height: 2)
                    Text(s.name).type(.caption).foregroundStyle(clock.line == s.owner ? .fg : .fgMuted).lineLimit(1)
                }
                .contentShape(.rect)
                #if os(macOS)
                .onHover { clock.line = $0 ? s.owner : nil }
                #else
                .onTapGesture { clock.line = clock.line == s.owner ? nil : s.owner }
                #endif
            }
            if shown.count < series.count {
                Button("\(series.count - shown.count) More") { withAnimation(.surface) { allNames = true } }
                    .buttonStyle(.plain).type(.caption, .medium).foregroundStyle(.fgMuted)
            }
        }
        .padding(.leading, gutter)
    }
}

/// Where the points of a chart stand.
private struct Plot {
    let left, top, width, tall: CGFloat
    let from, until: Date
    let axis: ChartAxis

    init(size: CGSize, gutter: CGFloat, head: CGFloat, foot: CGFloat, from: Date, until: Date, axis: ChartAxis) {
        left = gutter
        top = head
        width = max(1, size.width - gutter)
        tall = max(1, size.height - head - foot)
        self.from = from
        self.until = until
        self.axis = axis
    }

    func x(_ date: Date) -> CGFloat { left + CGFloat(date.timeIntervalSince(from) / until.timeIntervalSince(from)) * width }
    func y(_ value: Double) -> CGFloat { top + tall - CGFloat(value / axis.top) * tall }
    func date(_ x: CGFloat) -> Date { from + Double((x - left) / width) * until.timeIntervalSince(from) }
}

/// The values of a moment, on the side of it that has more room.
private struct ChartReading<Content: View>: View {
    let plot: Plot
    let x: CGFloat
    @ViewBuilder var content: Content
    @State private var size = CGSize.zero

    var body: some View {
        let right = x - plot.left < plot.width / 2
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .offset(x: right ? min(x + 12, plot.left + plot.width - size.width) : max(0, x - 12 - size.width), y: plot.top)
            .opacity(size == .zero ? 0 : 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Words one after another, on as many rows as they need.
struct Flow: Layout {
    var spacing: CGFloat = 8
    var line: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = place(bounds.width, subviews).places
        for (view, p) in zip(subviews, places) {
            view.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func place(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, places: [CGPoint]) {
        var places: [CGPoint] = []
        var (x, y, tall, wide): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { (x, y, tall) = (0, y + tall + line, 0) }
            places.append(CGPoint(x: x, y: y))
            wide = max(wide, x + size.width)
            x += size.width + spacing
            tall = max(tall, size.height)
        }
        return (CGSize(width: wide, height: y + tall), places)
    }
}

/// The chart for someone who hears it.
private struct Described: AXChartDescriptorRepresentable {
    let label: String
    let times: [Date]
    let series: [TimeChart.Series]
    let top: Double
    let say: (Double) -> String

    func makeChartDescriptor() -> AXChartDescriptor {
        let start = times.first ?? .now
        let x = AXNumericDataAxisDescriptor(title: "Time", range: 0...max(1, (times.last ?? start).timeIntervalSince(start)), gridlinePositions: []) { Format.time(start + $0, seconds: false) }
        let y = AXNumericDataAxisDescriptor(title: label, range: 0...max(top, 1e-9), gridlinePositions: [], valueDescriptionProvider: say)
        return AXChartDescriptor(title: label, summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: series.map { s in
            AXDataSeriesDescriptor(name: s.name, isContinuous: true, dataPoints: zip(times, s.values).compactMap { t, v in
                v.map { AXDataPoint(x: t.timeIntervalSince(start), y: $0) }
            })
        })
    }
}

#if os(iOS)
/// A finger held on a chart reads it, and slides along; one that moves at once scrolls the page. SwiftUI's
/// own long press with a drag after it keeps the page from scrolling wherever a chart is.
struct HoldAndSlide: UIGestureRecognizerRepresentable {
    /// Where it is, and nil once it is lifted.
    let at: (CGPoint?) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 0.15
        return hold
    }

    func handleUIGestureRecognizerAction(_ hold: UILongPressGestureRecognizer, context: Context) {
        switch hold.state {
        case .began, .changed: at(context.converter.localLocation)
        case .ended, .cancelled, .failed: at(nil)
        default: break
        }
    }
}
#endif
