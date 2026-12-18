import SwiftUI

/// What every block of a dashboard shares: where it reads from, the range, whether it refreshes on
/// its own, the colour slot of each service, and the way to Logs.
struct ProjBlockContext {
    let context: ProjectContext
    let range: String
    let live: Bool
    /// A stable colour slot per service (and per volume, by its service), by project order.
    let slots: [String: Int]
    let openLogs: (String) -> Void

    func slot(_ id: String) -> Int { slots[id.lowercased()] ?? 0 }
    var rangeLabel: String { ProjObs.ranges.first { $0.0 == range }?.1 ?? range }

    /// Loads now, then every 15 seconds while Live is on.
    @MainActor
    func poll(_ load: () async -> Void) async {
        while !Task.isCancelled {
            await load()
            guard live else { return }
            try? await Task.sleep(for: .seconds(15))
        }
    }
}

/// The body of a block: its chart, table or figures (blocks.tsx).
struct ProjBlockBody: View {
    let block: ProjBlock
    let ctx: ProjBlockContext
    var height: CGFloat = 200

    var body: some View {
        switch block.kind {
        case "usage": ProjUsageBlock(ctx: ctx)
        case "logs": ProjLogsBlock(block: block, ctx: ctx)
        case "http_logs": ProjHTTPLogsBlock(block: block, ctx: ctx)
        default: ProjChartBlock(metric: block.kind, services: block.services, ctx: ctx, height: height)
        }
    }
}

/// The one container a block's content sits in, as a list's.
struct ProjBlockBox<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface2.opacity(0.5), in: .rect(cornerRadius: Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, lineWidth: 1))
    }
}

struct ProjChartBlock: View {
    let metric: String
    let services: [UUID]
    let ctx: ProjBlockContext
    let height: CGFloat
    @State private var result: Loadable<ProjSeriesResult> = .loading

    var body: some View {
        ProjBlockBox {
            switch result {
            case .loading:
                SkeletonBlock(radius: Theme.control).frame(height: height)
            case .failed:
                Text("Could not load this chart.").font(.ui.subheadline).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, minHeight: 120)
            case .loaded(let r):
                VStack(alignment: .leading, spacing: 8) {
                    ProjTimeChart(times: r.times ?? [],
                                  series: r.series.map { .init(id: $0.id, name: $0.name, slot: ctx.slot($0.id), values: $0.values) },
                                  format: ProjObs.format(metric), height: height, integer: metric == "requests")
                    if let warning = r.warnings.first { Text(warning).font(.ui.caption2).foregroundStyle(Theme.warning) }
                }
            }
        }
        .task(id: "\(metric)|\(ctx.range)|\(ctx.live)|\(services)") { await ctx.poll(load) }
    }

    private func load() async {
        var query = ctx.context.query
        query["metric"] = metric
        query["since"] = ctx.range
        if !services.isEmpty { query["services"] = services.map { $0.uuidString.lowercased() }.joined(separator: ",") }
        do {
            result = .loaded(try await ctx.context.client.get("/projects/\(ctx.context.project.id.uuidString)/observability", query: query))
        } catch {
            if result.value == nil { result = .failed(error.localizedDescription) }
        }
    }
}

/// What the environment uses now, and what moved in the range: six figures.
struct ProjUsageBlock: View {
    let ctx: ProjBlockContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var usage: ProjUsage?

    var body: some View {
        let range = ctx.rangeLabel.replacingOccurrences(of: "Last ", with: "last ")
        let tiles: [(String, String, String?)]? = usage.map { u in
            [("CPU in use", ProjObs.format("cpu")(u.cpu), nil), ("Memory in use", ProjObs.bytes(u.memoryBytes), nil),
             ("Volumes", ProjObs.bytes(u.diskBytes), nil), ("Network egress", ProjObs.bytes(u.egressBytes), range),
             ("HTTP requests", ProjObs.format("requests")(u.requests), range),
             ("5xx rate", u.requests > 0 ? ProjObs.format("errors")(u.errors) : "–", range)]
        }
        let columns = sizeClass == .regular ? 3 : 2
        VStack(alignment: .leading, spacing: 10) {
            ProjBlockBox(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(0..<(6 / columns), id: \.self) { row in
                        if row > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                        HStack(spacing: 0) {
                            ForEach(0..<columns, id: \.self) { col in
                                if col > 0 { Rectangle().fill(Theme.border).frame(width: 1) }
                                tile(tiles?[row * columns + col])
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let u = usage {
                Text("\(u.running) of \(u.services) services running").font(.ui.caption).foregroundStyle(Theme.fgMuted).padding(.leading, 2)
            }
        }
        .task(id: "\(ctx.range)|\(ctx.live)") { await ctx.poll(load) }
    }

    private func tile(_ t: (String, String, String?)?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let t {
                Text(t.0).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                Text(t.1).font(.ui.title2.weight(.semibold)).foregroundStyle(Theme.fg).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                if let note = t.2 { Text(note).font(.ui.caption2).foregroundStyle(Theme.fgSubtle) }
            } else {
                SkeletonBlock().frame(width: 70, height: 10)
                SkeletonBlock().frame(width: 90, height: 22)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func load() async {
        var query = ctx.context.query
        query["since"] = ctx.range
        if let u: ProjUsage = try? await ctx.context.client.get("/projects/\(ctx.context.project.id.uuidString)/observability/usage", query: query) {
            usage = u
        }
    }
}

/// The services' recent lines from the log store, newest first, with the way to Logs.
struct ProjLogsBlock: View {
    let block: ProjBlock
    let ctx: ProjBlockContext
    @State private var entries: Loadable<[ProjLogRecord]> = .loading

    private var query: String { [block.errorsOnly ? "@level:error" : "", block.query].filter { !$0.isEmpty }.joined(separator: " ") }

    var body: some View {
        VStack(spacing: 10) {
            ProjBlockBox(padding: 0) {
                switch entries {
                case .loading:
                    SkeletonBlock(radius: Theme.card).frame(height: 200)
                case .failed:
                    Text("Could not read the logs.").font(.ui.subheadline).foregroundStyle(Theme.danger).frame(maxWidth: .infinity, minHeight: 120)
                case .loaded(let list):
                    if list.isEmpty {
                        Text("Nothing here in this range").font(.ui.subheadline).foregroundStyle(Theme.fgSubtle).frame(maxWidth: .infinity, minHeight: 120)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(list.enumerated()), id: \.element.id) { i, e in
                                    if i > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                                    row(e)
                                }
                            }
                        }
                        .frame(maxHeight: 300)
                    }
                }
            }
            Button { ctx.openLogs(query) } label: {
                Label("Open in Logs", systemImage: "arrow.up.right").font(.ui.subheadline.weight(.medium))
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .task(id: "\(query)|\(ctx.range)|\(ctx.live)|\(block.services)") { await ctx.poll(load) }
    }

    private func row(_ e: ProjLogRecord) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Capsule().fill(ProjLogFormat.color(e.level)).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(Clock.time(e.ts)).foregroundStyle(Theme.fgSubtle).monospacedDigit()
                    Text(e.service).font(.ui.caption2).foregroundStyle(Theme.fgMuted).lineLimit(1)
                    Spacer(minLength: 0)
                }
                Text("\(LogLines.plain(e.message))\(e.fields.map { "  \($0.0)=\($0.1)" }.joined())")
                    .foregroundStyle(Theme.fg)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.ui.caption2.monospaced())
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(e.level == "error" ? Theme.danger.opacity(0.08) : .clear)
    }

    private func load() async {
        var q = ctx.context.query
        if !query.isEmpty { q["q"] = query }
        q["from"] = ctx.range
        q["limit"] = "150"
        if !block.services.isEmpty { q["services"] = block.services.map { $0.uuidString.lowercased() }.joined(separator: ",") }
        do {
            let page: ProjLogPage = try await ctx.context.client.get("/projects/\(ctx.context.project.id.uuidString)/logs", query: q)
            entries = .loaded(page.entries.reversed())
        } catch {
            if entries.value == nil { entries = .failed(error.localizedDescription) }
        }
    }
}

/// Recent requests through the edge, filtered by status.
struct ProjHTTPLogsBlock: View {
    let block: ProjBlock
    let ctx: ProjBlockContext
    @State private var entries: Loadable<[ProjHTTPLog]> = .loading

    var body: some View {
        ProjBlockBox(padding: 0) {
            switch entries {
            case .loading:
                SkeletonBlock(radius: Theme.card).frame(height: 200)
            case .failed:
                Text("Could not read the HTTP logs.").font(.ui.subheadline).foregroundStyle(Theme.danger).frame(maxWidth: .infinity, minHeight: 120)
            case .loaded(let list):
                if list.isEmpty {
                    Text("Nothing here in this range").font(.ui.subheadline).foregroundStyle(Theme.fgSubtle).frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.offset) { i, e in
                                if i > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                                row(e)
                            }
                        }
                    }
                    .frame(maxHeight: 300)
                }
            }
        }
        .task(id: "\(block.status)|\(ctx.range)|\(ctx.live)|\(block.services)") { await ctx.poll(load) }
    }

    private func row(_ e: ProjHTTPLog) -> some View {
        HStack(spacing: 8) {
            Text(Clock.time(e.ts)).foregroundStyle(Theme.fgSubtle).monospacedDigit()
            Text("\(e.status)").fontWeight(.semibold).monospacedDigit()
                .foregroundStyle(e.status >= 500 ? Theme.danger : e.status >= 400 ? Theme.warning : Theme.success)
            Text(e.method).foregroundStyle(Theme.fgMuted)
            Text(e.path).foregroundStyle(Theme.fg).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(ProjObs.format("latency")(e.durationMs)).foregroundStyle(Theme.fgSubtle).monospacedDigit()
            Text(e.service).font(.ui.caption2).foregroundStyle(Theme.fgMuted).lineLimit(1).frame(maxWidth: 70, alignment: .trailing)
        }
        .font(.ui.caption2.monospaced())
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        var q = ctx.context.query
        q["since"] = ctx.range
        q["limit"] = "150"
        if !block.status.isEmpty { q["status"] = block.status }
        if !block.services.isEmpty { q["services"] = block.services.map { $0.uuidString.lowercased() }.joined(separator: ",") }
        struct Answer: Decodable, Sendable { let entries: [ProjHTTPLog] }
        do {
            let answer: Answer = try await ctx.context.client.get("/projects/\(ctx.context.project.id.uuidString)/observability/http-logs", query: q)
            entries = .loaded(answer.entries)
        } catch {
            if entries.value == nil { entries = .failed(error.localizedDescription) }
        }
    }
}
