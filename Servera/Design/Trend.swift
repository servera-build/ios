import SwiftUI

/// A figure and its line: what it is, how much now, and how it went. The line is drawn in the text's
/// colour, without axes: its shape is the point. A pointer or a finger on it puts the value and the
/// time under it in the figure's place.
struct Trend: View {
    let label: String
    /// The figure now, or over the range.
    let value: String
    let points: [(date: Date, value: Double)]
    /// The most there can be: a hairline, and the scale reaches it.
    var limit: Double?
    let format: (Double) -> String
    @State private var at: Int?

    init(_ label: String, value: String, points: [(date: Date, value: Double)], limit: Double? = nil, format: @escaping (Double) -> String) {
        self.label = label
        self.value = value
        self.points = points
        self.limit = limit
        self.format = format
    }

    private var measured: Bool { points.count > 1 }
    private var series: [Double] { measured ? points.map(\.value) : [points.first?.value ?? 0, points.first?.value ?? 0] }

    var body: some View {
        let peak = max(series.max() ?? 0, 0)
        let top = max(limit ?? 0, measured ? peak : peak * 2)
        let hover = measured ? at.flatMap { points.indices.contains($0) ? points[$0] : nil } : nil
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(hover.map { Clock.time($0.date, seconds: false) } ?? label).type(.caption).foregroundStyle(.fgMuted).monospacedDigit().lineLimit(1)
                Text(hover.map { format($0.value) } ?? value).type(.title, .semibold).foregroundStyle(.fg).monospacedDigit().lineLimit(1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            GeometryReader { box in
                let size = box.size
                let step = size.width / CGFloat(max(series.count - 1, 1))
                ZStack(alignment: .topLeading) {
                    TrendLine(values: series, top: top, closed: true).fill(.fg.opacity(0.05))
                    if let limit {
                        Rectangle().fill(.borderStrong).frame(height: 1).offset(y: TrendLine.y(limit, top: top, height: size.height))
                    }
                    TrendLine(values: series, top: top, closed: false)
                        .stroke(.fg, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    if let at, hover != nil {
                        Rectangle().fill(.fgSubtle).frame(width: 1).offset(x: CGFloat(at) * step)
                    }
                }
                .contentShape(.rect)
                #if os(macOS)
                .onContinuousHover { phase in
                    if case .active(let p) = phase { point(p.x, step) } else { at = nil }
                }
                #else
                .gesture(LongPressGesture(minimumDuration: 0.15).sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { if case .second(true, let drag?) = $0 { point(drag.location.x, step) } }
                    .onEnded { _ in at = nil })
                .sensoryFeedback(.selection, trigger: at) { $1 != nil }
                #endif
            }
            .frame(height: 56)
            .padding(.top, 12)
        }
        .onPane()
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(measured ? "\(value), up to \(format(peak))" : value)
    }

    private func point(_ x: CGFloat, _ step: CGFloat) {
        guard measured else { return }
        at = min(max(Int((x / step).rounded()), 0), points.count - 1)
    }
}

private struct TrendLine: Shape {
    let values: [Double]
    let top: Double
    let closed: Bool

    /// A little air under the line and above its highest point.
    static func y(_ value: Double, top: Double, height: CGFloat) -> CGFloat {
        height - 10 - CGFloat(value / (top == 0 ? 1 : top)) * (height - 13)
    }

    func path(in rect: CGRect) -> Path {
        let step = rect.width / CGFloat(max(values.count - 1, 1))
        return Path { p in
            for (i, v) in values.enumerated() {
                let point = CGPoint(x: CGFloat(i) * step, y: Self.y(v, top: top, height: rect.height))
                if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
            }
            if closed {
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                p.closeSubpath()
            }
        }
    }
}
