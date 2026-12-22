import SwiftUI

/// A cron job's runs (CronRuns.tsx): when the next is due, then each run, newest first, with how
/// it ended and how long it took; a click folds out the end of what it printed.
struct MacCronRuns: View {
    let context: ServiceContext
    @State private var runs: [Run]?
    @State private var next: Date?
    @State private var shown = 10
    @State private var open: UUID?
    @State private var failure: String?

    struct Run: Decodable, Sendable, Identifiable {
        let id: UUID
        let trigger: String
        let triggeredByName: String?
        let status: String
        let exitCode: Int?
        let detail: String?
        let output: String?
        let startedAt: Date
        let finishedAt: Date?
    }

    private struct Answer: Decodable, Sendable {
        let runs: [Run]
        let nextRunAt: Date?
    }

    var body: some View {
        HomeSection("Runs", info: "The last 100 runs of the schedule, and of Run Now, newest first.") {
            VStack(alignment: .leading, spacing: 10) {
                if let next {
                    Text("Next \(next.formatted(.relative(presentation: .named))) · \(next.formatted(date: .omitted, time: .shortened))")
                        .font(.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                }
                if let runs {
                    if runs.isEmpty {
                        Text("No runs yet.").font(.subheadline).foregroundStyle(Theme.fgMuted)
                    } else {
                        CardList {
                            ForEach(runs.prefix(shown)) { run in row(run) }
                        }
                        if runs.count > shown {
                            Button("Show Older") { withAnimation(.snappy) { shown += 20 } }
                                .buttonStyle(.plain)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.fgMuted)
                        }
                    }
                } else if let failure {
                    Text(failure).font(.subheadline).foregroundStyle(Theme.danger)
                } else {
                    OldSkeletonRows(rows: 3)
                }
            }
        }
        .task(id: context.service.id) {
            while !Task.isCancelled {
                await load()
                // While a run is going, every three seconds; otherwise every thirty.
                try? await Task.sleep(for: .seconds(runs?.contains { $0.status == "running" } == true ? 3 : 30))
            }
        }
        // Run Now starts a deployment-less run: look again shortly after anything about the service changes.
        .onChange(of: context.item.deployment?.updatedAt) { Task { try? await Task.sleep(for: .seconds(1)); await load() } }
    }

    private func row(_ run: Run) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { open = open == run.id ? nil : run.id }
            } label: {
                HStack(spacing: 10) {
                    Circle().fill(tone(run.status)).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(run.trigger == "manual" ? "Run by \(run.triggeredByName ?? "someone")" : "Scheduled")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.fg)
                        Text(summary(run))
                            .font(.caption)
                            .foregroundStyle(run.status == "failed" ? Theme.danger : Theme.fgMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(relativeTime(run.startedAt)).font(.caption).foregroundStyle(Theme.fgMuted)
                        if let duration = duration(run) {
                            Text(duration).font(.caption.monospacedDigit()).foregroundStyle(Theme.fgSubtle)
                        }
                    }
                    Image(systemName: open == run.id ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.fgSubtle)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(run.startedAt.formatted(date: .abbreviated, time: .standard))
            if open == run.id {
                let text = (run.output ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                ScrollView {
                    Text(text.isEmpty ? "It printed nothing." : String(text.suffix(6000)))
                        .font(.caption.monospaced())
                        .foregroundStyle(text.isEmpty ? Theme.fgSubtle : Theme.fg)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 220)
                .background(Theme.bgSubtle, in: .rect(cornerRadius: Theme.control))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func tone(_ status: String) -> Color {
        switch status {
        case "succeeded": Theme.success
        case "failed": Theme.danger
        case "running": Theme.warning
        default: Theme.fgSubtle
        }
    }

    private func summary(_ run: Run) -> String {
        switch run.status {
        case "running": return "Running"
        case "skipped": return "Skipped: the previous run was still running"
        case "failed":
            if let detail = run.detail, !detail.isEmpty { return detail }
            return run.exitCode.map { "Exit \($0)" } ?? "Failed"
        default: return run.exitCode.map { "Exit \($0)" } ?? "Succeeded"
        }
    }

    private func duration(_ run: Run) -> String? {
        guard let end = run.finishedAt else { return nil }
        let seconds = end.timeIntervalSince(run.startedAt)
        if seconds < 1 { return "\(Int(seconds * 1000)) ms" }
        if seconds < 60 { return String(format: "%.1f s", seconds) }
        return "\(Int(seconds) / 60) min \(Int(seconds) % 60) s"
    }

    private func load() async {
        do {
            let answer: Answer = try await context.client.get("/services/\(context.service.id.uuidString)/cron-runs", query: context.query)
            runs = answer.runs
            next = answer.nextRunAt
            failure = nil
        } catch is CancellationError {
        } catch {
            if runs == nil { failure = error.localizedDescription }
        }
    }
}
