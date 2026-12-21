import SwiftUI

/// What can be done to a deployment, from its row's menu or its sheet (DeploymentMenu).
enum DeploymentAction {
    case latest, redeploy, rollback, cancel, stop

    /// Runs it once the owner confirms; what to say when done, or nil when they did not confirm.
    func run(_ d: Deployment, context: ServiceContext) async throws -> String? {
        let name = context.service.name
        let (reason, done): (String, String) = switch self {
        case .latest: ("Deploy \(name)", "Deploying \(name)")
        case .redeploy: ("Redeploy \(name)", "Redeploying \(name)")
        case .rollback: ("Roll back \(name)", "Rolling back \(name)")
        case .cancel: ("Cancel the deployment of \(name)", "Deployment cancelled")
        case .stop: ("Stop \(name)", "\(name) stopped")
        }
        guard await OwnerCheck.confirm(reason) else { return nil }
        let id = d.id.uuidString
        var started: Deployment?
        switch self {
        case .latest: started = try await context.client.call("POST", "/services/\(context.service.id.uuidString)/deployments", query: context.query)
        case .redeploy: started = try await context.client.call("POST", "/deployments/\(id)/redeploy")
        case .rollback: started = try await context.client.call("POST", "/deployments/\(id)/redeploy", query: ["rollback": "true"])
        case .cancel, .stop: try await context.client.post("/deployments/\(id)/cancel")
        }
        if let started { await DeployActivities.start(started, context: context) }
        return done
    }
}

/// The actions a deployment offers, as menu items; Stop asks first, through `stop`.
struct DeploymentMenuItems: View {
    let deployment: Deployment
    let run: (DeploymentAction) -> Void
    let stop: () -> Void

    var body: some View {
        let d = deployment
        #if os(macOS)
        // The web's words and hints (DeploymentsTab.tsx): a Mac menu item shows a second line.
        if d.status == .active {
            let image = d.source?.repo == nil && (d.source?.image ?? d.image) != nil
            Button(image ? "Deploy Latest Image" : "Deploy Latest Commit", systemImage: "arrow.up.circle") { run(.latest) }
        }
        if !d.inProgress {
            Button { run(.redeploy) } label: {
                Text("Redeploy")
                if d.status != .active { Text("Its code, with today's settings") }
            }
        }
        if d.status != .active, !d.inProgress, d.status != .waiting {
            Button { run(.rollback) } label: {
                Text("Roll Back to This")
                Text("Its code and settings, as they were")
            }
        }
        #else
        if d.status == .active {
            Button("Deploy Latest", systemImage: "arrow.up.circle") { run(.latest) }
        }
        if !d.inProgress {
            Button("Redeploy", systemImage: "arrow.counterclockwise") { run(.redeploy) }
        }
        if d.status != .active, !d.inProgress, d.status != .waiting {
            Button("Roll Back to This", systemImage: "clock.arrow.circlepath") { run(.rollback) }
        }
        #endif
        if d.inProgress {
            Button("Cancel Deployment", systemImage: "xmark.circle", role: .destructive) { run(.cancel) }
        }
        if d.status == .active || d.status == .crashed {
            Button("Stop Deployment…", systemImage: "stop.circle", role: .destructive) { stop() }
        }
    }
}

/// One deployment (DeploymentSheet in the dashboard): the service, the commit and its state at the
/// top; then Details (how it went, where it came from, its timeline and configuration), and its build
/// and deploy output. It opens on the logs while a deployment is under way or has failed.
struct DeploymentSheet: View {
    let context: ServiceContext
    @State var deployment: Deployment
    /// On the Mac it is a panel over the service's (DeploymentsTab.tsx): back and × return to the
    /// service, unless `closePanel` says otherwise. Without them it is a sheet that dismisses itself.
    var back: (() -> Void)?
    var closePanel: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab?
    @State private var lines: [DeploymentLogLine] = []
    @State private var ended = false
    @State private var json = false
    @State private var stopping = false
    @State private var toast: Toast?
    #if os(macOS)
    /// The log filter (LogViewer.tsx), shared by both logs.
    @State private var query = ""
    @FocusState private var filterFocused: Bool
    #endif

    enum Tab: Hashable { case details, build, deploy }

    /// Where it opens (defaultTab): the build while it builds, the deploy's output while it starts or crashed.
    private var defaultTab: Tab {
        let d = deployment
        switch d.status {
        case .queued, .building: return .build
        case .deploying, .crashed: return .deploy
        case .failed: return d.buildStartedAt != nil && d.buildFinishedAt == nil ? .build : .deploy
        default: return .details
        }
    }

    private var current: Tab { tab ?? defaultTab }
    private var isPanel: Bool { back != nil }

    /// The page and its cards: a panel wears the service panel's surface, its cards surface-2 at
    /// half (DeploymentDetails); a sheet the page's background and surface.
    private var pageFill: Color {
        #if os(macOS)
        isPanel ? DS.surface : Theme.bg
        #else
        Theme.bg
        #endif
    }

    private var cardFill: Color {
        #if os(macOS)
        isPanel ? DS.surface2.opacity(0.5) : Theme.surface
        #else
        Theme.surface
        #endif
    }

    /// Back to the service when it is a panel; otherwise the sheet goes.
    private func leave() {
        if let back { back() } else { dismiss() }
    }
    private var hasBuild: Bool { deployment.buildStartedAt != nil || !build.isEmpty }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                #if os(macOS)
                if isPanel {
                    panelHeader
                    panelTabs
                } else {
                    header
                    tabs
                }
                #else
                header
                tabs
                #endif
                Group {
                    switch current {
                    case .details: details
                    case .build: logs(build, empty: ended ? "No build output." : "Waiting for the build…",
                                      took: took(deployment.buildStartedAt, deployment.buildFinishedAt))
                    case .deploy: logs(deploy, empty: ended ? "No deploy output." : "Waiting for the deploy…", took: nil)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .background(pageFill)
            #if os(macOS)
            // A Mac sheet shows no toolbar: the actions and Close sit in the header; Esc closes.
            .onExitCommand { leave() }
            .macKey(44, modifiers: []) { if current != .details { filterFocused = true } }
            .frame(minWidth: isPanel ? nil : 620, idealWidth: isPanel ? nil : 720, minHeight: isPanel ? nil : 480, idealHeight: isPanel ? nil : 680)
            #else
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        DeploymentMenuItems(deployment: deployment, run: { action in Task { await act(action) } }, stop: { stopping = true })
                    } label: {
                        Label("Deployment actions", systemImage: "ellipsis")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            #endif
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Stop \(context.service.name)?", isPresented: $stopping, titleVisibility: .visible) {
                Button("Stop", role: .destructive) { Task { await act(.stop) } }
            } message: {
                Text("It goes offline until it is deployed again.")
            }
            .toast($toast)
        }
        .presentationBackground(Theme.bg)
        #if os(macOS)
        .background(isPanel ? DS.surface : Theme.bg)
        #endif
        .task { await follow() }
    }

    // MARK: Header

    /// "Postgres a1b2c3d LIVE", when and why, and the note it was deployed with.
    private var header: some View {
        let d = deployment
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(context.service.name)
                    .font(.ui.title2.weight(.bold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                if let sha = d.shortSHA {
                    Text(sha).font(.ui.subheadline.monospaced().weight(.medium)).foregroundStyle(Theme.fgMuted)
                }
                StatusPill(status: d.status)
                #if os(macOS)
                Spacer(minLength: 8)
                Menu {
                    DeploymentMenuItems(deployment: deployment, run: { action in Task { await act(action) } }, stop: { stopping = true })
                } label: {
                    Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(.rect)
                }
                .menuStyle(.button).toggleStyle(.automatic)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize()
                .help("Deployment actions")
                Button { leave() } label: {
                    Image(systemName: "xmark").font(.ui.body.weight(.semibold)).frame(width: 28, height: 28).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Close (Esc)")
                #endif
            }
            Text("\(absolute(d.createdAt)) · \(triggerName(d.trigger))")
                .font(.ui.footnote)
                .foregroundStyle(Theme.fgMuted)
            if let note = d.changeMessage, !note.isEmpty {
                Text("“\(note)”").font(.ui.subheadline).foregroundStyle(Theme.fg).padding(.top, 2)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        #if os(macOS)
        .padding(.top, 18)
        .foregroundStyle(Theme.fgMuted)
        #endif
    }

    /// Details, Build Logs (once there was a build), Deploy Logs: underlined, as the dashboard's.
    private var tabs: some View {
        VStack(spacing: 0) {
            HStack(spacing: 24) {
                tabButton("Details", .details)
                if hasBuild { tabButton("Build Logs", .build) }
                tabButton("Deploy Logs", .deploy)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }

    private func tabButton(_ title: String, _ value: Tab) -> some View {
        Button { tab = value } label: {
            Text(title)
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(current == value ? Theme.fg : Theme.fgMuted)
                .padding(.vertical, 11)
                .overlay(alignment: .bottom) {
                    Capsule().fill(current == value ? Theme.fg : .clear).frame(height: 2).offset(y: 1)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current == value ? .isSelected : [])
    }

    // MARK: Details

    private var details: some View {
        let d = deployment
        return ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                banner
                section("Source") { source }
                section("Timeline") { timeline }
                if let config = d.config {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Configuration").font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                            Spacer()
                            #if os(macOS)
                            DSSegmented(selection: $json, options: [(false, "Summary"), (true, "JSON")]).fixedSize()
                            #else
                            Picker("Configuration view", selection: $json) {
                                Text("Summary").tag(false)
                                Text("JSON").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                            #endif
                        }
                        .padding(.horizontal, 4)
                        if json {
                            #if os(macOS)
                            // The dashboard's code colours, as its CodeBlock.
                            DSCodeBlock(title: "Configuration", code: config.prettyPrinted)
                                .background(cardFill, in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
                            #else
                            ScrollView(.horizontal) {
                                Text(config.prettyPrinted)
                                    .font(.ui.caption.monospaced())
                                    .foregroundStyle(Theme.fg)
                                    .textSelection(.enabled)
                                    .padding(16)
                            }
                            .background(cardFill, in: .rect(cornerRadius: Theme.card))
                            #endif
                        } else {
                            #if os(macOS)
                            // Side by side, as the dashboard's grid of two.
                            HStack(alignment: .top, spacing: 12) {
                                configCard("Build", rows: buildRows(config))
                                configCard("Deploy", rows: deployRows(config))
                            }
                            #else
                            configCard("Build", rows: buildRows(config))
                            configCard("Deploy", rows: deployRows(config))
                            #endif
                        }
                    }
                }
            }
            .padding(.horizontal, isPanel ? 28 : 20)
            .padding(.top, isPanel ? 24 : 20)
            .padding(.bottom, 40)
        }
    }

    /// How it went, in a line: green when it is live, red with the reason when it failed.
    private var banner: some View {
        let d = deployment
        let (text, tone): (String, Color) = switch d.status {
        case .active: ("Deployment successful", Theme.success)
        case .failed, .crashed: (d.statusDetail.flatMap { $0.isEmpty ? nil : $0 } ?? "\(DeploymentTone.label(d.status)) without a message", Theme.danger)
        case .queued, .building, .deploying, .waiting, .moving: ("\(DeploymentTone.label(d.status))…", Theme.warning)
        default: (d.statusDetail.flatMap { $0.isEmpty ? nil : $0 } ?? DeploymentTone.label(d.status), Theme.fgMuted)
        }
        let showLogs = [.failed, .crashed].contains(d.status) || d.inProgress
        return HStack(spacing: 12) {
            Text(text)
                .font(.ui.subheadline.weight(.medium))
                .foregroundStyle(tone)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showLogs {
                Button("View Logs") { tab = defaultTab == .details ? .deploy : defaultTab }
                    .font(.ui.footnote.weight(.medium))
                    .foregroundStyle(Theme.fg)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(tone.opacity(tone == Theme.fgMuted ? 0.08 : 0.12), in: .rect(cornerRadius: Theme.card))
    }

    @ViewBuilder
    private var source: some View {
        #if os(macOS)
        if isPanel { macSource } else { plainSource }
        #else
        plainSource
        #endif
    }

    #if os(macOS)
    /// The commit's message, and where it is: the author's avatar with the provider's mark, the
    /// repository, branch and commit on one line (DeploymentDetails' Source).
    private var macSource: some View {
        let d = deployment
        let image = d.source?.image ?? d.image
        return HStack(alignment: .top, spacing: 14) {
            MacDeploymentSource(deployment: d, item: context.item, size: 36).padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(d.source?.message?.split(separator: "\n").first.map(String.init) ?? d.title)
                    .ds(DS.Text.lead, .medium, leading: .snug).foregroundStyle(DS.fg).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    let place = [d.source?.repo, d.source?.branch].compactMap { $0 }.filter { !$0.isEmpty }
                    if !place.isEmpty { Text(place.joined(separator: " · ")) }
                    if let image, d.source?.commit == nil { Text(image).ds(DS.Text.caption, design: .mono).textSelection(.enabled) }
                    if let sha = d.shortSHA, let url = commitURL {
                        Link(destination: url) {
                            HStack(spacing: 4) {
                                Text("·")
                                Text(sha).ds(DS.Text.caption, design: .mono).foregroundStyle(DS.fg)
                                DSIcon(.externalLink, size: 12).foregroundStyle(DS.fgSubtle)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .ds(DS.Text.caption)
                .foregroundStyle(DS.fgMuted)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.surface2.opacity(0.5), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
    }

    /// The panel's head (DeploymentsTab.tsx): back to the service, the name, commit and state, when
    /// and why; the deployment's actions and a round close.
    private var panelHeader: some View {
        let d = deployment
        return HStack(alignment: .center, spacing: 12) {
            DSIconButton(.arrowLeft, label: "Back to deployments") { leave() }
                .keyboardShortcut(.cancelAction)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(context.service.name).ds(DS.Text.title, .bold, leading: .tight, tracking: -0.02).foregroundStyle(DS.fg)
                        if let sha = d.shortSHA { Text(sha).ds(DS.Text.subtitle, .medium, design: .mono).foregroundStyle(DS.fgMuted) }
                    }
                    .lineLimit(1)
                    StatusPill(status: d.status)
                }
                Text("\(absolute(d.createdAt)) · \(triggerName(d.trigger))").ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                if let note = d.changeMessage, !note.isEmpty {
                    Text("“\(note)”").ds(DS.Text.body).foregroundStyle(DS.fg).padding(.top, 2)
                }
            }
            Spacer(minLength: 8)
            Menu {
                DeploymentMenuItems(deployment: deployment, run: { action in Task { await act(action) } }, stop: { stopping = true })
            } label: {
                DSIcon(.ellipsis, size: 16).foregroundStyle(DS.fgMuted).frame(width: 28, height: 28).contentShape(.rect)
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
            .help("Deployment actions")
            // The service panel's own close: a bare ×, no circle behind it. Esc is back's.
            MacPanelClose(action: { (closePanel ?? leave)() }, takesEscape: false)
                .padding(.trailing, -6)
        }
        .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 16)
    }

    private var panelTabs: some View {
        var options: [(Tab, String)] = [(.details, "Details")]
        if hasBuild { options.append((.build, "Build Logs")) }
        options.append((.deploy, "Deploy Logs"))
        return DSUnderlineTabs(selection: Binding(get: { current }, set: { tab = $0 }), options: options,
                               size: DS.Text.lead, height: 44, spacing: 24)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsHairline(.bottom)
    }
    #endif

    private var plainSource: some View {
        let d = deployment
        let image = d.source?.image ?? d.image
        return HStack(alignment: .top, spacing: 14) {
            ServiceIcon(context.item, size: 28).padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(d.title).font(.ui.body.weight(.medium)).foregroundStyle(Theme.fg).fixedSize(horizontal: false, vertical: true)
                let place = [d.source?.repo, d.source?.branch].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                if !place.isEmpty {
                    Text(place).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
                if let image, d.source?.commit == nil {
                    Text(image).font(.ui.caption.monospaced()).foregroundStyle(Theme.fgMuted).textSelection(.enabled)
                }
                if let sha = d.shortSHA, let url = commitURL {
                    Link(destination: url) {
                        HStack(spacing: 4) {
                            Text(sha).font(.ui.caption.monospaced())
                            Image(systemName: "arrow.up.right.square").font(.ui.caption2)
                        }
                        .foregroundStyle(Theme.fg)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardFill, in: .rect(cornerRadius: Theme.card))
    }

    /// The commit on GitHub, for a repository named owner/name.
    private var commitURL: URL? {
        guard let repo = deployment.source?.repo, let commit = deployment.source?.commit,
              repo.split(separator: "/").count == 2 else { return nil }
        return URL(string: "https://github.com/\(repo)/commit/\(commit)")
    }

    private struct Step {
        enum State { case done, now, failed, skipped }
        let label: String
        let at: Date?
        var took: String?
        var note: String?
        let state: State
    }

    /// Queued, Build (when there was one), Deploy, Live, and how it ended (DeploymentDetails' steps).
    private var steps: [Step] {
        let d = deployment
        var out = [Step(label: "Queued", at: d.createdAt, state: .done)]
        if d.buildStartedAt != nil || d.status == .building {
            out.append(Step(label: "Build", at: d.buildStartedAt, took: took(d.buildStartedAt, d.buildFinishedAt),
                            state: d.status == .building ? .now : d.buildFinishedAt != nil ? .done : .failed))
        }
        let wentLive = d.liveAt != nil || (d.startedAt != nil && [.active, .removed].contains(d.status))
        let deployState: Step.State = d.status == .deploying ? .now
            : wentLive ? .done
            : d.startedAt != nil && [.failed, .crashed].contains(d.status) ? .failed
            : d.status == .failed && d.buildStartedAt == nil ? .failed
            : .skipped
        out.append(Step(label: "Deploy", at: d.startedAt, took: took(d.startedAt, d.liveAt), state: deployState))
        if wentLive {
            out.append(Step(label: "Live", at: d.liveAt, note: d.liveAt == nil ? "Time not recorded" : nil, state: .done))
        }
        let end = d.finishedAt ?? (d.status == .active ? nil : d.updatedAt)
        if let end, d.status != .failed, d.status != .active, !d.inProgress {
            out.append(Step(label: DeploymentTone.label(d.status), at: end, state: d.status == .crashed ? .failed : .done))
        }
        return out
    }

    private var timeline: some View {
        let all = steps
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(all.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 14) {
                    dot(step.state)
                    Text(step.label)
                        .font(.ui.subheadline.weight(.medium))
                        .foregroundStyle(step.state == .skipped ? Theme.fgSubtle : step.state == .failed ? Theme.danger : Theme.fg)
                        .frame(width: 70, alignment: .leading)
                    Text(step.at.map(absolute) ?? (step.state == .skipped ? "Did not run" : step.note ?? ""))
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 8)
                    if let took = step.took { Text(took).font(.ui.subheadline).monospacedDigit().foregroundStyle(Theme.fgMuted) }
                }
                .padding(.vertical, 10)
                .background(alignment: .leading) {
                    // The line joining this step to the next.
                    if index < all.count - 1 {
                        Rectangle().fill(Theme.borderStrong).frame(width: 1).padding(.top, 30).padding(.bottom, -10).offset(x: 4.5)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardFill, in: .rect(cornerRadius: Theme.card))
    }

    @ViewBuilder
    private func dot(_ state: Step.State) -> some View {
        switch state {
        case .done: Circle().fill(Theme.fgMuted).frame(width: 10, height: 10)
        case .now: Circle().fill(Theme.warning).frame(width: 10, height: 10)
        case .failed: Circle().fill(Theme.danger).frame(width: 10, height: 10)
        case .skipped: Circle().strokeBorder(Theme.borderStrong, lineWidth: 1.5).frame(width: 10, height: 10)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fgMuted).padding(.horizontal, 4)
            content()
        }
    }

    // MARK: Configuration

    private typealias Row = (label: String, value: String, mono: Bool)

    private static let builders = ["railpack": "Railpack", "dockerfile": "Dockerfile", "static": "Static", "": "Automatic"]
    private static let restarts = ["on-failure": "On failure", "always": "Always", "never": "Never", "": "On failure"]

    private func buildRows(_ c: JSONValue) -> [Row] {
        let d = deployment
        guard d.buildStartedAt != nil || c["source.repo"].string != nil else {
            return [("Image", d.source?.image ?? d.image ?? "", true)]
        }
        let builder = c["build.builder"].string ?? ""
        var rows: [Row] = [("Builder", Self.builders[builder] ?? builder, false)]
        if let v = c["build.dockerfilePath"].string, !v.isEmpty { rows.append(("Dockerfile", v, true)) }
        if builder == "static" { rows.append(("Serves", c["build.staticDir"].string ?? "public, or the root directory", c["build.staticDir"].string != nil)) }
        if let v = c["build.buildCommand"].string, !v.isEmpty { rows.append(("Build command", v, true)) }
        if let v = c["source.rootDir"].string, !v.isEmpty { rows.append(("Root directory", v, true)) }
        if let paths = c["source.watchPaths"].array?.compactMap(\.string), !paths.isEmpty {
            rows.append(("Watch paths", paths.joined(separator: "\n"), true))
        }
        return rows
    }

    private func deployRows(_ c: JSONValue) -> [Row] {
        var rows: [Row] = []
        if let v = c["deploy.startCommand"].string, !v.isEmpty { rows.append(("Start command", v, true)) }
        if let v = c["deploy.preDeployCommand"].string, !v.isEmpty { rows.append(("Pre-deploy", v, true)) }
        if let v = c["deploy.healthcheckPath"].string, !v.isEmpty {
            rows.append(("Healthcheck", v + (c["deploy.healthcheckTimeout"].int.map { " · \($0) s" } ?? ""), true))
        }
        let policy = c["deploy.restartPolicy"].string ?? ""
        let max = c["deploy.maxRestarts"].int
        rows.append(("Restart", (Self.restarts[policy] ?? policy) + (max != nil && (policy.isEmpty || policy == "on-failure") ? " · up to \(max!)" : ""), false))
        rows.append(("Replicas", String(c["deploy.replicas"].int ?? 1), false))
        if let v = c["deploy.cronSchedule"].string, !v.isEmpty { rows.append(("Schedule", v, true)) }
        if let v = c["deploy.resources.cpus"].double, v > 0 { rows.append(("CPU limit", "\(v.formatted()) vCPU", false)) }
        if let v = c["deploy.resources.memoryMB"].double, v > 0 { rows.append(("Memory limit", "\(Int(v)) MB", false)) }
        if let v = c["networking.port"].int { rows.append(("Port", String(v), false)) }
        return rows
    }

    /// A card of facts, one under another: on a phone a value has the width it needs.
    private func configCard(_ title: String, rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg).padding(.bottom, 6)
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                if row.value.contains("\n") {
                    // A list (watch paths): one under another, at the right as the other values.
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(row.label).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 3) {
                            ForEach(row.value.split(separator: "\n").map(String.init), id: \.self) { line in
                                Text(line).font(.caption.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.vertical, 9)
                } else if row.mono && row.value.count > 28 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.label).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                        Text(row.value).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg).textSelection(.enabled)
                    }
                    .padding(.vertical, 9)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(row.label).font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
                        Spacer(minLength: 8)
                        Text(row.value)
                            .font(row.mono ? .caption.monospaced() : .subheadline)
                            .foregroundStyle(Theme.fg)
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 9)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardFill, in: .rect(cornerRadius: Theme.card))
    }

    // MARK: Logs

    private func logs(_ list: [DeploymentLogLine], empty: String, took: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                HStack(spacing: 6) {
                    if deployment.inProgress && !ended {
                        Circle().fill(Theme.success).frame(width: 6, height: 6)
                        Text("Streaming live")
                    }
                }
                Spacer()
                Text("\(list.count) \(list.count == 1 ? "line" : "lines")\(took.map { " · took \($0)" } ?? "")").monospacedDigit()
            }
            .font(.ui.caption)
            .foregroundStyle(Theme.fgMuted)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            #if os(macOS)
            macLogTools(list)
            let q = query.trimmingCharacters(in: .whitespaces)
            let shown = q.isEmpty ? list : list.filter { $0.line.localizedCaseInsensitiveContains(q) }
            LogLines(lines: shown.map { ($0.ts, $0.stream, $0.line) }, empty: q.isEmpty ? empty : "No line matches",
                     highlight: q)
                .id("\(current)-\(q)")
            #else
            LogLines(lines: list.map { ($0.ts, $0.stream, $0.line) }, empty: empty)
            #endif
        }
    }

    #if os(macOS)
    /// The filter (`/` finds, Esc clears) and Download, over the build or deploy logs (LogViewer.tsx).
    private func macLogTools(_ list: [DeploymentLogLine]) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.fgSubtle)
                TextField("Filter logs", text: $query)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .foregroundStyle(Theme.fg)
                    .focused($filterFocused)
                    .onExitCommand { if query.isEmpty { leave() } else { query = "" }; filterFocused = false }
                    .help("Filter logs (/)")
            }
            .font(.ui.subheadline)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
            Button {
                let text = list.map { "\(ISO8601DateFormatter.withFraction.string(from: $0.ts)) \($0.line)" }.joined(separator: "\n")
                let sha = deployment.shortSHA ?? String(deployment.id.uuidString.prefix(8)).lowercased()
                MacSave.text(text, name: "\(context.service.name)-\(sha)-\(current == .build ? "build" : "deploy").txt")
            } label: {
                Image(systemName: "arrow.down.to.line").frame(width: 28, height: 28).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.fgMuted)
            .disabled(list.isEmpty)
            .help("Download")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }
    #endif

    /// The build's output: its own stream, and system lines up to the end of the build.
    private var build: [DeploymentLogLine] {
        lines.filter { isBuild($0) }
    }

    private var deploy: [DeploymentLogLine] {
        lines.filter { !isBuild($0) }
    }

    private func isBuild(_ line: DeploymentLogLine) -> Bool {
        line.stream == "build" || (line.stream == "system" && deployment.buildStartedAt != nil && line.ts <= (deployment.buildFinishedAt ?? .distantFuture))
    }

    // MARK: Helpers

    private func took(_ from: Date?, _ to: Date?) -> String? {
        guard let from, let to else { return nil }
        return formatDuration(to.timeIntervalSince(from))
    }

    /// "19 Dec 2026, 00:04:05", as the dashboard writes it (absoluteTime).
    private func absolute(_ date: Date) -> String {
        Self.absoluteFormat.string(from: date)
    }

    private static let absoluteFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMM yyyy, HH:mm:ss"
        return f
    }()

    private func act(_ action: DeploymentAction) async {
        do {
            guard let done = try await action.run(deployment, context: context) else { return }
            toast = Toast(text: done)
            await context.reload()
        } catch {
            toast = Toast(text: error.localizedDescription, failed: true)
        }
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

/// A deployment's state as a small capital pill: LIVE, FAILED, BUILDING.
struct StatusPill: View {
    let status: DeploymentStatus

    var body: some View {
        let tone = DeploymentTone.of(status)
        Text(status == .active ? "LIVE" : DeploymentTone.label(status).uppercased())
            .font(.ui.caption2.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(tone == Theme.fgSubtle ? Theme.fgMuted : tone)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tone.opacity(0.14), in: .rect(cornerRadius: 6))
    }
}
