import SwiftUI

/// A cron job's runs (ADR 0055): when the next one is due, and how the last ones went. A run folds out
/// what it printed, and goes on printing there while it runs.
struct CronRuns: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Session.self) private var session
    @Environment(LiveChanges.self) private var live: LiveChanges?
    @State private var answer: Answer?
    @State private var older: [Run]?
    @State private var failure: String?
    @State private var open: Set<UUID> = []
    @State private var known: Set<UUID>?

    /// How many the page shows by itself.
    private static let first = 5

    struct Run: Decodable, Sendable, Identifiable, Equatable {
        let id: UUID
        let trigger: String
        let triggeredBy: UUID?
        let triggeredByName: String?
        let status: String
        let detail: String?
        let output: String?
        let exitCode: Int?
        let deploymentId: UUID?
        let startedAt: Date
        let finishedAt: Date?
    }

    private struct Answer: Decodable, Sendable {
        let runs: [Run]
        let nextRunAt: Date?
    }

    private var path: String { "/services/\(item.id.uuidString)/cron-runs" }

    var body: some View {
        VStack(spacing: 0) {
            if let answer {
                let ids = Set(answer.runs.map(\.id))
                let runs = older.map { answer.runs + $0.filter { !ids.contains($0.id) } } ?? Array(answer.runs.prefix(Self.first))
                // The schedule goes on without the service, but nothing runs then, and no request is sent from a preview.
                let next = item.condition.serves && !item.onlyByHand(preview: project.environment?.preview != nil) ? answer.nextRunAt : nil
                if next != nil || !runs.isEmpty {
                    Ticking(every: runs.contains { $0.status == "running" } ? 1 : 10) { now in
                        Pane {
                            if let next {
                                Row(runs.isEmpty ? "First run" : "Next run", lead: NoDot(), value: next.timeIntervalSince(now) > 30 ? Format.ago(next, now: now) : "any moment") { Color.clear.frame(width: 12, height: 1) }
                            }
                            ForEach(runs) { run in
                                RunRow(project: project, run: run, now: now, request: item.sendsRequest, open: open.contains(run.id)) {
                                    withAnimation(.surface) { open.formSymmetricDifference([run.id]) }
                                }
                            }
                            if answer.runs.count > Self.first, older == nil { OlderRow(title: "Show Older") { Task { await more() } } }
                        }
                    }
                }
            } else if let failure {
                Pane { EmptyRow(failure) { WorkButton("Try Again", .secondary, .small) { await load() } } }
            } else {
                SkeletonRows(3)
            }
        }
        .task(id: Asked(item: item.id, times: project.runsAsked)) {
            // One that was just started or stopped is recorded a moment later. It is followed from there: a
            // pause that began before it would let it run on here after its end.
            for pause in project.runsAsked > 0 ? [0.2, 0.8] : [] {
                await load()
                try? await Task.sleep(for: .seconds(pause))
            }
            while !Task.isCancelled {
                await load()
                await LiveChanges.wait(live, seconds: pause, project: project.id, busy: true)
            }
        }
    }

    private struct Asked: Equatable { let item: UUID, times: Int }

    private var runs: Bool { answer?.runs.contains { $0.status == "running" } == true }

    /// Soon while one runs, and right after the next one is due.
    private var pause: Double {
        guard let answer else { return 5 }
        if runs { return 2 }
        return min(30, max(1.5, (answer.nextRunAt?.timeIntervalSinceNow ?? 30) + 1.5))
    }

    private func load() async {
        do {
            let new: Answer = try await project.client.get(path, query: project.query.merging(["limit": String(Self.first + 1)]) { $1 })
            // One this person started while they look is open at once.
            let fresh = known.map { known in new.runs.filter { !known.contains($0.id) && $0.trigger == "manual" && $0.triggeredBy == session.user?.id }.map(\.id) } ?? []
            withAnimation(known == nil ? nil : .surface) {
                answer = new
                open.formUnion(fresh)
            }
            project.saw(runs: new.runs.contains { $0.status == "running" }, of: item)
            known = (known ?? []).union(new.runs.map(\.id))
            failure = nil
            // A job of every minute leaves a gap between the two after a while, and one that ended would
            // run on among the older ones.
            let now = Set(new.runs.map(\.id))
            if let older, !older.contains(where: { now.contains($0.id) }) || older.contains(where: { $0.status == "running" && !now.contains($0.id) }) { await more() }
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    private func more() async {
        guard let all: Answer = try? await project.client.get(path, query: project.query) else { return }
        withAnimation(.surface) { older = all.runs }
    }
}

/// The place of a dot in a row that has none, so the words stand in one line.
private struct NoDot: View {
    var body: some View { Color.clear.frame(width: 8, height: 8) }
}

/// Shows the rest of a list whose words stand behind a dot's place.
struct OlderRow: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                NoDot()
                Text(title).type(.body, .medium).foregroundStyle(.fgMuted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: Size.row)
            .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
    }
}

/// A row that folds something out under itself.
private struct RunFold<Title: View, Value: View>: View {
    let tone: Tone?
    var busy = false
    var note: String?
    let open: Bool
    let press: () -> Void
    @ViewBuilder var title: Title
    @ViewBuilder var value: Value
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let under = size.isAccessibilitySize
        Button(action: press) {
            HStack(spacing: 16) {
                if let tone { Dot(tone, busy: busy) } else { NoDot() }
                VStack(alignment: .leading, spacing: 2) {
                    title.type(.body, .medium).foregroundStyle(.fg)
                    if under { value.type(.body).monospacedDigit().foregroundStyle(.fgMuted) }
                    if let note {
                        Text(note).type(.caption).foregroundStyle(tone == .danger ? .danger : .fgMuted).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if !under { value.type(.body).monospacedDigit().foregroundStyle(.fgMuted).lineLimit(1).fixedSize() }
                Icon(.chevronDown, size: 16).foregroundStyle(.fgSubtle).rotationEffect(.degrees(open ? 180 : 0)).padding(.trailing, -4)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: Size.row)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(RowPressStyle())
        .accessibilityValue(open ? "Open" : "Closed")
    }
}

private struct RunRow: View {
    let project: ProjectModel
    let run: CronRuns.Run
    let now: Date
    /// What it printed is an answer; the log of its deployment has the rest.
    let request: Bool
    let open: Bool
    let press: () -> Void
    @Environment(\.isWide) private var wide
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session

    var body: some View {
        let words = words, running = run.status == "running", failed = run.status == "failed"
        if run.status == "skipped" {
            Row(words.title, lead: NoDot(), note: words.note, value: Format.ago(run.startedAt, now: now)) { Color.clear.frame(width: 12, height: 1) }
        } else {
            VStack(spacing: 0) {
                RunFold(tone: running ? .warning : failed ? .danger : nil, busy: running, note: words.note, open: open, press: press) {
                    Text(words.title)
                } value: {
                    if running { Text(Format.stopwatch(now.timeIntervalSince(run.startedAt))).foregroundStyle(.warning) } else { Text(Format.ago(run.startedAt, now: now)) }
                }
                if open { printed.transition(.opacity) }
            }
        }
    }

    private var printed: some View {
        let (text, cut) = run.printed
        let facts = [run.trigger == "manual" ? "Run by \(run.triggeredBy != nil && run.triggeredBy == session.user?.id ? "you" : run.triggeredByName.flatMap { $0.isEmpty ? nil : $0 } ?? "hand")" : nil, run.exitCode.flatMap { $0 == 0 ? nil : "Exit code \($0)" }, Format.dateTime(run.startedAt)]
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(facts.compactMap { $0 }.joined(separator: " · ")).type(.caption).foregroundStyle(.fgMuted)
                Spacer(minLength: 0)
                if cut, let deployment = run.deploymentId { Button(request ? "View Log" : "Show All") { route.open(deployment: deployment) }.buttonStyle(.pill(.ghost, .small)) }
                if !text.isEmpty { CopyButton(text, label: "Copy Output") }
            }
            .frame(minHeight: 32)
            if text.isEmpty {
                Text(run.status == "running" ? "Nothing printed yet" : "It printed nothing").type(.body).foregroundStyle(.fgMuted)
            } else {
                Printed { CodeText(text, .output).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
        .padding(.leading, wide ? 44 : 20)
        .padding(.trailing, 12)
        .padding(.bottom, 16)
    }

    private var words: (title: String, note: String?) { run.words }
}

extension CronRuns.Run {
    /// What it printed; `cut` when only the end of it was kept: from a line's beginning, or from within a long one.
    var printed: (text: String, cut: Bool) {
        let kept = (output ?? "").replacing(#/\u{1b}\[[0-9;?]*[A-Za-z]/#, with: "")
        return kept.hasPrefix("…\n") ? (String(kept.dropFirst(2)), true) : (kept, kept.hasPrefix("…"))
    }

    /// How it went, and when it failed or did not start, why.
    var words: (title: String, note: String?) {
        let took = Format.duration((finishedAt ?? startedAt).timeIntervalSince(startedAt))
        switch status {
        case "running": return ("Running", nil)
        case "skipped": return ("Skipped", "The one before it was still running")
        case "stopped": return ("Stopped after \(took)", nil)
        case "failed":
            // Without an exit code it never ran to an end, and what the server knows says more than a time.
            guard let code = exitCode else { return ("Failed", detail.flatMap { $0.isEmpty ? nil : $0.capitalizedFirst }) }
            return ("Failed after \(took)", code == 137 ? "It was killed, usually for lack of memory" : ownWords(detail) ?? "Exit code \(code)")
        default: return ("Finished in \(took)", nil)
        }
    }
}

/// What a program printed about its own end, when the server found it in its output.
private func ownWords(_ detail: String?) -> String? {
    guard let detail, let range = detail.range(of: " it last printed: ") else { return nil }
    return String(detail[range.upperBound...])
}

/// Printed lines in a row: as high as they are up to a third of a page, then they move, at their end first.
private struct Printed<Lines: View>: View {
    @ViewBuilder var lines: Lines
    @State private var height: CGFloat = 20

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { lines }
                .type(.caption, mono: true).lineSpacing(4).foregroundStyle(.fg)
                .textSelection(.enabled)
                .padding(.trailing, 8)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, 320))
    }
}

/// What a serverless function was asked lately, and how it went (ADR 0067). Pressing one folds out what
/// it printed meanwhile.
struct FunctionRequests: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @State private var activity: FnActivity?
    /// A row stays where it is while the next answers come in.
    @State private var order: [String] = []
    @State private var failure: String?
    @State private var all = false

    private static let first = 5

    /// One thing it was asked, as it went the last time: each place once per outcome.
    private struct Asked: Identifiable {
        let id: String
        let call: FnInvocation
    }

    var body: some View {
        VStack(spacing: 0) {
            if let activity {
                if activity.serverless {
                    let rows = rows(activity)
                    let shown = all ? rows : rows.enumerated().filter { $0.offset < Self.first || $0.element.call.broke }.map(\.element)
                    let hidden = rows.count - shown.count
                    TimelineView(.periodic(from: .now, by: 10)) { time in
                        Pane {
                            if let error = activity.lastError, !error.isEmpty {
                                Row("Its last start failed", lead: Dot(.danger), note: ownWords(error) ?? error.capitalizedFirst, tone: .danger) {
                                    route.open(service: item.id, at: .logs)
                                }
                            }
                            ForEach(shown) { row in RequestRow(project: project, item: item, request: row.call, now: time.date) }
                            if hidden > 0 { OlderRow(title: "Show \(hidden) More") { withAnimation(.surface) { all = true } } }
                            if rows.isEmpty {
                                EmptyRow("No recent requests") {
                                    if session.canDeploy, item.config?.source?.mode != "worker" {
                                        Button("Test") {
                                            FnDesk.of(item.id, project.environmentID).testing = true
                                            route.open(service: item.id, at: .code)
                                        }
                                        .buttonStyle(.pill(.secondary, .small))
                                    }
                                }
                            }
                        }
                    }
                }
            } else if let failure {
                Pane { EmptyRow(failure) { WorkButton("Try Again", .secondary, .small) { await load() } } }
            } else {
                SkeletonRows(3)
            }
        }
        .task(id: item.id) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func load() async {
        do {
            let new: FnActivity = try await project.client.get("/services/\(item.id.uuidString)/function-activity", query: project.query)
            var seen = Set(order)
            withAnimation(activity == nil ? nil : .surface) {
                order = (new.recent ?? []).map(\.key).filter { seen.insert($0).inserted } + order
                activity = new
            }
            failure = nil
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    private func rows(_ activity: FnActivity) -> [Asked] {
        var seen: Set<String> = []
        let place = Dictionary(order.enumerated().map { ($1, $0) }) { a, _ in a }
        return (activity.recent ?? []).filter { seen.insert($0.key).inserted }.map { Asked(id: $0.key, call: $0) }
            .sorted { (place[$0.id] ?? 0) < (place[$1.id] ?? 0) }
    }
}

private extension FnInvocation {
    /// Its path without the query.
    var place: String { path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? path }
    /// It broke, or gave no answer: trouble of the function's own. An answer of 400 to 499 is the caller's.
    var broke: Bool { status == 0 || status >= 500 }
    var key: String { "\(method) \(place) \(status > 0 && status < 400 ? "ok" : String(status))" }
}

private struct RequestRow: View {
    let project: ProjectModel
    let item: CanvasService
    let request: FnInvocation
    let now: Date
    /// What is folded out is the one that was pressed, also when the next has been answered.
    @State private var open: FnInvocation?
    @State private var lines: [Line]?
    @State private var failed = false
    @Environment(\.isWide) private var wide

    private struct Line: Decodable, Sendable, Identifiable {
        let id: String
        let message: String
        let level: String?
        let replica: String
    }

    private struct Page: Decodable, Sendable { let entries: [Line]? }

    var body: some View {
        let r = request, broke = r.broke
        VStack(spacing: 0) {
            RunFold(tone: broke ? .danger : nil, note: broke ? (r.status > 0 ? "Answered \(r.status)" : "No answer after \(Format.duration(Double(r.durationMs) / 1000))") : nil, open: open != nil) {
                lines = nil
                withAnimation(.surface) { open = open == nil ? r : nil }
            } title: {
                Text("\(Text(r.method).foregroundStyle(.fgMuted).fontWeight(.regular)) \(open?.path ?? r.place)").lineLimit(open == nil ? 1 : nil).truncationMode(.middle)
            } value: {
                HStack(spacing: 0) {
                    if !broke, wide || r.status >= 400 {
                        Text((r.cold == true ? "cold start, " : "") + (r.status < 400 ? Format.latency(Double(r.durationMs)) : String(r.status)))
                    }
                    Text(Format.ago(r.date, now: now)).frame(minWidth: wide ? 88 : nil, alignment: .trailing).padding(.leading, wide ? 0 : 12)
                }
            }
            if let open { printed(open).transition(.opacity) }
        }
    }

    private func printed(_ r: FnInvocation) -> some View {
        let took = Format.latency(Double(r.durationMs))
        let facts = [r.status >= 400 ? took : r.status > 0 ? "\(r.status) in \(took)" : nil, r.cold == true ? "cold start" : nil, Format.dateTime(r.date)]
        return VStack(alignment: .leading, spacing: 8) {
            Text(facts.compactMap { $0 }.joined(separator: " · ")).type(.caption).foregroundStyle(.fgMuted)
            if let lines, !lines.isEmpty {
                Printed {
                    ForEach(lines) { line in
                        CodeText(line.message.replacing(#/\u{1b}\[[0-9;?]*[A-Za-z]/#, with: ""), .output)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 12)
                            .overlay(alignment: .leading) { if line.level == "error" { Rectangle().fill(.danger).frame(width: 3) } }
                    }
                }
                .padding(.leading, -12)
            } else {
                Text(failed ? "Its log could not be read" : lines == nil ? " " : "It printed nothing").type(.body).foregroundStyle(.fgMuted)
            }
        }
        .padding(.leading, wide ? 44 : 20)
        .padding(.trailing, 20)
        .padding(.top, 2)
        .padding(.bottom, 20)
        .task(id: r) {
            // A line reaches the store a moment after it was printed.
            repeat {
                let from = r.date.addingTimeInterval(-Double(r.durationMs + 20) / 1000), until = r.date.addingTimeInterval(0.5)
                do {
                    let page: Page = try await project.client.get("/projects/\(project.id.uuidString)/logs", query: project.query.merging([
                        "from": from.ISO8601Format(.iso8601.time(includingFractionalSeconds: true)), "until": until.ISO8601Format(.iso8601.time(includingFractionalSeconds: true)),
                        "services": item.id.uuidString, "limit": "200",
                    ]) { $1 })
                    withAnimation(.surface) { lines = (page.entries ?? []).filter { $0.replica.hasSuffix("-\(r.instance)") } }
                    failed = false
                } catch { failed = !Task.isCancelled && lines == nil }
                try? await Task.sleep(for: .seconds(1))
            } while !Task.isCancelled && Date.now.timeIntervalSince(r.date) < 10
        }
    }
}
