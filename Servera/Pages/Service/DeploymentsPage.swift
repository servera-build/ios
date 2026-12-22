import SwiftUI

/// Every deployment of the service, newest first: what was deployed, and when.
struct DeploymentsPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(LiveChanges.self) private var live: LiveChanges?
    @State private var list: [Deployment]?
    @State private var failure: String?
    @State private var today: JSONValue?
    @State private var people = DeployPeople()
    /// The ones before the newest thirty, a page at a time, once someone asks for them.
    @State private var older: [Deployment] = []
    @State private var hasOlder = true
    @State private var readsOlder = false
    @State private var olderFailure: String?

    /// How many are read at first and again every few seconds, and how many more come with each press.
    private static let first = 30, page = 100

    private var rows: [Deployment]? {
        guard let list else { return nil }
        let known = Set(list.map(\.id))
        return list + older.filter { !known.contains($0.id) }
    }

    var body: some View {
        ScrollViewReader { scroll in
            Page {
                Loaded(rows, failure: failure, rows: 5, retry: load) { list in
                    let lead = list.first { [.active, .crashed].contains($0.status) } ?? list.first
                    // The same image or commit again, by another person or in another way: that tells the rows apart.
                    // By who it was, not by their name, which may still be on its way.
                    let ways = Dictionary(grouping: list) { $0.title($0.triggeredBy?.uuidString) }.mapValues { Set($0.map { $0.who($0.triggeredBy?.uuidString) }).count }
                    let last = list.brokenNow
                    // Once its change was put back, a failure is past without another deployment.
                    let broken = last?.status == .skipped || item.condition.is == "down" || item.condition.lastFailed == true ? last?.id : nil
                    TimelineView(.periodic(from: .now, by: list.contains(where: \.inProgress) ? 1 : 30)) { time in
                        // Of several from one day long past only the clock tells which was which.
                        let days = Dictionary(grouping: list.filter { time.date.timeIntervalSince($0.createdAt) > 86400 }) { Format.ago($0.createdAt, now: time.date) }.mapValues(\.count)
                        Pane {
                            if list.isEmpty { empty }
                            ForEach(list) { d in
                                let person = people.name(d, session: session), title = d.title(person), ago = Format.ago(d.createdAt, now: time.date)
                                DeploymentRow(deployment: d, title: title, who: ways[d.title(d.triggeredBy?.uuidString), default: 1] > 1 ? d.who(person) : nil, broken: d.id == broken,
                                              at: days[ago, default: 0] > 1 ? Format.dayTime(d.createdAt) : ago, now: time.date) {
                                    route.open(deployment: d.id)
                                } menu: {
                                    DeploymentItems(project: project, item: item, deployment: d, newest: d.id == lead?.id, today: today) { started in
                                        begin(started)
                                        withAnimation(.panel) { scroll.scrollTo("top", anchor: .top) }
                                    }
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                            if let olderFailure {
                                Row("Older deployments", note: olderFailure, tone: .danger) { WorkButton("Try Again", .secondary, .small) { await loadOlder() } }
                            } else if hasOlder, list.count >= Self.first {
                                OlderRow(title: "Show Older") { Task { await loadOlder() } }.disabled(readsOlder)
                            }
                        }
                    }
                    .animation(.panel, value: list.map(\.id))
                }
                .id("top")
            }
        }
        .refreshable { await load() }
        .task(id: item.id) {
            list = nil
            (older, hasOlder, olderFailure) = ([], true, nil)
            while !Task.isCancelled {
                await load()
                await LiveChanges.wait(live, seconds: list?.contains(where: \.inProgress) == true ? 2 : 10, project: project.id)
            }
        }
        .task(id: item.pending) { today = try? await project.client.get("/services/\(item.id.uuidString)/config", query: project.query) }
    }

    @ViewBuilder
    private var empty: some View {
        if item.hasSource {
            EmptyRow("Not deployed yet") {
                if session.canDeploy {
                    WorkButton("Deploy", .primary, .small) { if let started = try await project.act(.latest, on: nil, of: item, route: route) { begin(started) } }
                }
            }
        } else {
            EmptyRow("Nothing to deploy yet") {
                if session.canDeploy {
                    Button("Choose Source") { route.open(service: item.id, at: .settings, section: "source") }.buttonStyle(.pill(.primary, .small))
                }
            }
        }
    }

    /// On the screen at once, before the list is read again.
    private func begin(_ started: Deployment) {
        guard let list, !list.contains(where: { $0.id == started.id }) else { return }
        var started = started
        // The same code again: its title does not turn from a commit into "Redeployed" a moment later.
        if started.changes == nil, ["redeploy", "rollback"].contains(started.trigger) { started.changes = DeploymentChanges(code: false, settings: [], variables: nil) }
        self.list = [started] + list
    }

    private func keep(_ more: [Deployment]) {
        let known = Set(older.map(\.id))
        older = (older + more.filter { !known.contains($0.id) }).sorted { $0.createdAt > $1.createdAt }
    }

    private func loadOlder() async {
        guard let last = rows?.last, !readsOlder else { return }
        readsOlder = true
        defer { readsOlder = false }
        let service = item.id
        do {
            let more: [Deployment] = try await project.client.get("/services/\(service.uuidString)/deployments",
                                                                  query: project.query.merging(["limit": String(Self.page), "before": last.id.uuidString]) { $1 })
            guard service == item.id else { return }
            olderFailure = nil
            hasOlder = more.count == Self.page
            keep(more)
            await people.load(for: more, project: project, session: session)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { olderFailure = error.localizedDescription }
    }

    private func load() async {
        do {
            let answer: [Deployment] = try await project.client.get("/services/\(item.id.uuidString)/deployments",
                                                                    query: project.query.merging(["limit": String(Self.first)]) { $1 })
            // What the newest push out of their page still has its place while older ones stand under it.
            if !older.isEmpty, let list { keep(list.filter { d in !answer.contains { $0.id == d.id } }) }
            if answer != list { list = answer }
            failure = nil
            await people.load(for: answer, project: project, session: session)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { if list == nil { failure = error.localizedDescription } }
    }
}

/// One deployment in one line: a dot where it is not simply past, what was deployed, and when. A second
/// line says why it failed, or who, where another row reads the same.
private struct DeploymentRow<Items: View>: View {
    let deployment: Deployment
    let title: String
    let who: String?
    /// It failed, and nothing has mended that yet.
    let broken: Bool
    let at: String
    let now: Date
    let open: () -> Void
    @ViewBuilder let menu: Items
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let d = deployment, problem = d.problem
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 16) {
                    mark
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).type(.body, .medium).foregroundStyle(.fg).lineLimit(size.isAccessibilitySize ? 5 : wide ? 1 : 2)
                        if !wide { when(failed: problem != nil).type(.caption) }
                        // Why it failed, what it waits for, or else who made it.
                        if let reason = d.reason {
                            Text(reason).type(.caption).foregroundStyle(broken ? .danger : .fgMuted).lineLimit(size.isAccessibilitySize ? 6 : 2)
                        } else if let waits = d.waitsFor {
                            Text(waits).type(.caption).monospacedDigit().foregroundStyle(.fgMuted).lineLimit(1)
                        } else if let who, wide || who != "Deployed" {
                            Text(who).type(.caption).foregroundStyle(.fgMuted).lineLimit(1)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if wide { when(failed: problem != nil).type(.body).lineLimit(1).fixedSize() }
                }
                .padding(.leading, 20)
                .padding(.trailing, 12)
                .padding(.vertical, 10)
                .frame(minHeight: Size.row)
                .contentShape(.rect)
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(RowPressStyle())
            .help(wide ? Format.dateTime(d.createdAt) : "")
            RowMenu("More for \(title)") { menu }.padding(.trailing, 20)
        }
        .contextMenu { menu }
        .accessibilityIdentifier("deployment")
    }

    /// The place of the dot stays where there is none, so that the titles stand in one line.
    @ViewBuilder
    private var mark: some View {
        if deployment.status == .active { Dot(.success) }
        else if deployment.inProgress { Dot(.warning, busy: true) }
        else if broken { Dot(.danger, label: "Failed") }
        else { Color.clear.frame(width: 8, height: 8) }
    }

    /// "Live · 48 min ago", "Building · 0:42": when, after its word where the word says something.
    private func when(failed: Bool) -> Text {
        let d = deployment, word = d.word
        if word.busy { return Text("\(word.label) · \(Format.stopwatch(now.timeIntervalSince(d.runningSince)))").monospacedDigit().foregroundStyle(.warning) }
        let ago = Text(at).monospacedDigit().foregroundStyle(.fgMuted)
        if d.status == .active { return Text("\(Text(word.label).foregroundStyle(.fg))\(Text(" · ").foregroundStyle(.fgMuted))\(ago)") }
        if !failed, [.cancelled, .skipped].contains(d.status) || d.wasStopped { return Text("\(Text("\(word.label) · ").foregroundStyle(.fgMuted))\(ago)") }
        return ago
    }
}
