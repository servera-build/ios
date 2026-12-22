import SwiftUI

/// How full a volume is, how it grew, and the disk it stands on: the space it can grow into.
struct VolumeUsagePage: View {
    let project: ProjectModel
    let item: CanvasService
    let volume: VolumeSummary
    @State private var hours: Int
    /// A range was chosen: the way back from an empty one stays.
    @State private var chosen = false
    @State private var usage: VolumeHistory?
    @State private var failure: String?
    @State private var servers: [VolumeServer] = []

    private struct Answer: Decodable, Sendable {
        struct Line: Decodable, Sendable { let id: String; let values: [Double?] }
        let times: [Date]?
        let step: String?
        let series: [Line]?
    }

    init(project: ProjectModel, item: CanvasService, volume: VolumeSummary) {
        self.project = project
        self.item = item
        self.volume = volume
        // A week, or for a volume younger than that the shortest range that holds all of its life.
        let age = volume.createdAt.map { Date.now.timeIntervalSince($0) } ?? .infinity
        _hours = State(initialValue: Self.ranges.first { age < Double($0.value) * 3600 }?.value ?? 168)
    }

    static let ranges: [(value: Int, label: String, name: String)] = [(1, "1 hr", "last hour"), (6, "6 hr", "last 6 hours"), (24, "24 hr", "last 24 hours"), (168, "7 days", "last 7 days")]

    var body: some View {
        let server = servers.first { $0.id == volume.nodeId }
        let history = usage?.ending(with: volume.usedBytes.map(Double.init))
        let used = history?.points.last?.value ?? volume.usedBytes.map(Double.init) ?? 0
        let measured = used > 0 || history?.points.isEmpty == false
        let free = server?.capacity?.diskFree, total = server?.capacity?.diskBytes.flatMap { $0 > 0 ? $0 : nil }
        let full = free.flatMap { f in total.flatMap { DiskPane.tight(free: f, of: $0) } }
        Page {
            Groups {
                BackupHead(says: BackupHeadline(tone: full ?? (measured ? .success : .neutral), title: measured ? "\(Format.bytes(used)) used" : "Not measured yet"),
                           trouble: full.flatMap { tone in server.map { ("\($0.name) is almost full", tone) } }) { EmptyView() }
                if measured || failure != nil {
                    VolumeChart(name: volume.name ?? "This volume", history: history, made: volume.createdAt, failure: failure,
                                hours: chosen || history.map { $0.points.count > 1 } ?? (failure == nil) ? Binding { hours } set: { hours = $0; chosen = true } : nil) { await load() }
                }
                if let server, let free, let total { DiskPane(volume: measured ? volume.name ?? "This volume" : nil, server: server.name, used: used, free: free, total: total, full: full) }
            }
        }
        .task(id: hours) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .task {
            while !Task.isCancelled {
                if let fresh: [VolumeServer] = try? await project.client.get("/nodes") { withAnimation(.surface) { servers = fresh } }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func load() async {
        let range = Self.ranges.first { $0.value == hours }!.name
        var query = project.query
        query["metric"] = "disk"
        query["since"] = "\(hours)h"
        query["services"] = item.id.uuidString
        do {
            let answer: Answer = try await project.client.get("/projects/\(project.id.uuidString)/observability", query: query)
            guard !Task.isCancelled else { return }
            let mine = answer.series?.first { $0.id.lowercased() == volume.id?.uuidString.lowercased() }
            withAnimation(.surface) {
                usage = VolumeHistory(times: answer.times ?? [], values: mine?.values ?? [], step: answer.step.map(ChartSteps.seconds) ?? 0, range: range)
                failure = nil
            }
        } catch is CancellationError {} catch {
            if (error as? URLError)?.code != .cancelled, usage == nil { failure = BackupTime.sentence(Unread.why(error)) }
        }
    }
}

/// How full a volume was over a stretch of time, and how it grew.
struct VolumeHistory: Equatable {
    let times: [Date]
    let values: [Double?]
    /// How long one value covers.
    let step: TimeInterval
    /// "last 7 days": what was asked for.
    let range: String

    init(times: [Date], values: [Double?], step: TimeInterval, range: String) {
        self.range = range
        self.times = times
        self.values = times.indices.map { values.indices.contains($0) ? values[$0] : nil }
        self.step = step > 0 ? step : times.count > 1 ? times[1].timeIntervalSince(times[0]) : 60
    }

    /// The values are averages over a step; `newest` is the last measurement itself, which the line ends with.
    func ending(with newest: Double?) -> Self {
        guard let newest, let last = values.lastIndex(where: { $0 != nil }) else { return self }
        var values = values
        values[last] = newest
        return Self(times: times, values: values, step: step, range: range)
    }

    struct Point: Equatable { let date: Date; let value: Double }
    var points: [Point] { zip(times, values).compactMap { date, value in value.map { Point(date: date, value: $0) } } }

    /// When it was measured first, where that is not the start of the range. A step may begin before the
    /// volume was made.
    func first(made: Date?) -> Date? {
        guard let from = times.first, let to = times.last, let first = points.first?.date,
              first.timeIntervalSince(from) > to.timeIntervalSince(from) * 0.05 else { return nil }
        return max(first, made ?? first)
    }

    /// "+1.2 GB in the last 7 days". It says since when, where it was not measured from the start.
    func grew(made: Date?) -> String? {
        let points = points
        guard points.count > 1, let first = points.first, let last = points.last else { return nil }
        let growth = (last.value - first.value).rounded()
        let when = self.first(made: made).map { "since \(BackupTime.inSentence($0))" } ?? "in the \(range)"
        return growth == 0 ? "No change \(when)" : "\(growth > 0 ? "+" : "−")\(Format.bytes(abs(growth))) \(when)"
    }

    /// A time on it: with its day, where it spans several.
    func clock(_ date: Date) -> String {
        guard let from = times.first, let to = times.last, to.timeIntervalSince(from) > 80_000 else { return Format.time(date, seconds: false) }
        return Format.dayTime(date)
    }
}

/// The line of a volume. What is missing in it was not measured.
private struct VolumeChart: View {
    let name: String
    let history: VolumeHistory?
    let made: Date?
    let failure: String?
    /// None where there is nothing to choose between.
    let hours: Binding<Int>?
    let retry: () async -> Void
    @Environment(\.isWide) private var wide

    @State private var clock = ChartClock()

    var body: some View {
        if let failure, history == nil {
            Row("How full it was", note: failure, tone: .danger) { WorkButton("Try Again", .secondary, .small) { await retry() } }.onPane()
        } else {
            chart
        }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 12) {
            let layout = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            layout {
                Group {
                    if history == nil { Skeleton(width: 176).frame(height: 20) } else { words.type(.body).monospacedDigit().lineLimit(2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let hours {
                    Segmented("Time range", selection: hours, options: VolumeUsagePage.ranges.map { ($0.value, $0.label) })
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
            }
            .padding(.horizontal, 20)
            if history.map({ $0.points.count > 1 }) ?? true {
                TimeChart("Usage over time", times: history?.times ?? [], series: [.init(id: "used", name: name, values: history?.values ?? [])], unit: .bytes, step: history?.step ?? 60,
                          height: 232, empty: "", bare: true)
                    .environment(\.chartClock, clock)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
        }
        .padding(.top, 16)
        .padding(.bottom, history.map { $0.points.count > 1 } ?? true ? 0 : 16)
        .onPane()
    }

    /// The moment pointed at, else how it grew.
    private var words: Text {
        guard let history else { return Text(verbatim: "") }
        if let at = clock.at, let i = history.times.firstIndex(of: at), let value = history.values[i] {
            return Text("\(Text(Format.bytes(value)).fontWeight(.medium).foregroundStyle(.fg)) \(history.clock(at))").foregroundStyle(.fgMuted)
        }
        let said = history.grew(made: made) ?? history.points.first.map { "First measured \(history.first(made: made).map { BackupTime.inSentence($0) } ?? history.clock($0.date))" }
        return Text(said ?? "Not measured in the \(history.range)").foregroundStyle(.fgMuted)
    }
}

/// The disk of its server: this volume's part of it, whose size the title says, everything else, and
/// what is free.
private struct DiskPane: View {
    /// None until it was measured.
    let volume: String?
    let server: String
    let used: Double
    let free: Double
    let total: Double
    let full: Tone?

    /// How near a disk is to full, at the limits of the alert and of the server's own page: red once
    /// writes are about to fail.
    static func tight(free: Double, of total: Double) -> Tone? {
        let gigabyte = 1_073_741_824.0
        if free >= total * 0.1, free >= 5 * gigabyte { return nil }
        return free < gigabyte ? .danger : .warning
    }

    var body: some View {
        let rest = max(0, total - free - used)
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { title; Spacer(minLength: 16); left }
                VStack(alignment: .leading, spacing: 2) { title; left }
            }
            GeometryReader { box in
                HStack(spacing: 1) {
                    // A few points at least: megabytes on a disk of terabytes are still there.
                    Rectangle().fill(.fg).frame(width: used > 0 ? max(4, box.size.width * min(1, used / total)) : 0)
                    Rectangle().fill(.fgSubtle.opacity(0.5)).frame(width: box.size.width * min(1, rest / total))
                    Spacer(minLength: 0)
                }
                .background(.surface3)
                .clipShape(.capsule)
            }
            .frame(height: 6)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { keys(rest) }
                VStack(alignment: .leading, spacing: 4) { keys(rest) }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .onPane()
        .accessibilityElement(children: .combine)
    }

    private var title: some View { Text("The disk of \(server)").type(.body, .medium).foregroundStyle(.fg).lineLimit(3) }
    private var left: some View { Text("\(Format.bytes(free)) free of \(Format.bytes(total))").type(.body).monospacedDigit().foregroundStyle(full?.ink ?? .fgMuted).lineLimit(3) }

    @ViewBuilder
    private func keys(_ rest: Double) -> some View {
        if let volume { key(.fg, volume) }
        key(.fgSubtle.opacity(0.5), "Everything else \(Format.bytes(rest))")
    }

    private func key(_ ink: some ShapeStyle, _ words: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(ink).frame(width: 8, height: 8)
            Text(words).type(.caption).monospacedDigit().foregroundStyle(.fgMuted).lineLimit(1)
        }
    }
}
