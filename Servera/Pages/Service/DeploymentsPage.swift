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
    /// How many are read: the newest thirty, until someone asks for older ones.
    @State private var reads = 30

    var body: some View {
        ScrollViewReader { scroll in
            Page {
                Loaded(list, failure: failure, rows: 5, retry: load) { list in
                    let lead = list.first { [.active, .crashed].contains($0.status) } ?? list.first
                    // The same image or commit again, by another person or in another way: that tells the rows apart.
                    let ways = Dictionary(grouping: list) { $0.title(people.name($0, session: session)) }.mapValues { Set($0.map { $0.who(people.name($0, session: session)) }).count }
                    TimelineView(.periodic(from: .now, by: list.contains(where: \.inProgress) ? 1 : 30)) { time in
                        Pane {
                            if list.isEmpty { empty }
                            ForEach(list) { d in
                                let person = people.name(d, session: session), title = d.title(person)
                                DeploymentRow(deployment: d, title: title, who: ways[title, default: 1] > 1 ? d.who(person) : nil, now: time.date) {
                                    route.open(deployment: d.id)
                                } menu: {
                                    DeploymentItems(project: project, item: item, deployment: d, newest: d.id == lead?.id, today: today) { started in
                                        begin(started)
                                        withAnimation(.panel) { scroll.scrollTo("top", anchor: .top) }
                                    }
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                            if list.count == reads, reads < 100 {
                                ActionRow("Show Older") {
                                    reads = 100
                                    Task { await load() }
                                }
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
        if let list, !list.contains(where: { $0.id == started.id }) { self.list = [started] + list }
    }

    private func load() async {
        do {
            let answer: [Deployment] = try await project.client.get("/services/\(item.id.uuidString)/deployments",
                                                                    query: project.query.merging(["limit": String(reads)]) { $1 })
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
    let now: Date
    let open: () -> Void
    @ViewBuilder let menu: Items
    @Environment(\.isWide) private var wide

    var body: some View {
        let d = deployment, problem = d.problem
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 14) {
                    mark(failed: problem != nil)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).type(.body, .medium).foregroundStyle(.fg).lineLimit(wide ? 1 : 2)
                        if !wide { when(failed: problem != nil).type(.caption) }
                        if let problem {
                            Text(problem.reason).type(.caption).foregroundStyle(.danger).lineLimit(2)
                        } else if let who {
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
    private func mark(failed: Bool) -> some View {
        if deployment.status == .active { Dot(.success) }
        else if deployment.inProgress { Dot(.warning, busy: true) }
        else if failed { Dot(.danger, label: "Failed") }
        else { Color.clear.frame(width: 8, height: 8) }
    }

    /// "Live · 48 min ago", "Building · 0:42": when, after its word where the word says something.
    private func when(failed: Bool) -> Text {
        let d = deployment, word = d.word
        if word.busy { return Text("\(word.label) · \(Format.stopwatch(now.timeIntervalSince(d.runningSince)))").monospacedDigit().foregroundStyle(.warning) }
        let ago = Text(Format.ago(d.createdAt, now: now)).monospacedDigit().foregroundStyle(.fgMuted)
        if d.status == .active { return Text("\(Text(word.label).foregroundStyle(.fg))\(Text(" · ").foregroundStyle(.fgMuted))\(ago)") }
        if !failed, [.cancelled, .skipped].contains(d.status) || d.wasStopped { return Text("\(Text("\(word.label) · ").foregroundStyle(.fgMuted))\(ago)") }
        return ago
    }
}
