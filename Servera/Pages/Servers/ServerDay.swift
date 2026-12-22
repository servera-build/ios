import SwiftUI

/// How a measure went, in its own unit: vCPU, or bytes of memory and disk.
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

    var body: some View {
        let to = read[hours]?.at ?? .now
        let points = (read[hours]?.points ?? []).compactMap { p in p.share(measure).map { (p.ts, $0 * (whole ?? 0)) } }
        let step = Self.step(points), line = Self.line(points, step)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                let layout = wide ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                layout {
                    Text(now.0).foregroundStyle(.fg)
                    if !now.1.isEmpty { Text(now.1).foregroundStyle(.fgMuted) }
                }
                .type(wide ? .body : .caption)
                .monospacedDigit()
                .lineLimit(1)
                Spacer(minLength: 0)
                Segmented("Time range", selection: $hours, options: [(1, "1 hr"), (24, "24 hr"), (168, "7 days")])
            }
            .frame(minHeight: 36)
            TimeChart(measure.label, times: line.map(\.0), series: [.init(id: measure.label, name: measure.label, values: line.map(\.1))],
                      unit: measure == .cpu ? .cores : .bytes, step: step, span: Self.drawn(points, step, from: to.addingTimeInterval(Double(-hours) * 3600), to: to),
                      height: 200, empty: failed ? "Could not be read" : read[hours] == nil ? "" : "Nothing measured yet")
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
    }

    private var whole: Double? {
        switch measure {
        case .cpu: node.capacity?.cpus
        case .memory: node.capacity?.memoryBytes
        case .disk: node.capacity?.diskBytes
        }
    }

    /// How much it is now, and of how much: "3.4 GB", "of 16 GB".
    private var now: (String, String) {
        guard let whole else { return ("", "") }
        let written = measure == .cpu ? Format.cores : { Format.bytes($0) }
        guard answers, let percent = node.usage(measure) else { return (written(whole), "") }
        return (written(percent / 100 * whole).replacing(" vCPU", with: ""), "of \(written(whole))")
    }

    /// How far apart the points are, most of the time.
    private static func step(_ points: [(Date, Double)]) -> TimeInterval {
        let gaps = zip(points.dropFirst(), points).map { $0.0.timeIntervalSince($1.0) }.sorted()
        return gaps.isEmpty ? 60 : gaps[gaps.count / 2]
    }

    /// From when to when it is drawn. A measurement stands for the time around it, so a line that has
    /// something of its first and last moments reaches both edges.
    private static func drawn(_ points: [(Date, Double)], _ step: TimeInterval, from: Date, to: Date) -> ClosedRange<Date> {
        guard points.count > 1, let first = points.first?.0, let last = points.last?.0 else { return from...to }
        return (first.timeIntervalSince(from) < step * 2 ? first : from)...(to.timeIntervalSince(last) < step * 2.5 ? last : to)
    }

    /// The points, with an empty one wherever nothing was measured for longer than usual.
    private static func line(_ points: [(Date, Double)], _ usual: TimeInterval) -> [(Date, Double?)] {
        var out: [(Date, Double?)] = []
        for point in points {
            if let last = out.last?.0, point.0.timeIntervalSince(last) > usual * 2.5 { out.append((last.addingTimeInterval(usual), nil)) }
            out.append((point.0, point.1))
        }
        return out
    }
}
