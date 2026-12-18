import SwiftUI

/// The panel's Deployments, as the dashboard draws them (DeploymentsTab.tsx): what is on its way and
/// what runs now first, then the history by day. Each opens its sheet; a long press offers its actions.
struct DeploymentsTab: View {
    let context: ServiceContext
    let open: (Deployment) -> Void
    @State private var deployments: [Deployment]?
    @State private var failure: String?
    @State private var toast: Toast?
    @State private var stopping: Deployment?
    @State private var shown = 30

    var body: some View {
        Group {
            if let deployments {
                if deployments.isEmpty {
                    #if os(macOS)
                    ScreenMessage(title: "No deployments yet",
                                  detail: context.item.config?.source?.type == nil ? "Connect a repository or an image in Settings first." : "It has not been deployed.",
                                  action: context.item.config?.source?.type == nil ? nil : ("Deploy Now", { Task { await deployNow() } }))
                    #else
                    ScreenMessage(title: "No deployments yet",
                                  detail: context.item.config?.source?.type == nil ? "Connect a repository or an image in Settings first." : "Deploy it from Overview.")
                    #endif
                } else {
                    list(deployments)
                }
            } else if let failure {
                ScreenMessage(title: "Not loaded", detail: failure, action: ("Try Again", { Task { await load() } }))
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(0..<5, id: \.self) { _ in
                        HStack(spacing: 12) {
                            SkeletonBlock(radius: 14).frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 6) {
                                SkeletonBlock().frame(width: 200, height: 12)
                                SkeletonBlock().frame(width: 140, height: 10)
                            }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: context.service.id) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .confirmationDialog("Stop \(context.service.name)?", isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } }),
                            titleVisibility: .visible, presenting: stopping) { d in
            Button("Stop", role: .destructive) { Task { await act(d, .stop) } }
        } message: { _ in
            Text("It goes offline until it is deployed again.")
        }
        .toast($toast)
    }

    private func list(_ all: [Deployment]) -> some View {
        let live = all.first { $0.status == .active }
        let coming = all.filter(\.inProgress)
        let past = all.filter { $0.id != live?.id && !$0.inProgress }
        return ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if live != nil || !coming.isEmpty {
                    VStack(spacing: 4) {
                        ForEach(coming) { row($0) }
                        if let live { row(live, lead: true) }
                    }
                }
                ForEach(days(Array(past.prefix(shown))), id: \.label) { day in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(day.label)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.fgMuted)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 2)
                        ForEach(day.items) { row($0) }
                    }
                }
                if past.count > shown {
                    Button("Show older") { shown += 30 }
                        .font(.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                        .padding(.horizontal, 10)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 20)
        }
        .refreshable { await load() }
    }

    private func row(_ d: Deployment, lead: Bool = false) -> some View {
        Button { open(d) } label: {
            #if os(macOS)
            VStack(alignment: .leading, spacing: 0) {
                DeploymentRow(deployment: d, item: context.item, lead: lead)
                if d.inProgress { MacDeploySteps(deployment: d).padding(.leading, 44).padding(.bottom, 8) }
            }
            #else
            DeploymentRow(deployment: d, item: context.item, lead: lead)
            #endif
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("deployment-\(d.id.uuidString)")
        .contextMenu { menu(d) }
    }

    @ViewBuilder
    private func menu(_ d: Deployment) -> some View {
        DeploymentMenuItems(deployment: d, run: { action in Task { await act(d, action) } }, stop: { stopping = d })
    }

    private func act(_ d: Deployment, _ action: DeploymentAction) async {
        do {
            guard let done = try await action.run(d, context: context) else { return }
            toast = Toast(text: done)
            await load()
            await context.reload()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }

    private struct Day { let label: String; var items: [Deployment] }

    private func days(_ list: [Deployment]) -> [Day] {
        var days: [Day] = []
        let calendar = Calendar.current
        for d in list {
            let label = calendar.isDateInToday(d.createdAt) ? "Today"
                : calendar.isDateInYesterday(d.createdAt) ? "Yesterday"
                : d.createdAt.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).weekday(.wide).day().month(.wide))
            if days.last?.label == label { days[days.count - 1].items.append(d) } else { days.append(Day(label: label, items: [d])) }
        }
        return days
    }

    #if os(macOS)
    /// The first deploy, from the empty list (DeploymentsTab.tsx).
    private func deployNow() async {
        do {
            let started: Deployment = try await context.client.call("POST", "/services/\(context.service.id.uuidString)/deployments",
                                                                    query: context.query)
            DeployActivities.start(started, context: context)
            toast = Toast(text: "Deploying \(context.service.name)")
            await context.reload()
            await load()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
    }
    #endif

    private func load() async {
        do {
            let list: [Deployment] = try await context.client.get("/services/\(context.service.id.uuidString)/deployments",
                                                                  query: context.query.merging(["limit": "100"]) { $1 })
            deployments = list
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if deployments == nil { failure = error.localizedDescription }
        }
    }
}

/// A deployment in the timeline: its state, who or what it came from, what it deployed, when.
struct DeploymentRow: View {
    let deployment: Deployment
    let item: CanvasService
    var lead = false

    var body: some View {
        let d = deployment
        HStack(alignment: .top, spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(d.title)
                        .font(lead ? .body.weight(.medium) : .subheadline)
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if d.status != .removed, d.status != .active {
                        Text(DeploymentTone.label(d.status))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(DeploymentTone.of(d.status))
                    }
                }
                Text(meta)
                    .font(.caption)
                    .foregroundStyle(Theme.fgMuted)
                    .lineLimit(1)
                if let message = d.changeMessage, !message.isEmpty {
                    Text("“\(message)”").font(.caption).foregroundStyle(Theme.fgMuted).lineLimit(2)
                }
                if [.failed, .crashed].contains(d.status), let detail = d.statusDetail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(Theme.danger).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            Text(Clock.time(d.createdAt, seconds: false))
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.fgSubtle)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, lead ? 12 : 9)
        .background(lead ? Theme.success.opacity(0.1) : .clear, in: .rect(cornerRadius: Theme.control))
        .contentShape(.rect)
    }

    private var avatar: some View {
        ZStack(alignment: .bottomTrailing) {
            if let login = deployment.source?.authorLogin, let url = URL(string: "https://github.com/\(login).png?size=72") {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(Theme.surface3)
                }
                .frame(width: 28, height: 28)
                .clipShape(.circle)
            } else {
                ServiceIcon(item, size: 22).frame(width: 28, height: 28)
            }
            Circle()
                .fill(DeploymentTone.of(deployment.status))
                .frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(Theme.bg, lineWidth: 2).padding(-2))
                .offset(x: 2, y: 2)
        }
    }

    private var meta: String {
        let d = deployment
        var parts: [String] = []
        if let sha = d.shortSHA { parts.append(sha) }
        if let branch = d.source?.branch, !branch.isEmpty { parts.append(branch) }
        if let author = d.source?.authorName, !author.isEmpty { parts.append(author) }
        let trigger = triggerName(d.trigger)
        if !trigger.isEmpty { parts.append(trigger) }
        if d.status == .active {
            if let start = d.buildStartedAt, let end = d.buildFinishedAt, end > start { parts.append("built in \(formatDuration(end.timeIntervalSince(start)))") }
            #if os(macOS)
            // How long it took to answer once started (DeploymentsTab.tsx's "started in").
            if let start = d.startedAt, let live = d.liveAt, live > start { parts.append("started in \(formatDuration(live.timeIntervalSince(start)))") }
            #endif
            if lead, let live = d.liveAt { parts.append("live for \(relativeTime(live).replacingOccurrences(of: " ago", with: ""))") }
        }
        return parts.joined(separator: " · ")
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
