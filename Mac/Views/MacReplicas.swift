import SwiftUI

/// A service's replicas on its Overview (OverviewTab.tsx's Replicas), only when there is
/// something to say: several replicas, or one that is not healthy. Each with its state, its
/// server when they are spread, CPU, memory, and restarts or uptime.
struct MacReplicas: View {
    let context: ServiceContext
    @State private var nodes: [SvcNode] = []

    private struct Row: Identifiable {
        let id: Int
        let replica: Replica
        let node: String?
    }

    private var rows: [Row] {
        let d = context.item.deployment
        return (context.item.replicas ?? []).enumerated().map { offset, replica in
            let index = Self.index(replica.name) ?? offset
            let nodeID = d?.replicaNodes.flatMap { index < $0.count ? $0[index] : nil } ?? d?.nodeId
            return Row(id: index, replica: replica, node: nodes.first { $0.id == nodeID }?.name)
        }
        .sorted { $0.id < $1.id }
    }

    static func shows(_ item: CanvasService) -> Bool {
        let replicas = item.replicas ?? []
        if item.config?.source?.type == "code", item.config?.deploy?.scale != nil { return false }
        return replicas.count >= 2 || replicas.contains { $0.state != "healthy" || $0.oomKilled == true }
    }

    var body: some View {
        let rows = rows
        let spread = Set(rows.compactMap(\.node)).count > 1
        VStack(alignment: .leading, spacing: 0) {
            MacOverviewHeading("Replicas")
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    line(row, spread: spread)
                }
            }
            .padding(.horizontal, -10)
        }
        .task { nodes = (try? await context.client.get("/nodes")) ?? [] }
    }

    private func line(_ row: Row, spread: Bool) -> some View {
        let r = row.replica
        let oom = r.oomKilled == true
        return HStack(spacing: 12) {
            Circle().fill(tone(r.state)).frame(width: 8, height: 8)
                .hoverTip(oom ? "Out of memory" : (r.state ?? ""))
            Text("Replica \(row.id + 1)").ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
                .frame(width: 96, alignment: .leading)
            if spread, let node = row.node {
                HStack(spacing: 6) {
                    DSIcon(.server, size: 14)
                    Text(node).lineLimit(1)
                }
                .frame(width: 112, alignment: .leading)
                .hoverTip("Runs on \(node)")
            }
            Group {
                if oom {
                    Text("Out of memory").foregroundStyle(DS.danger)
                } else {
                    Text([r.state == "healthy" && (r.detail ?? "").isEmpty ? nil : r.state, r.detail.flatMap { $0.isEmpty ? nil : $0 }]
                        .compactMap { $0 }.joined(separator: " · "))
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(r.cpuPercent.map { Self.percent($0) } ?? "—").monospacedDigit().lineLimit(1).fixedSize()
            Text(r.memoryBytes.map { DBFormat.bytes(Int64($0)) } ?? "—")
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 80, alignment: .trailing)
            Text(uptime(r))
                .lineLimit(1)
                .foregroundStyle(DS.fgSubtle)
                .frame(width: 96, alignment: .trailing)
        }
        .ds(DS.Text.body)
        .foregroundStyle(DS.fgMuted)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func tone(_ state: String?) -> Color {
        switch state {
        case "healthy": DS.success
        case "starting": DS.warning
        case "failed", "unresponsive": DS.danger
        default: DS.fgSubtle
        }
    }

    private func uptime(_ r: Replica) -> String {
        if let restarts = r.restarts, restarts > 0 { return restarts == 1 ? "1 restart" : "\(restarts) restarts" }
        guard let started = r.startedAt.flatMap(Self.date) else { return "" }
        let age = relativeTime(started)
        return age == "just now" ? "up now" : "up " + age.replacingOccurrences(of: " ago", with: "")
    }

    /// The replica's index in its container's name, srv-<slug>-<deployment>-<index>.
    static func index(_ name: String?) -> Int? {
        name.flatMap { $0.split(separator: "-").last.flatMap { Int($0) } }
    }

    static func percent(_ value: Double) -> String {
        // format.ts's percent: one decimal, "<0.1%" for a trace, "0.0%" for none.
        value > 0 && value < 0.1 ? "<0.1%" : String(format: "%.1f%%", value)
    }

    /// An RFC 3339 time, whatever the digits after the second.
    static func date(_ text: String) -> Date? {
        let trimmed = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: trimmed)
    }
}

/// A cron schedule as people say it (lib/cron.ts): a preset's name, else the expression itself.
enum MacCron {
    static func describe(_ expression: String) -> String {
        let presets = ["*/15 * * * *": "every 15 minutes", "0 * * * *": "hourly", "0 3 * * *": "daily at 03:00", "0 3 * * 1": "weekly"]
        let trimmed = expression.trimmingCharacters(in: .whitespaces)
        return presets[trimmed] ?? trimmed
    }
}
