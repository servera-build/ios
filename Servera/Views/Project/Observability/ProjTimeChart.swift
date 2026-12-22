import Charts
import SwiftUI

/// A line per item over time (TimeChart.tsx): step lines, one y axis with round steps, a quiet grid,
/// a legend under the plot. A finger held on it shows every item's value at that step, and sliding moves
/// along; gaps (no value) break the line rather than invent one.
struct ProjTimeChart: View {
    struct Series: Identifiable {
        let id: String
        let name: String
        let slot: Int
        let values: [Double?]
    }

    let times: [Date]
    let series: [Series]
    let format: (Double) -> String
    var height: CGFloat = 200
    /// Counts: the axis steps by whole numbers.
    var integer = false
    @State private var selected: Date?

    private struct Run: Identifiable {
        let id: String
        let slot: Int
        let points: [(Date, Double)]
    }

    /// Each series cut at its gaps into runs that are drawn as lines of their own.
    private var runs: [Run] {
        series.flatMap { s -> [Run] in
            var out: [Run] = []
            var current: [(Date, Double)] = []
            for (i, v) in s.values.enumerated() where i < times.count {
                if let v {
                    current.append((times[i], v))
                } else if !current.isEmpty {
                    out.append(Run(id: "\(s.id)-\(out.count)", slot: s.slot, points: current))
                    current = []
                }
            }
            if !current.isEmpty { out.append(Run(id: "\(s.id)-\(out.count)", slot: s.slot, points: current)) }
            return out
        }
    }

    private var hasData: Bool { series.contains { $0.values.contains { $0 != nil } } }

    /// A round maximum for the y axis and its four steps.
    private var scale: (top: Double, ticks: [Double]) {
        let max = series.flatMap { $0.values.compactMap { $0 } }.max() ?? 0
        guard max > 0 else { return integer ? (4, [0, 1, 2, 3, 4]) : (1, [0, 0.25, 0.5, 0.75, 1]) }
        let raw = Swift.max(max / 4, integer ? 1 : 0)
        let mag = pow(10, floor(log10(raw)))
        let step = [1, 2, 2.5, 5, 10].map { $0 * mag }.first { $0 >= raw } ?? 10 * mag
        return (step * 4, [0, step, step * 2, step * 3, step * 4])
    }

    private var index: Int? {
        guard let selected, !times.isEmpty else { return nil }
        return times.indices.min { abs(times[$0].timeIntervalSince(selected)) < abs(times[$1].timeIntervalSince(selected)) }
    }

    /// The range's first and last step; one step alone gets a minute of room.
    private var xDomain: ClosedRange<Date> {
        let first = times.first ?? .now
        return first...max(times.last ?? first, first.addingTimeInterval(60))
    }

    private var span: TimeInterval { (times.last ?? .now).timeIntervalSince(times.first ?? .now) }

    var body: some View {
        let s = scale
        VStack(alignment: .leading, spacing: 10) {
            Chart {
                ForEach(runs) { run in
                    ForEach(Array(run.points.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("Time", p.0), y: .value("Value", p.1), series: .value("Run", run.id))
                            .interpolationMethod(.stepEnd)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                            .foregroundStyle(ProjPalette.series(run.slot))
                    }
                    // A value with no neighbour would draw a line of no length: it gets a dot instead.
                    if run.points.count == 1, let p = run.points.first {
                        PointMark(x: .value("Time", p.0), y: .value("Value", p.1))
                            .symbolSize(28)
                            .foregroundStyle(ProjPalette.series(run.slot))
                    }
                }
                if let i = index, hasData {
                    RuleMark(x: .value("Time", times[i]))
                        .foregroundStyle(Theme.borderStrong)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    ForEach(series) { item in
                        if i < item.values.count, let v = item.values[i] {
                            PointMark(x: .value("Time", times[i]), y: .value("Value", v))
                                .symbolSize(50)
                                .foregroundStyle(ProjPalette.series(item.slot))
                        }
                    }
                }
            }
            .chartYScale(domain: 0...s.top)
            .chartXScale(domain: xDomain)
            .chartYAxis {
                AxisMarks(position: .leading, values: hasData ? s.ticks : [0]) { value in
                    AxisGridLine().foregroundStyle(Theme.border)
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(format(v)).font(.ui.caption2.monospacedDigit()).foregroundStyle(Theme.fgSubtle) }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let d = value.as(Date.self) {
                            Text(span > 36 * 3600 ? d.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Locale(identifier: "en_GB")))
                                 : Clock.time(d, seconds: false))
                                .font(.ui.caption2.monospacedDigit())
                                .foregroundStyle(Theme.fgSubtle)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(.rect)
                        .modifier(ProjHoldToRead { point in
                            guard let plot = proxy.plotFrame.map({ geo[$0] }) else { return }
                            selected = proxy.value(atX: point.x - plot.minX, as: Date.self)
                        } ended: {
                            selected = nil
                        })
                }
            }
            #if os(macOS)
            .macPlotHover { fraction in
                selected = xDomain.lowerBound.addingTimeInterval(xDomain.upperBound.timeIntervalSince(xDomain.lowerBound) * fraction)
            } ended: {
                selected = nil
            }
            #endif
            .frame(height: height)
            .overlay {
                if !hasData {
                    Text("No data in this range").font(.ui.subheadline).foregroundStyle(Theme.fgSubtle).padding(.leading, 40)
                }
            }
            .overlay(alignment: .top) { readout }
            .sensoryFeedback(.selection, trigger: index)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(series.map(\.name).joined(separator: ", "))
            .accessibilityValue(series.compactMap { item in item.values.last.flatMap { $0 }.map { "\(item.name) \(format($0))" } }.joined(separator: ", "))
            if series.count > 1 {
                ProjFlow(spacing: 14) {
                    ForEach(series) { item in
                        HStack(spacing: 6) {
                            Circle().fill(ProjPalette.series(item.slot)).frame(width: 8, height: 8)
                            Text(item.name)
                        }
                    }
                }
                .font(.ui.caption)
                .foregroundStyle(Theme.fgMuted)
                .padding(.leading, 2)
            }
        }
    }

    /// Every item's value at the step under the finger, at the top of the plot.
    @ViewBuilder
    private var readout: some View {
        if let i = index, hasData {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(times[i].formatted(Date.FormatStyle(locale: Format.locale).day().month(.abbreviated).year())), \(Clock.time(times[i], seconds: true))").font(.ui.caption2.monospacedDigit()).foregroundStyle(Theme.fgMuted)
                ForEach(series) { item in
                    HStack(spacing: 6) {
                        Circle().fill(ProjPalette.series(item.slot)).frame(width: 7, height: 7)
                        Text(item.name).lineLimit(1)
                        Spacer(minLength: 10)
                        Text(i < item.values.count ? item.values[i].map(format) ?? "–" : "–").fontWeight(.medium).monospacedDigit()
                    }
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fg)
                }
            }
            .padding(10)
            .frame(maxWidth: 220)
            .background(.regularMaterial, in: .rect(cornerRadius: Theme.control))
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .frame(maxWidth: .infinity, alignment: times[i].timeIntervalSince(times.first ?? .now) > span / 2 ? .leading : .trailing)
            .padding(.horizontal, 6)
            .allowsHitTesting(false)
        }
    }
}

/// How a chart is read by touch on a page that is pushed or scrolls: a finger held a moment, then
/// slid. A quick swipe stays the page's, so scrolling and the back swipe never turn into a reading,
/// and a reading never takes the page back.
struct ProjHoldToRead: ViewModifier {
    let moved: (CGPoint) -> Void
    let ended: () -> Void

    func body(content: Content) -> some View {
        #if os(macOS)
        // The Mac reads on hover, at the chart itself (macPlotHover): an overlay gets no hover.
        content
        #else
        content.gesture(
            LongPressGesture(minimumDuration: 0.2)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    if case .second(true, let drag?) = value { moved(drag.location) }
                }
                .onEnded { _ in ended() }
        )
        #endif
    }
}
