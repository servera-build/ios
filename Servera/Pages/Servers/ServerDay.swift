import SwiftUI

/// How a measure went: one line in the text's colour, its points at their time, empty where nothing
/// was measured. Pointing at it says how much it was, and when.
struct ServerDay: View {
    let node: ServerNode
    let client: APIClient
    let measure: ServerMeasure
    let answers: Bool
    @Environment(\.isWide) private var wide
    @State private var hours = 24
    /// What was measured, by the range it was asked for, and when that was.
    @State private var read: [Int: (points: [ServerMetrics.Point], at: Date)] = [:]
    @State private var failed = false
    @State private var at: Moment?

    private struct Moment: Equatable {
        let at: Date
        let share: Double
    }

    var body: some View {
        let moments = (read[hours]?.points ?? []).compactMap { p in p.share(measure).map { Moment(at: p.ts, share: $0) } }
        let words = at.map(then) ?? now
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                let layout = wide ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                layout {
                    Text(words.0).foregroundStyle(.fg)
                    if !words.1.isEmpty { Text(words.1).foregroundStyle(.fgMuted) }
                }
                .type(wide ? .body : .caption)
                .monospacedDigit()
                .lineLimit(1)
                Spacer(minLength: 0)
                Segmented("Time range", selection: $hours, options: [(1, "1 hr"), (24, "24 hr"), (168, "7 days")])
            }
            .frame(minHeight: 36)
            line(moments)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .task(id: hours) {
            while !Task.isCancelled {
                do {
                    let fresh: ServerMetrics = try await client.get("/nodes/\(node.id.uuidString)/metrics", query: ["since": "\(hours)h"])
                    withAnimation(read[hours] == nil ? .surface : nil) { read[hours] = (fresh.points, .now) }
                    failed = false
                } catch is CancellationError {
                } catch {
                    failed = !Task.isCancelled
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .onChange(of: hours) { at = nil }
        .onChange(of: measure) { at = nil }
    }

    // MARK: In words

    private var whole: Double? {
        switch measure {
        case .cpu: node.capacity?.cpus
        case .memory: node.capacity?.memoryBytes
        case .disk: node.capacity?.diskBytes
        }
    }

    /// A share in the measure's own unit: CPU in percent, memory and disk in bytes.
    private func amount(_ share: Double) -> String {
        guard measure != .cpu, let whole else { return Format.percent(share * 100) }
        return Format.bytes(share * whole)
    }

    /// How much it is now, and of how much: "3.4 GB", "of 16 GB".
    private var now: (String, String) {
        guard let whole else { return ("", "") }
        let written = measure == .cpu ? Format.cores : { Format.bytes($0) }
        guard answers, let percent = node.usage(measure) else { return (written(whole), "") }
        return (written(percent / 100 * whole).replacing(" vCPU", with: ""), "of \(written(whole))")
    }

    /// What it was at a moment: "3.1 GB", "at 14:20".
    private func then(_ m: Moment) -> (String, String) {
        (amount(m.share), hours > 24 ? "on \(Format.dayTime(m.at))" : "at \(Clock.time(m.at, seconds: false))")
    }

    // MARK: The line

    private static let height: CGFloat = 168
    /// Room for the words over the top line.
    private static let head: CGFloat = 20

    private func y(_ share: Double) -> CGFloat { Self.height - 1 - CGFloat(share) * (Self.height - 1 - Self.head) }

    private func line(_ moments: [Moment]) -> some View {
        let to = read[hours]?.at ?? .now, from = to.addingTimeInterval(Double(-hours) * 3600)
        let waiting = read[hours] == nil && !failed
        let peak = moments.map(\.share).max() ?? 0
        // The smallest round share of the whole that leaves the peak some room.
        let top = [0.05, 0.1, 0.25, 0.5].first { peak * 1.25 <= $0 } ?? 1
        return VStack(spacing: 8) {
            GeometryReader { box in
                let width = box.size.width
                let x = { (date: Date) in CGFloat(date.timeIntervalSince(from) / to.timeIntervalSince(from)) * width }
                ZStack(alignment: .topLeading) {
                    ForEach(moments.isEmpty && !waiting ? [0] : [1, 0.5, 0], id: \.self) { share in
                        Rectangle().fill(.border).frame(height: 1).offset(y: y(share))
                    }
                    ZStack(alignment: .topLeading) {
                        let pieces = Self.pieces(moments).map { $0.map { CGPoint(x: x($0.at), y: y($0.share / top)) } }
                        Path { path in
                            for piece in pieces {
                                path.addLines(piece)
                                path.addLine(to: CGPoint(x: piece.last!.x, y: Self.height - 1))
                                path.addLine(to: CGPoint(x: piece[0].x, y: Self.height - 1))
                                path.closeSubpath()
                            }
                        }
                        .fill(.fg.opacity(0.05))
                        Path { path in for piece in pieces { path.addLines(piece) } }
                            .stroke(.fg, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    }
                    .id("\(measure)\(hours)")
                    .transition(.opacity)
                    if !moments.isEmpty {
                        ForEach([1, 0.5], id: \.self) { share in
                            Text(amount(share * top)).type(.micro).monospacedDigit().foregroundStyle(.fgSubtle).fixedSize()
                                .frame(height: Self.head - 2, alignment: .bottomLeading)
                                .offset(y: y(share) - Self.head)
                        }
                    }
                    if let at {
                        Rectangle().fill(.fgSubtle).frame(width: 1, height: Self.height - Self.head).offset(x: x(at.at), y: Self.head)
                    }
                    if moments.isEmpty, !waiting {
                        Text(failed ? "Could not be read" : "Nothing measured yet").type(.body).foregroundStyle(.fgMuted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .contentShape(.rect)
                #if os(macOS)
                .onContinuousHover { phase in
                    if case .active(let p) = phase { point(p.x / width, moments, from, to) } else { at = nil }
                }
                #else
                .gesture(LongPressGesture(minimumDuration: 0.15).sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { if case .second(true, let drag?) = $0 { point(drag.location.x / width, moments, from, to) } }
                    .onEnded { _ in at = nil })
                .sensoryFeedback(.selection, trigger: at) { $1 != nil }
                #endif
            }
            .frame(height: Self.height)
            .accessibilityElement()
            .accessibilityLabel(moments.isEmpty ? "\(measure.label): nothing measured" : "\(measure.label): up to \(amount(peak))")
            marks(from, to)
        }
        .padding(.top, 8)
    }

    /// Round moments of the clock under the line.
    private func marks(_ from: Date, _ to: Date) -> some View {
        GeometryReader { box in
            let all = Self.clock(from, to).filter {
                let x = $0.timeIntervalSince(from) / to.timeIntervalSince(from)
                return x > 0.04 && x < 0.96
            }
            ForEach(Array(all.enumerated()), id: \.element) { i, date in
                if wide || i % 2 == 0 {
                    Text(hours > 48 ? Format.shortDate(date) : Clock.time(date, seconds: false))
                        .type(.micro).monospacedDigit().foregroundStyle(.fgSubtle).fixedSize()
                        .position(x: CGFloat(date.timeIntervalSince(from) / to.timeIntervalSince(from)) * box.size.width, y: 8)
                }
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }

    private func point(_ part: CGFloat, _ moments: [Moment], _ from: Date, _ to: Date) {
        let date = from.addingTimeInterval(Double(part) * to.timeIntervalSince(from))
        at = moments.min { abs($0.at.timeIntervalSince(date)) < abs($1.at.timeIntervalSince(date)) }
    }

    /// A span in which nothing was measured stays empty.
    private static func pieces(_ moments: [Moment]) -> [[Moment]] {
        let gaps = zip(moments.dropFirst(), moments).map { $0.at.timeIntervalSince($1.at) }.sorted()
        let usual = gaps.isEmpty ? 0 : gaps[gaps.count / 2]
        var out: [[Moment]] = []
        for m in moments {
            if let last = out.last?.last, m.at.timeIntervalSince(last.at) <= usual * 2.5 { out[out.count - 1].append(m) } else { out.append([m]) }
        }
        return out
    }

    private static func clock(_ from: Date, _ to: Date) -> [Date] {
        let calendar = Calendar.current, span = to.timeIntervalSince(from)
        let every: (Calendar.Component, Int) = span <= 7200 ? (.minute, 15) : span <= 48 * 3600 ? (.hour, 6) : (.day, 1)
        var date = calendar.startOfDay(for: from)
        var out: [Date] = []
        while date < to {
            if date > from { out.append(date) }
            guard let next = calendar.date(byAdding: every.0, value: every.1, to: date) else { break }
            date = next
        }
        return out
    }
}
