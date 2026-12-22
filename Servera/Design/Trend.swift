import SwiftUI

/// A figure and its line: what it is, how much now, and how it went. The line is drawn in the text's
/// colour, without axes: its shape is the point. Its points stand at their time, and a span nobody
/// measured stays empty. A pointer or a finger on it puts the value and the time under it in the
/// figure's place.
struct Trend: View {
    enum Figure: Equatable {
        case known(String)
        case loading
        /// Nobody can say; why, where that is known.
        case unknown(String?)
    }

    let label: String
    let figure: Figure
    let points: [(date: Date, value: Double)]
    /// What the line stands in: charts beside each other have the same one.
    let window: ClosedRange<Date>
    /// The most there can be: a hairline, and the scale reaches it.
    var limit: Double?
    let format: (Double) -> String
    @State private var at: Date?

    init(_ label: String, _ figure: Figure, points: [(date: Date, value: Double)], window: ClosedRange<Date>, limit: Double? = nil, format: @escaping (Double) -> String) {
        self.label = label
        self.figure = figure
        self.points = points
        self.window = window
        self.limit = limit
        self.format = format
    }

    var body: some View {
        let lines = TrendLine.stretches(points, in: window), all = lines.flatMap(\.self)
        let peak = max(all.map(\.value).max() ?? 0, 0), top = max(limit ?? 0, peak)
        let hover = at.flatMap { at in all.min { abs($0.date.timeIntervalSince(at)) < abs($1.date.timeIntervalSince(at)) } }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(hover.map { Clock.time($0.date, seconds: false) } ?? label).type(.caption).foregroundStyle(.fgMuted).monospacedDigit().lineLimit(1)
                now(hover.map { .known(format($0.value)) } ?? figure)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            GeometryReader { box in
                let place = TrendLine.Place(window: window, top: top, size: box.size)
                ZStack(alignment: .topLeading) {
                    TrendLine(lines: lines, place: place, closed: true).fill(.fg.opacity(0.05))
                    if let limit, !all.isEmpty {
                        Rectangle().fill(.borderStrong).frame(height: 1).offset(y: place.y(limit))
                    }
                    TrendLine(lines: lines, place: place, closed: false).stroke(.fg, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    // The first reading of all is the figure itself: a dot of it says nothing.
                    if all.count > 1 {
                        ForEach(lines.filter { $0.count == 1 }.flatMap(\.self), id: \.date) { alone in
                            Circle().fill(.fg).frame(width: 4, height: 4).position(x: min(max(place.x(alone.date), 3), box.size.width - 3), y: place.y(alone.value))
                        }
                    }
                    if let hover { Rectangle().fill(.fgSubtle).frame(width: 1).offset(x: place.x(hover.date)) }
                }
                .contentShape(.rect)
                #if os(macOS)
                .onContinuousHover { phase in
                    if case .active(let p) = phase { at = place.date(p.x) } else { at = nil }
                }
                #else
                .gesture(LongPressGesture(minimumDuration: 0.15).sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { if case .second(true, let drag?) = $0 { at = place.date(drag.location.x) } }
                    .onEnded { _ in at = nil })
                .sensoryFeedback(.selection, trigger: hover?.date) { $1 != nil }
                #endif
            }
            .frame(height: 56)
            .padding(.top, 12)
        }
        .onPane()
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(spoken + (all.isEmpty ? "" : ", up to \(format(peak))"))
    }

    @ViewBuilder
    private func now(_ figure: Figure) -> some View {
        switch figure {
        case .known(let text): Text(text).type(.title, .semibold).foregroundStyle(.fg).monospacedDigit().lineLimit(1)
        case .unknown(let why): Text("—").type(.title, .semibold).foregroundStyle(.fg).help(why ?? "")
        // As tall as the figure it stands for.
        case .loading: Text(" ").type(.title, .semibold).overlay(alignment: .leading) { Skeleton(width: 56, height: 17) }
        }
    }

    private var spoken: String {
        switch figure {
        case .known(let text): text
        case .unknown: "Unknown"
        case .loading: "Loading"
        }
    }
}

private struct TrendLine: Shape {
    typealias Reading = (date: Date, value: Double)

    /// Where a reading stands.
    struct Place {
        let window: ClosedRange<Date>
        let top: Double
        let size: CGSize
        private var span: TimeInterval { max(window.upperBound.timeIntervalSince(window.lowerBound), 1) }

        func x(_ date: Date) -> CGFloat { CGFloat(date.timeIntervalSince(window.lowerBound) / span) * size.width }
        /// A little air under the line and above its highest point.
        func y(_ value: Double) -> CGFloat { size.height - 10 - CGFloat(value / (top == 0 ? 1 : top)) * (size.height - 13) }
        func date(_ x: CGFloat) -> Date { window.lowerBound.addingTimeInterval(Double(x / max(size.width, 1)) * span) }
    }

    let lines: [[Reading]]
    let place: Place
    let closed: Bool

    /// What was measured within the window, in order, cut where nothing was measured for longer than usual.
    static func stretches(_ points: [Reading], in window: ClosedRange<Date>) -> [[Reading]] {
        let all = points.filter { window.contains($0.date) && $0.value.isFinite }
        let steps = zip(all.dropFirst(), all).map { $0.date.timeIntervalSince($1.date) }
        let usual = steps.count > 1 ? steps.sorted()[(steps.count - 1) / 2] : .infinity
        var out: [[Reading]] = []
        for (i, reading) in all.enumerated() {
            if i == 0 || steps[i - 1] > 2.5 * usual { out.append([reading]) } else { out[out.count - 1].append(reading) }
        }
        return out
    }

    func path(in rect: CGRect) -> Path {
        Path { p in
            for line in lines where line.count > 1 {
                p.addLines(line.map { CGPoint(x: place.x($0.date), y: place.y($0.value)) })
                if closed {
                    p.addLine(to: CGPoint(x: place.x(line[line.count - 1].date), y: rect.maxY))
                    p.addLine(to: CGPoint(x: place.x(line[0].date), y: rect.maxY))
                    p.closeSubpath()
                }
            }
        }
    }
}
