import SwiftUI

/// How full a volume is, how it grew, and the disk it stands on: the space it can grow into.
struct VolumeUsagePage: View {
    let project: ProjectModel
    let item: CanvasService
    let volume: VolumeSummary
    @State private var hours = 168
    @State private var usage: VolumeHistory?
    @State private var failure: String?
    @State private var servers: [VolumeServer] = []
    @State private var asked = 0

    private struct Answer: Decodable, Sendable {
        struct Line: Decodable, Sendable { let id: String; let values: [Double?] }
        let times: [Date]?
        let step: String?
        let series: [Line]?
    }

    static let ranges: [(value: Int, label: String, name: String)] = [(1, "1 hr", "last hour"), (6, "6 hr", "last 6 hours"), (24, "24 hr", "last 24 hours"), (168, "7 days", "last 7 days")]

    var body: some View {
        let server = servers.first { $0.id == volume.nodeId }
        let used = usage?.points.last?.value ?? volume.usedBytes.map(Double.init) ?? 0
        let free = server?.capacity?.diskFree, total = server?.capacity?.diskBytes.flatMap { $0 > 0 ? $0 : nil }
        let full = free.flatMap { f in total.flatMap { DiskPane.tight(free: f, of: $0) } }
        Page {
            Groups {
                BackupHead(says: BackupHeadline(tone: full ?? (used > 0 ? .success : .neutral), title: used > 0 ? "\(Format.bytes(used)) used" : "Not measured yet"),
                           trouble: full.flatMap { tone in server.map { ("\($0.name) is almost full", tone) } }) { EmptyView() }
                VolumeChart(name: volume.name ?? "This volume", history: usage, failure: failure, span: Self.ranges.first { $0.value == hours }!.name, hours: $hours) { asked += 1 }
                if let server, let free, let total { DiskPane(volume: volume.name ?? "This volume", server: server.name, used: used, free: free, total: total, full: full) }
            }
        }
        .task(id: "\(hours) \(asked)") {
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
        var query = project.query
        query["metric"] = "disk"
        query["since"] = "\(hours)h"
        query["services"] = item.id.uuidString
        do {
            let answer: Answer = try await project.client.get("/projects/\(project.id.uuidString)/observability", query: query)
            guard !Task.isCancelled else { return }
            let mine = answer.series?.first { $0.id.lowercased() == volume.id?.uuidString.lowercased() }
            withAnimation(.surface) {
                usage = VolumeHistory(times: answer.times ?? [], values: mine?.values ?? [], step: answer.step.map(ChartSteps.seconds) ?? 0)
                failure = nil
            }
        } catch is CancellationError {} catch {
            if (error as? URLError)?.code != .cancelled, usage == nil { failure = BackupTime.sentence(error.localizedDescription) }
        }
    }
}

/// How full a volume was over a stretch of time, and how it grew.
struct VolumeHistory: Equatable {
    let times: [Date]
    let values: [Double?]
    /// How long one value covers.
    let step: TimeInterval

    init(times: [Date], values: [Double?], step: TimeInterval) {
        self.times = times
        self.values = times.indices.map { values.indices.contains($0) ? values[$0] : nil }
        self.step = step > 0 ? step : times.count > 1 ? times[1].timeIntervalSince(times[0]) : 60
    }

    struct Point: Equatable { let date: Date; let value: Double }
    var points: [Point] { zip(times, values).compactMap { date, value in value.map { Point(date: date, value: $0) } } }

    /// "+1.2 GB in the last 7 days". It says since when, where it was not measured from the start.
    func grew(_ span: String) -> String? {
        let points = points
        guard points.count > 1, let first = points.first, let last = points.last, let from = times.first, let to = times.last else { return nil }
        let growth = last.value - first.value
        let late = first.date.timeIntervalSince(from) > to.timeIntervalSince(from) * 0.05
        let when = late ? "since \(clock(first.date))" : "in the \(span)"
        // Below a megabyte it is not worth a number.
        return abs(growth) < 1_048_576 ? "No change \(when)" : "\(growth > 0 ? "+" : "−")\(Format.bytes(abs(growth))) \(when)"
    }

    /// A time on it: with its day, where it spans several.
    func clock(_ date: Date) -> String {
        guard let from = times.first, let to = times.last, to.timeIntervalSince(from) > 95_000 else { return Format.time(date, seconds: false) }
        return Format.dayTime(date)
    }
}

/// The line of a volume. What is missing in it was not measured.
private struct VolumeChart: View {
    let name: String
    let history: VolumeHistory?
    let failure: String?
    let span: String
    @Binding var hours: Int
    let retry: () -> Void
    @Environment(\.isWide) private var wide

    private let height: CGFloat = 220

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            let layout = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            layout {
                Text(words).type(.body).monospacedDigit().foregroundStyle(.fgMuted).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Segmented("Time range", selection: $hours, options: VolumeUsagePage.ranges.map { ($0.value, $0.label) })
            }
            if let failure, history == nil {
                HStack(spacing: 16) {
                    Text(failure).type(.body).foregroundStyle(.danger).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Try Again", action: retry).buttonStyle(.pill(.secondary, .small))
                }
            } else if history == nil {
                Color.clear.frame(height: height)
            } else if let history, history.points.count > 1 {
                TimeChart("Usage over time", times: history.times, series: [.init(id: "used", name: name, values: history.values)], unit: .bytes, step: history.step, height: height)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .onPane()
    }

    private var words: String {
        guard let history else { return " " }
        return history.grew(span) ?? history.points.first.map { "Measured first at \(history.clock($0.date))" } ?? "Measured every few minutes while the server is online"
    }
}

/// The disk of its server: this volume's part of it, everything else, and what is free.
private struct DiskPane: View {
    let volume: String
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

    private var title: some View { Text("The disk of \(server)").type(.body, .medium).foregroundStyle(.fg).lineLimit(1) }
    private var left: some View { Text("\(Format.bytes(free)) free of \(Format.bytes(total))").type(.body).monospacedDigit().foregroundStyle(full?.ink ?? .fgMuted).lineLimit(1) }

    @ViewBuilder
    private func keys(_ rest: Double) -> some View {
        if used > 0 { key(.fg, "\(volume) \(Format.bytes(used))") }
        key(.fgSubtle.opacity(0.5), "\(used > 0 ? "Everything else" : "In use") \(Format.bytes(rest))")
    }

    private func key(_ ink: some ShapeStyle, _ words: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(ink).frame(width: 8, height: 8)
            Text(words).type(.caption).monospacedDigit().foregroundStyle(.fgMuted).lineLimit(1)
        }
    }
}
