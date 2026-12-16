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
                    ScreenMessage(title: "No deployments yet",
                                  detail: context.item.config?.source?.type == nil ? "Connect a repository or an image in Settings first." : "Deploy it from Overview.")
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
            DeploymentRow(deployment: d, item: context.item, lead: lead)
        }
        .buttonStyle(.plain)
        .contextMenu { menu(d) }
    }

    @ViewBuilder
    private func menu(_ d: Deployment) -> some View {
        if d.status == .active {
            Button("Deploy Latest", systemImage: "arrow.up.circle") { Task { await act(d, .latest) } }
        }
        if !d.inProgress {
            Button("Redeploy", systemImage: "arrow.counterclockwise") { Task { await act(d, .redeploy) } }
        }
        if d.status != .active, !d.inProgress, d.status != .waiting {
            Button("Roll Back to This", systemImage: "clock.arrow.circlepath") { Task { await act(d, .rollback) } }
        }
        if d.inProgress {
            Button("Cancel Deployment", systemImage: "xmark.circle", role: .destructive) { Task { await act(d, .cancel) } }
        }
        if d.status == .active || d.status == .crashed {
            Button("Stop Deployment…", systemImage: "stop.circle", role: .destructive) { stopping = d }
        }
    }

    enum Action { case latest, redeploy, rollback, cancel, stop }

    private func act(_ d: Deployment, _ action: Action) async {
        let name = context.service.name
        let (reason, done): (String, String) = switch action {
        case .latest: ("Deploy \(name)", "Deploying \(name)")
        case .redeploy: ("Redeploy \(name)", "Redeploying \(name)")
        case .rollback: ("Roll back \(name)", "Rolling back \(name)")
        case .cancel: ("Cancel the deployment of \(name)", "Deployment cancelled")
        case .stop: ("Stop \(name)", "\(name) stopped")
        }
        guard await OwnerCheck.confirm(reason) else { return }
        do {
            let id = d.id.uuidString
            switch action {
            case .latest: try await context.client.post("/services/\(context.service.id.uuidString)/deployments", query: context.query)
            case .redeploy: try await context.client.post("/deployments/\(id)/redeploy")
            case .rollback: try await context.client.post("/deployments/\(id)/redeploy", query: ["rollback": "true"])
            case .cancel, .stop: try await context.client.post("/deployments/\(id)/cancel")
            }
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
            if lead, let live = d.liveAt { parts.append("live for \(relativeTime(live).replacingOccurrences(of: " ago", with: ""))") }
        }
        return parts.joined(separator: " · ")
    }
}

/// A deployment's sheet (DeploymentSheet in the dashboard): its details, and its build and deploy logs.
struct DeploymentSheet: View {
    let context: ServiceContext
    @State var deployment: Deployment
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var lines: [DeploymentLogLine] = []
    @State private var ended = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Circle().fill(DeploymentTone.of(deployment.status)).frame(width: 8, height: 8)
                        Text(DeploymentTone.label(deployment.status))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(DeploymentTone.of(deployment.status) == Theme.fgSubtle ? Theme.fgMuted : DeploymentTone.of(deployment.status))
                    }
                    Text(deployment.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(2)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                HStack(spacing: 24) {
                    ForEach(Array(["Details", "Build Logs", "Deploy Logs"].enumerated()), id: \.offset) { index, title in
                        Button { tab = index } label: {
                            Text(title)
                                .font(.subheadline.weight(tab == index ? .semibold : .regular))
                                .foregroundStyle(tab == index ? Theme.fg : Theme.fgMuted)
                                .padding(.vertical, 10)
                                .overlay(alignment: .bottom) {
                                    Rectangle().fill(tab == index ? Theme.fg : .clear).frame(height: 2).offset(y: 1)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                Rectangle().fill(Theme.border).frame(height: 1)
                switch tab {
                case 0: details
                case 1: LogLines(lines: build.map { ($0.ts, $0.stream, $0.line) }, empty: ended ? "No build output" : "Waiting for the build…")
                default: LogLines(lines: deploy.map { ($0.ts, $0.stream, $0.line) }, empty: ended ? "No output" : "Waiting for it to start…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.bg)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Theme.fg)
                }
            }
        }
        .presentationBackground(Theme.bg)
        .task { await follow() }
    }

    /// The build's output: its own stream, and system lines up to the end of the build.
    private var build: [DeploymentLogLine] {
        lines.filter { $0.stream == "build" || ($0.stream == "system" && $0.ts <= (deployment.buildFinishedAt ?? .distantFuture)) }
    }

    private var deploy: [DeploymentLogLine] {
        lines.filter { !($0.stream == "build" || ($0.stream == "system" && $0.ts <= (deployment.buildFinishedAt ?? .distantFuture))) }
    }

    private var details: some View {
        let d = deployment
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if [.failed, .crashed].contains(d.status), let detail = d.statusDetail, !detail.isEmpty {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(Theme.fg)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.danger.opacity(0.12), in: .rect(cornerRadius: Theme.card))
                        .padding(.bottom, 16)
                }
                if let repo = d.source?.repo, !repo.isEmpty { fact("Repository", repo) }
                if let branch = d.source?.branch, !branch.isEmpty { fact("Branch", branch) }
                if let sha = d.shortSHA { fact("Commit", sha, mono: true) }
                if let author = d.source?.authorName, !author.isEmpty { fact("Author", author) }
                if let image = d.source?.image ?? d.image, d.source?.commit == nil { fact("Image", image, mono: true) }
                fact("Trigger", triggerName(d.trigger).capitalizedFirst)
                Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 12)
                fact("Queued", d.createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .standard, locale: Locale(identifier: "en_GB"))))
                if let start = d.buildStartedAt, let end = d.buildFinishedAt { fact("Build", formatDuration(end.timeIntervalSince(start))) }
                if let start = d.startedAt, let live = d.liveAt { fact("Start", formatDuration(live.timeIntervalSince(start))) }
                if let live = d.liveAt { fact("Live", live.formatted(Date.FormatStyle(date: .abbreviated, time: .standard, locale: Locale(identifier: "en_GB")))) }
                if let end = d.finishedAt { fact("Ended", end.formatted(Date.FormatStyle(date: .abbreviated, time: .standard, locale: Locale(identifier: "en_GB")))) }
            }
            .padding(20)
        }
    }

    private func fact(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(Theme.fgMuted).frame(width: 92, alignment: .leading)
            Text(value)
                .font(mono ? .footnote.monospaced() : .subheadline)
                .foregroundStyle(Theme.fg)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .padding(.vertical, 7)
    }

    /// Follows the deployment's log stream: lines and the deployment as they change, until it ends.
    private func follow() async {
        let stream = context.client.events("/deployments/\(deployment.id.uuidString)/logs")
        do {
            for try await event in stream {
                switch event.name {
                case "logs":
                    if let batch = try? APIClient.decode([DeploymentLogLine].self, from: event.data) {
                        let known = Set(lines.map(\.seq))
                        lines.append(contentsOf: batch.filter { !known.contains($0.seq) })
                    }
                case "deployment":
                    if let d = try? APIClient.decode(Deployment.self, from: event.data) { deployment = d }
                case "end":
                    ended = true
                default:
                    break
                }
            }
        } catch {}
        ended = true
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
