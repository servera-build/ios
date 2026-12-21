import SwiftUI

/// A deployment in the timeline (TimelineRow in DeploymentsTab.tsx): its state as a dot, where it
/// came from, what it deployed and the facts after it, its time; on hover (always for the live one)
/// View Logs or Details and its menu.
struct MacDeploymentRow<Menu: View>: View {
    let deployment: Deployment
    let item: CanvasService
    var lead = false
    let open: () -> Void
    @ViewBuilder let menu: () -> Menu
    @State private var hovering = false

    private var d: Deployment { deployment }
    private var busy: Bool { d.inProgress }
    private var live: Bool { d.status == .active }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            dot.padding(.top, 6)
            MacDeploymentSource(deployment: d, item: item)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(d.title)
                        .ds(lead ? DS.Text.lead : DS.Text.body, lead ? .medium : .regular)
                        .foregroundStyle(DS.fg)
                        .lineLimit(1)
                    if !lead, let word = Self.word(d.status) {
                        Text(word.text).ds(DS.Text.caption, .medium).foregroundStyle(word.color).fixedSize()
                    }
                }
                Text(meta).ds(DS.Text.caption).foregroundStyle(DS.fgMuted).lineLimit(1)
                if let message = d.changeMessage, !message.isEmpty {
                    Text("“\(message)”").ds(DS.Text.caption).foregroundStyle(DS.fg).lineLimit(1)
                }
                if [.failed, .crashed].contains(d.status), let detail = d.statusDetail, !detail.isEmpty {
                    Text(detail).ds(DS.Text.caption).foregroundStyle(DS.danger).lineLimit(1)
                }
                if busy { MacDeploySteps(deployment: d).padding(.top, 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture(perform: open)
            HStack(spacing: 4) {
                if lead || hovering {
                    DSButton(busy || live ? "View Logs" : "Details", variant: .ghost, size: .sm, action: open)
                    SwiftUI.Menu { menu() } label: {
                        DSIcon(.ellipsis, size: 16).foregroundStyle(DS.fgMuted).frame(width: 28, height: 28).contentShape(.rect)
                    }
                    .menuStyle(.button).toggleStyle(.automatic)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Deployment actions")
                    .accessibilityLabel("Deployment actions")
                } else {
                    Text(Clock.time(d.createdAt, seconds: false))
                        .ds(DS.Text.caption).monospacedDigit()
                        .foregroundStyle(DS.fgMuted)
                        .hoverTip(d.createdAt.formatted(date: .complete, time: .standard))
                }
            }
            .frame(height: 24)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, lead ? 12 : 8)
        .background(background, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .contextMenu { menu() }
        .accessibilityElement(children: .contain)
    }

    private var background: Color {
        if lead { return DS.successSoft.opacity(hovering ? 1 : 0.7) }
        return hovering ? DS.surface2 : .clear
    }

    /// The state as a dot: live green with a halo, failed red, in flight the text colour, removed
    /// quiet, skipped and cancelled a ring.
    @ViewBuilder private var dot: some View {
        switch d.status {
        case .active:
            Circle().fill(DS.success).frame(width: 8, height: 8)
                .background(Circle().fill(DS.success.opacity(0.25)).padding(lead ? -3 : 0))
        case .failed, .crashed:
            Circle().fill(DS.danger).frame(width: 8, height: 8)
        case .removed:
            Circle().fill(DS.fgSubtle).frame(width: 8, height: 8)
        default:
            if busy {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: false)) { t in
                    let phase = (sin(t.date.timeIntervalSinceReferenceDate * .pi) + 1) / 2
                    Circle().fill(DS.fg).frame(width: 8, height: 8).opacity(0.4 + 0.6 * phase)
                }
            } else {
                Circle().strokeBorder(DS.fgSubtle, lineWidth: 1.5).frame(width: 8, height: 8)
            }
        }
    }

    /// Only what is not simply past gets a word (statusWord).
    static func word(_ status: DeploymentStatus) -> (text: String, color: Color)? {
        switch status {
        case .active: ("Live", DS.success)
        case .failed: ("Failed", DS.danger)
        case .crashed: ("Crashed", DS.danger)
        case .skipped: ("Skipped", DS.fgMuted)
        case .cancelled: ("Cancelled", DS.fgMuted)
        case .waiting: ("Waiting for CI", DS.fg)
        case .moving: ("Moving", DS.fg)
        case .queued: ("Queued", DS.fg)
        case .building: ("Building", DS.fg)
        case .deploying: ("Deploying", DS.fg)
        default: nil
        }
    }

    private var meta: String {
        var parts: [String] = []
        if lead { parts.append("Live for \(DSFormat.relative(d.liveAt ?? d.startedAt ?? d.updatedAt ?? d.createdAt).replacingOccurrences(of: " ago", with: ""))") }
        if let sha = d.shortSHA { parts.append(sha) }
        if let branch = d.source?.branch, !branch.isEmpty { parts.append(branch) }
        if let author = d.source?.authorName, !author.isEmpty { parts.append(author) }
        let trigger = triggerName(d.trigger)
        if !trigger.isEmpty { parts.append(trigger) }
        if live {
            if let start = d.buildStartedAt, let end = d.buildFinishedAt, end > start { parts.append("built in \(formatDuration(end.timeIntervalSince(start)))") }
            if let start = d.startedAt, let at = d.liveAt, at > start { parts.append("started in \(formatDuration(at.timeIntervalSince(start)))") }
        }
        return parts.joined(separator: " · ")
    }
}

/// Where a deployment came from (SourceMark, small): the commit's author with GitHub's mark on their
/// avatar, the provider's mark alone, or the service's own logo for an image.
struct MacDeploymentSource: View {
    let deployment: Deployment
    let item: CanvasService
    /// 24 in the list; 36 in a deployment's Source, its badge larger.
    var size: CGFloat = 24
    @State private var broken = false

    var body: some View {
        let repo = deployment.source?.repo ?? ""
        let github = !repo.isEmpty && (!repo.contains("://") || repo.contains("github.com"))
        Group {
            if !repo.isEmpty {
                if github, let login = deployment.source?.authorLogin, !login.isEmpty, !broken,
                   let url = URL(string: "https://github.com/\(login.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? login).png?size=72") {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        case .failure: Circle().fill(DS.surface3).onAppear { broken = true }
                        default: Circle().fill(DS.surface3)
                        }
                    }
                    .frame(width: size, height: size)
                    .clipShape(.circle)
                    .overlay(alignment: .bottomTrailing) {
                        DSGitHubMark(size: size > 24 ? 18 : 12)
                            .foregroundStyle(DS.fg)
                            .frame(width: size > 24 ? 22 : 14, height: size > 24 ? 22 : 14)
                            .background(Circle().fill(DS.surface))
                            .background(Circle().fill(DS.surface).padding(-2))
                            .offset(x: size > 24 ? 6 : 4, y: size > 24 ? 6 : 4)
                    }
                    .hoverTip(deployment.source?.authorName ?? login)
                } else if github {
                    DSGitHubMark(size: size).foregroundStyle(DS.fg)
                } else {
                    DSIcon(.gitBranch, size: size * 0.8).foregroundStyle(DS.fg).frame(width: size, height: size)
                }
            } else {
                ServiceIcon(item, size: size)
            }
        }
        .frame(width: size, height: size)
    }
}
