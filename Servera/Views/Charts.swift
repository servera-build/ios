import Charts
import SwiftUI

/// A measure over time as the dashboard's Trend draws it: its name, value now and peak, and a thin
/// line. Touch the line to read it: a finger on it shows the value and time under it, and sliding
/// moves along, with a tick at each point, as the system's own charts do.
struct TrendChart: View {
    let label: String
    let value: String
    var note: String?
    let values: [(Date, Double)]
    let format: (Double) -> String
    let tone: Color
    var height: CGFloat = 52
    /// The service's limit in the values' unit: a dashed line, and the scale reaches it (the Mac).
    var limit: Double?
    /// What the figure means, behind an info button beside the label (the Mac).
    var about: String?

    @State private var selected: Date?

    private var point: (Date, Double)? {
        guard let selected, !values.isEmpty else { return nil }
        return values.min { abs($0.0.timeIntervalSince(selected)) < abs($1.0.timeIntervalSince(selected)) }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                if let about {
                    HStack(spacing: 4) {
                        Text(label).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                        HomeInfoButton(text: about)
                    }
                } else {
                    Text(label).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                }
                Text(point.map { format($0.1) } ?? value)
                    .font(.ui.title3.weight(.semibold))
                    .foregroundStyle(point == nil ? Theme.fg : tone)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if let point {
                    Text(Clock.time(point.0, seconds: false) + (Calendar.current.isDateInToday(point.0) ? "" : " · " + point.0.formatted(.dateTime.day().month(.abbreviated))))
                        .font(.ui.caption.monospacedDigit())
                        .foregroundStyle(Theme.fgMuted)
                } else if let line = note ?? peak {
                    Text(line).font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                }
            }
            .frame(width: 104, alignment: .leading)
            .animation(.snappy(duration: 0.15), value: point?.0)
            Chart {
                ForEach(Array(values.enumerated()), id: \.offset) { _, p in
                    LineMark(x: .value("Time", p.0), y: .value(label, p.1))
                        .foregroundStyle(tone)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)
                }
                // A trend needs two points: with fewer (nothing measured in the range yet) the
                // line still runs across, flat, so the row never stands empty.
                if values.count < 2 {
                    RuleMark(y: .value(label, values.first?.1 ?? 0))
                        .foregroundStyle(tone)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                if let limit {
                    RuleMark(y: .value("Limit", limit))
                        .foregroundStyle(Theme.fgSubtle.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                if let point {
                    RuleMark(x: .value("Time", point.0))
                        .foregroundStyle(Theme.fgSubtle)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    PointMark(x: .value("Time", point.0), y: .value(label, point.1))
                        .foregroundStyle(tone)
                        .symbolSize(40)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            // One value alone sits halfway up, not pinned to the top.
            .chartYScale(domain: 0...max((values.map(\.1).max() ?? 1) * (values.count < 2 ? 2 : 1), limit ?? 0, 0.0001) * 1.15)
            .chartXSelection(value: $selected)
            #if os(macOS)
            .macHoverSelection($selected, range: values.first.flatMap { first in values.last.map { first.0...max($0.0, first.0) } })
            #endif
            .frame(height: height)
            .sensoryFeedback(.selection, trigger: point?.0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)")
        .accessibilityValue(note ?? peak ?? "")
    }

    private var peak: String? {
        guard let max = values.map(\.1).max(), max > 0 else { return nil }
        return "peak \(format(max))"
    }
}
