import SwiftUI

/// A cron job's runs (ADR 0055), newest first, with when the next is due. A run opens on the end of
/// what it printed.
struct CronRuns: View {
    let project: ProjectModel
    let item: CanvasService
    @State private var runs: [Run]?
    @State private var next: Date?
    @State private var shown = 5
    @State private var open: UUID?

    struct Run: Decodable, Sendable, Identifiable {
        let id: UUID
        let trigger: String
        let triggeredByName: String?
        let status: String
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
        Group {
            if let runs {
                Pane("Runs") {
                    if runs.isEmpty { EmptyRow("No runs yet") }
                    ForEach(runs.prefix(shown)) { run in row(run) }
                    if runs.count > shown { ActionRow("Show Older") { withAnimation(.surface) { shown += 20 } } }
                } action: {
                    if let next { Text("Next \(Format.ago(next))").type(.caption).foregroundStyle(.fgMuted) }
                }
            }
        }
        .task(id: item.id) {
            while !Task.isCancelled {
                if let answer: Answer = try? await project.client.get("/services/\(item.id.uuidString)/cron-runs", query: project.query) {
                    runs = answer.runs
                    next = answer.nextRunAt
                }
                // Close while one runs; otherwise a scheduled run shows up within half a minute.
                try? await Task.sleep(for: .seconds(runs?.contains { $0.status == "running" } == true ? 3 : 30))
            }
        }
    }

    private func row(_ run: Run) -> some View {
        let output = (run.output ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let opened = open == run.id
        return VStack(spacing: 0) {
            Row(outcome(run), note: run.trigger == "manual" ? "By \(run.triggeredByName ?? "hand")" : nil, tone: nil, value: when(run), chevron: false,
                action: output.isEmpty ? nil : { withAnimation(.surface) { open = opened ? nil : run.id } }) {
                Dot(tone(run), busy: run.status == "running")
            }
            if opened { CodeBlock(String(output.suffix(6000))).padding(.horizontal, 12).padding(.bottom, 12) }
        }
    }

    private func tone(_ run: Run) -> Tone {
        switch run.status {
        case "succeeded": .success
        case "failed": .danger
        case "running": .warning
        default: .neutral
        }
    }

    private func outcome(_ run: Run) -> String {
        switch run.status {
        case "running": "Running"
        case "skipped": "Skipped, the run before was still going"
        case "succeeded": "Done"
        default: run.detail.flatMap { $0.isEmpty ? nil : $0 } ?? "Failed"
        }
    }

    private func when(_ run: Run) -> String {
        let took = run.finishedAt.map { Format.duration($0.timeIntervalSince(run.startedAt)) }
        return [run.status == "skipped" ? nil : took, Format.ago(run.startedAt)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A serverless function's last requests, and why its last start failed.
struct FunctionRequests: View {
    let project: ProjectModel
    let item: CanvasService
    @State private var activity: FnActivity?

    var body: some View {
        Group {
            if let activity, activity.serverless {
                let recent = Array((activity.recent ?? []).prefix(12))
                Pane("Requests") {
                    if let error = activity.lastError, !error.isEmpty { Row("Its last start failed", note: error, tone: .danger) }
                    if recent.isEmpty { EmptyRow("No requests yet") }
                    ForEach(recent, id: \.self) { request in
                        HStack(spacing: 12) {
                            Text(request.status == 0 ? "—" : String(request.status)).type(.body, .medium).monospacedDigit()
                                .foregroundStyle(request.status == 0 || request.status >= 500 ? .danger : request.status >= 400 ? .warning : .fgMuted)
                                .frame(width: 36, alignment: .leading)
                            Text("\(request.method) \(request.path)").type(.caption, mono: true).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text((request.cold == true ? "cold · " : "") + Format.latency(Double(request.durationMs)))
                                .type(.caption).monospacedDigit().foregroundStyle(.fgMuted)
                        }
                        .padding(.horizontal, 20)
                        .frame(minHeight: 40)
                    }
                } action: {
                    Text(summary(activity)).type(.caption).monospacedDigit().foregroundStyle(activity.errors > 0 ? .danger : .fgMuted)
                }
            }
        }
        .task(id: item.id) {
            while !Task.isCancelled {
                activity = (try? await project.client.get("/services/\(item.id.uuidString)/function-activity", query: project.query)) ?? activity
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func summary(_ activity: FnActivity) -> String {
        activity.errors > 0 ? "\(Format.count(activity.errors)) of \(Format.count(activity.requests)) failed" : Format.plural(activity.requests, "request")
    }
}
