import SwiftUI

/// How much was written over the span, and how much of it failed: a low map of the lines under it.
/// Pressing a bar goes into its step, dragging over some goes into theirs.
struct LogHistogram: View {
    let bars: [LogSource.Bar]?
    let pick: (LogSpan) -> Void
    @State private var at: Int?
    @State private var start: Int?
    @Environment(\.isWide) private var wide

    private static let tall: CGFloat = 40

    private var step: TimeInterval { (bars?.count ?? 0) > 1 ? bars![1].at.timeIntervalSince(bars![0].at) : 60 }

    /// What is pointed at: a step, or all of them from where the drag began.
    private var pointed: ClosedRange<Int>? {
        guard let bars, let at, bars.indices.contains(at) else { return nil }
        let other = start.map { min(max($0, 0), bars.count - 1) } ?? at
        return min(at, other)...max(at, other)
    }

    var body: some View {
        GeometryReader { box in
            let width = box.size.width
            ZStack(alignment: .topLeading) {
                SwiftUI.Canvas { draw($0, $1) }
                    .contentShape(.rect.size(width: width, height: Self.tall + 4))
                    .gesture(drag(width))
                    #if os(macOS)
                    .onContinuousHover { phase in
                        guard start == nil else { return }
                        if case .active(let p) = phase, p.y <= Self.tall + 4 { at = index(p.x, width) } else { at = nil }
                    }
                    .background { if start != nil { Color.clear.macKey(53, modifiers: []) { start = nil; at = nil } } }
                    #endif
                    .sensoryFeedback(.selection, trigger: start == nil ? nil : at)
                if let pointed, let bars { said(bars, pointed, width) }
            }
        }
        .frame(height: 60)
        .accessibilityElement()
        .accessibilityLabel("Lines over time")
        .accessibilityValue(bars.map { bars in "\(Format.plural(bars.reduce(0) { $0 + $1.total }, "line")), \(Format.plural(bars.reduce(0) { $0 + $1.errors }, "error"))" } ?? "")
    }

    private func index(_ x: CGFloat, _ width: CGFloat) -> Int? {
        guard let count = bars?.count, count > 0 else { return nil }
        return min(count - 1, max(0, Int(x / width * CGFloat(count))))
    }

    private func drag(_ width: CGFloat) -> some Gesture {
        // On a phone a finger that goes up or down scrolls nothing here, but may leave the bars.
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                if start == nil, drag.translation == .zero || at == nil { start = index(drag.startLocation.x, width) }
                if start != nil { at = index(drag.location.x, width) }
            }
            .onEnded { _ in
                if start != nil, let bars, let range = pointed, range.count > 1 || bars[range.lowerBound].total > 0 {
                    pick(LogSpan(bars[range.lowerBound].at, bars[range.upperBound].at + step))
                }
                start = nil
                at = nil
            }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        guard let bars, !bars.isEmpty else {
            return context.fill(Path(roundedRect: CGRect(x: 0, y: Self.tall - 2, width: size.width, height: 2), cornerRadius: 1), with: .style(Ink.surface2))
        }
        let most = CGFloat(max(1, bars.lazy.map(\.total).max() ?? 1))
        let each = size.width / CGFloat(bars.count)
        for (i, bar) in bars.enumerated() {
            var context = context
            if start != nil, let pointed, !pointed.contains(i) { context.opacity = 0.4 }
            let x = CGFloat(i) * each + (each > 3 ? 1 : 0.25), width = max(0.5, each - (each > 3 ? 2 : 0.5))
            guard bar.total > 0 else {
                context.fill(Path(CGRect(x: x, y: Self.tall - 2, width: width, height: 2)), with: .style(Ink.surface2))
                continue
            }
            let tall = max(2, CGFloat(bar.total) / most * Self.tall)
            let box = CGRect(x: x, y: Self.tall - tall, width: width, height: tall)
            let shape = Path(roundedRect: box, cornerRadii: .init(topLeading: min(2, tall / 2), topTrailing: min(2, tall / 2)))
            context.fill(shape, with: .style(Ink.fgSubtle.opacity(pointed?.contains(i) == true ? 0.6 : 0.3)))
            if bar.errors > 0 {
                let red = max(2, CGFloat(bar.errors) / CGFloat(bar.total) * tall)
                context.clip(to: shape)
                context.fill(Path(CGRect(x: x, y: Self.tall - red, width: width, height: red)), with: .style(Ink.danger))
            }
        }
        let from = bars[0].at, until = bars[bars.count - 1].at + step
        let ticks = TimeTicks(from: from, until: until, most: max(2, Int(size.width / (wide ? 100 : 76))))
        for date in ticks.at {
            let text = context.resolve(Text(ticks.name(date)).font(.step(.micro)).monospacedDigit().foregroundStyle(.fgSubtle))
            let half = text.measure(in: CGSize(width: 200, height: 40)).width / 2
            let x = CGFloat(date.timeIntervalSince(from) / until.timeIntervalSince(from)) * size.width
            if x > half, x < size.width - half { context.draw(text, at: CGPoint(x: x, y: Self.tall + 12), anchor: .center) }
        }
    }

    private func said(_ bars: [LogSource.Bar], _ range: ClosedRange<Int>, _ width: CGFloat) -> some View {
        let seen = bars[range]
        let errors = seen.reduce(0) { $0 + $1.errors }
        return Beside(x: (CGFloat(range.lowerBound + range.upperBound + 1) / 2) / CGFloat(bars.count) * width, width: width) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LogSpan(bars[range.lowerBound].at, bars[range.upperBound].at + step).name()).foregroundStyle(.fgMuted)
                Text(Format.plural(seen.reduce(0) { $0 + $1.total }, "line")).foregroundStyle(.fg)
                if errors > 0 { HStack(spacing: 6) { Dot(.danger, size: 6); Text(Format.plural(errors, "error")).foregroundStyle(.fg) } }
            }
            .type(.caption).monospacedDigit().fixedSize()
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background { RoundedRectangle(cornerRadius: Corner.control, style: .continuous).fill(.surface).depth(.float, radius: Corner.control) }
            .onOver()
        }
        .offset(y: 64)
    }

    /// Under a place, and never over the edges.
    private struct Beside<Content: View>: View {
        let x, width: CGFloat
        @ViewBuilder var content: Content
        @State private var own: CGFloat = 0

        var body: some View {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { own = $0 }
                .offset(x: min(max(0, x - own / 2), max(0, width - own)))
                .opacity(own == 0 ? 0 : 1)
                .allowsHitTesting(false)
        }
    }
}
