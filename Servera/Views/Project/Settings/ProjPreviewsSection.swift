import SwiftUI

/// Pull request previews (PreviewsSection.tsx, ADR 0041): an environment per open pull request,
/// deleted when it closes, on GitHub, GitLab, Gitea and Forgejo.
struct ProjPreviewsSection: View {
    /// Changes made elsewhere wake the loop below (the Mac); without, it polls.
    @Environment(LiveChanges.self) private var live: LiveChanges?
    let context: ProjectContext
    let environments: [ProjEnvironment]
    let reload: () async -> Void
    @Environment(Session.self) private var session
    @Environment(AppModel.self) private var model
    @State private var data: ProjPreviews?
    @State private var github: ProjGitHubStatus?
    @State private var githubLoaded = false
    @State private var pending: ProjPreviews.Settings?
    @State private var syncing = false
    @State private var turningOff = false
    @State private var approving: ProjPreviews.PullRequest?
    @State private var failure: String?
    @State private var actionFailure: String?

    /// How long a preview's app stays awake unasked (ADR 0066): 0 is the default, 30 minutes.
    private static let sleep = [(15, "15 minutes"), (0, "30 minutes"), (60, "1 hour"), (240, "4 hours"), (-1, "Never")]
    private static let limits = [1, 2, 3, 5, 10, 20]

    private var path: String { "/projects/\(context.project.id.uuidString)/previews" }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ProjSectionHeader(title: "Pull Request Previews",
                              info: "Each open pull request gets an environment of its own, running its branch with empty databases and its own domains. It is deleted when the pull request is closed.")
            if let d = data {
                content(d)
            } else if let failure {
                LoadableView(state: Loadable<Int>.failed(failure), retry: load) { _ in EmptyView() }
            } else {
                OldSkeletonRows(rows: 3)
            }
        }
        .task {
            await loadGitHub()
            while !Task.isCancelled {
                await load()
                await LiveChanges.wait(live, seconds: 15, project: context.project.id)
            }
        }
        .alert("Not changed", isPresented: Binding(present: $actionFailure)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionFailure ?? "")
        }
        .confirmationDialog("Turn Previews Off?", isPresented: $turningOff, titleVisibility: .visible) {
            Button("Turn Off and Delete", role: .destructive) { change { $0.enabled = false } }
        } message: {
            let live = data?.previews.filter { $0.state == "active" }.count ?? 0
            Text("\(live == 1 ? "The open preview is" : "The \(live) open previews are") deleted with their data. Pull requests get new ones if previews are turned on again.")
        }
        .confirmationDialog(approving.map { $0.state == "approval" ? "Run the new commit of #\($0.number)?" : "Run #\($0.number) from \($0.author)’s fork?" } ?? "",
                            isPresented: Binding(present: $approving), titleVisibility: .visible, presenting: approving) { p in
            Button(p.state == "approval" ? "Run New Commit" : "Run Preview") { Task { await approve(p) } }
            if let url = URL(string: p.url) { Link("Read #\(p.number)’s changes", destination: url) }
        } message: { p in
            Text("Commit \(p.headSha.prefix(7)) runs with a copy of \(data?.base?.name ?? "production")'s variables, except sealed ones. Read its changes first; later commits wait for your approval again.")
        }
    }

    @ViewBuilder
    private func content(_ d: ProjPreviews) -> some View {
        let settings = pending ?? d.settings
        let hasRepo = !d.repos.isEmpty
        let readable = !hasRepo || d.repos.count > (d.unread?.count ?? 0)
        let githubReady = (github?.configured == true || github?.staticToken == true || d.github.token) && readable
        let ready = githubReady && hasRepo
        let live = d.previews.filter { $0.state == "active" }.count
        // GitHub repositories whose account the app is not installed on.
        let owners = Set(d.repos.filter { !$0.contains("://") }.compactMap { $0.split(separator: "/").first.map(String.init) })
        let uninstalled = github?.configured == true
            ? owners.filter { o in !(github?.installations ?? []).contains { $0.account.lowercased() == o.lowercased() } }.sorted() : []
        VStack(alignment: .leading, spacing: 24) {
            if !ready { setup(d, githubReady: githubReady, hasRepo: hasRepo) }
            CardList {
                ToggleRow(label: "Preview every pull request",
                          detail: ready || settings.enabled ? "A pull request from a fork runs only once a project admin approves its commit."
                              : "Available once the steps above are done.",
                          isOn: Binding(get: { settings.enabled }, set: { on in
                              if !on, live > 0 { turningOff = true } else { change { $0.enabled = on } }
                          }),
                          disabled: pending != nil || (!ready && !settings.enabled))
                if settings.enabled {
                    PickerRow(label: "Copy from", detail: "Its settings and variables; never its data.",
                              selection: Binding(get: { settings.baseEnvironmentId ?? d.base?.id }, set: { id in change { $0.baseEnvironmentId = id } }),
                              options: environments.filter { $0.preview == nil }.map { (Optional($0.id), $0.name) })
                    PickerRow(label: "At most", detail: "Each runs every service of the project.",
                              selection: Binding(get: { settings.limit ?? 5 }, set: { n in change { $0.limit = n } }),
                              options: Self.limits.map { ($0, "\($0) \($0 == 1 ? "preview" : "previews") at once") })
                    PickerRow(label: "Sleep after", detail: "Apps with a domain, unasked for that long. The next visit wakes them.",
                              selection: Binding(get: { settings.sleepMinutes ?? 0 }, set: { n in change { $0.sleepMinutes = n } }),
                              options: Self.sleep)
                }
            }
            if ready, let unread = d.unread, !unread.isEmpty {
                warning("Servera cannot read the pull or merge requests of \(unread.map(ProjRepoRef.label).joined(separator: ", ")): connect its Git server in Settings → Git and give it to this workspace.")
            }
            if ready, !uninstalled.isEmpty, let install = github?.installUrl, let url = URL(string: install) {
                VStack(alignment: .leading, spacing: 6) {
                    warning("The GitHub App is not installed on \(uninstalled.joined(separator: ", ")): Servera cannot build its private repositories, and looks at pull requests only every five minutes.")
                    Link("Install It", destination: url).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.warning).padding(.leading, 26)
                }
            }
            if settings.enabled, ready {
                watching(d)
                pullRequests(d)
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.ui.subheadline).foregroundStyle(Theme.warning)
    }

    /// What previews need before they can be turned on, as steps to take in order.
    private func setup(_ d: ProjPreviews, githubReady: Bool, hasRepo: Bool) -> some View {
        let base = d.base?.name ?? "the base environment"
        let connectable = d.apps.filter { $0.source != "repo" }
        let unread = d.unread ?? []
        return PaneSection("Previews need two things") {
            CardList {
                step(done: githubReady, pending: !githubLoaded, title: "A Git server connected",
                     text: githubReady ? "Servera can read pull requests and clone their branches."
                         : !unread.isEmpty ? "Servera cannot read the pull or merge requests of \(unread.map(ProjRepoRef.label).joined(separator: ", ")): connect its Git server and give it to this workspace."
                         : "GitHub, GitLab, Gitea or Forgejo, so Servera sees pull and merge requests, clones their branches and shows the preview on each one.") {
                    if !githubReady {
                        Text(session.isAdmin ? "Connect one in the installation's Settings → Git." : "Ask the installation's owner (Settings → Git).")
                            .font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                    }
                }
                step(done: hasRepo, title: "A service in \(base) built from a repository",
                     text: hasRepo ? "Pull requests to \(d.repos.map(ProjRepoRef.label).joined(separator: ", ")) get previews."
                         : !connectable.isEmpty ? "A pull request's branch runs in place of the branch this service builds. Connect one to its repository:"
                         : "The project has no app yet: add one from a Git repository, then come back.") {
                    if !hasRepo {
                        ForEach(connectable) { a in
                            VStack(alignment: .leading, spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(a.name).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                                    Text(a.source == "image" ? "runs an image" : "no source yet").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                                }
                                SmallButton(title: "Connect Repository") { open(serviceID: a.id, environmentID: d.base?.id, tab: .settings) }
                            }
                        }
                        if connectable.isEmpty {
                            SmallButton(title: "Open the Project") { open(serviceID: nil, environmentID: d.base?.id, tab: nil) }
                        }
                    }
                }
            }
        }
    }

    private func step<Extra: View>(done: Bool, pending: Bool = false, title: String, text: String, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Theme.success : Theme.fgSubtle)
                .symbolEffect(.pulse, isActive: pending)
                .accessibilityLabel(done ? "Done" : "To do")
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.ui.subheadline.weight(.medium)).foregroundStyle(done ? Theme.fgMuted : Theme.fg)
                Text(text).font(.ui.caption).foregroundStyle(Theme.fgSubtle).fixedSize(horizontal: false, vertical: true)
                extra()
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    /// Which repositories are watched, and how their Git server's news reaches Servera.
    private func watching(_ d: ProjPreviews) -> some View {
        let onGitHub = d.repos.contains { !$0.contains("://") }
        let how = !onGitHub ? "Servera looks every minute, and at once when the Git server can tell it."
            : d.github.webhooks && d.github.token ? "GitHub tells Servera at once, and Servera looks every minute too."
            : d.github.token ? "Servera looks every minute: GitHub cannot reach this installation to tell it."
            : d.github.app ? "Servera looks every five minutes (see above)."
            : "Servera looks every five minutes: without the GitHub App (Settings → Git), GitHub allows 60 requests an hour."
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.branch").font(.ui.footnote).foregroundStyle(Theme.fgMuted).padding(.top, 2)
            Group {
                if d.repos.isEmpty {
                    Text("No service in \(d.base?.name ?? "the base environment") builds from a repository, so there are no pull requests to preview.")
                        .foregroundStyle(Theme.warning)
                } else {
                    Text("Watching pull requests to \(Text(d.repos.map(ProjRepoRef.label).joined(separator: ", ")).fontWeight(.medium).foregroundStyle(Theme.fg)) aimed at the branch \(d.base?.name ?? "") deploys. \(how)")
                        .foregroundStyle(Theme.fgMuted)
                }
            }
            .font(.ui.subheadline)
            Spacer(minLength: 8)
            SmallButton(title: "Check Now", systemImage: "arrow.clockwise", busy: syncing) { Task { await sync() } }
        }
    }

    private static let state: [String: (String, ProjTone)] = [
        "active": ("Preview", .success), "waiting": ("Waiting for a Slot", .warning), "fork": ("From a Fork", .neutral),
        "approval": ("New Commit", .warning), "dismissed": ("Dismissed", .neutral),
    ]

    @ViewBuilder
    private func pullRequests(_ d: ProjPreviews) -> some View {
        let admin = session.isWorkspaceAdmin
        CardList {
            if d.previews.isEmpty {
                ProjEmpty(text: "No open pull requests. One opened to a branch this project builds gets its preview within a minute.")
            }
            ForEach(d.previews) { p in
                let st = Self.state[p.state] ?? (p.state, .neutral)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "arrow.triangle.pull").font(.ui.footnote).foregroundStyle(Theme.fgMuted).padding(.top, 3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(Text("#\(p.number)").foregroundStyle(Theme.fgMuted)) \(p.title)").font(.ui.body.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                            Text("\(Text(p.headRef).monospaced()) → \(Text(p.baseRef).monospaced()) · \(p.author) · \(projRelative(p.updatedAt))")
                                .font(.ui.caption).foregroundStyle(Theme.fgSubtle).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        ProjTag(text: st.0, tone: st.1 == .neutral ? nil : st.1)
                    }
                    HStack(spacing: 8) {
                        if admin, p.state == "fork" || p.state == "approval" {
                            SmallButton(title: p.state == "fork" ? "Run Preview…" : "Run New Commit…") { approving = p }
                        }
                        if p.state == "active" || p.state == "approval", let env = p.environmentId {
                            SmallButton(title: "Open") { open(serviceID: nil, environmentID: env, tab: nil) }
                        }
                        Spacer()
                        if let url = URL(string: p.url) {
                            Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                                .foregroundStyle(Theme.fgMuted)
                                .accessibilityLabel("Open #\(p.number) where it is reviewed")
                        }
                    }
                    .padding(.leading, 24)
                }
                .padding(14)
            }
        }
    }

    private func open(serviceID: UUID?, environmentID: UUID?, tab: PanelTab?) {
        model.open(Destination(installationID: context.installation.id, projectID: context.project.id,
                               environmentID: environmentID, serviceID: serviceID, tab: tab))
    }

    private func load() async {
        do {
            data = try await context.client.get(path)
            failure = nil
        } catch {
            if data == nil { failure = error.localizedDescription }
        }
    }

    private func loadGitHub() async {
        github = try? await context.client.get("/github")
        githubLoaded = true
    }

    /// What was chosen shows at once; the server's answer follows.
    private func change(_ edit: (inout ProjPreviews.Settings) -> Void) {
        guard let d = data else { return }
        var next = pending ?? d.settings
        edit(&next)
        pending = next
        Task {
            defer { pending = nil }
            do {
                data = try await context.client.call("PUT", path, body: next)
                await reload()
            } catch {
                actionFailure = error.localizedDescription
            }
        }
    }

    private func sync() async {
        syncing = true
        defer { syncing = false }
        if let fresh: ProjPreviews = try? await context.client.call("POST", path + "/sync", body: Empty()) { data = fresh }
        await reload()
    }

    private func approve(_ p: ProjPreviews.PullRequest) async {
        struct Payload: Encodable, Sendable { let sha: String }
        do {
            data = try await context.client.call("POST", "\(path)/\(p.id.uuidString)/approve", body: Payload(sha: p.headSha))
            await reload()
        } catch {
            actionFailure = error.localizedDescription
        }
    }
}

/// Repository addresses as the API takes them (lib/github.ts).
enum ProjRepoRef {
    /// owner/name, the way a GitHub repository is written.
    private static let github = #"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})/[A-Za-z0-9._-]{1,100}$"#
    private static let url = #"^https?://[^/\s?#]+/[^\s?#]+/[^\s?#]+$"#

    /// owner/name for GitHub (from what may be its address), any other server's repository by its address.
    static func name(_ repo: String) -> String {
        var r = repo.trimmingCharacters(in: .whitespaces)
        while r.hasSuffix("/") { r.removeLast() }
        if let range = r.range(of: #"^https://(www\.)?github\.com/"#, options: [.regularExpression, .caseInsensitive]) {
            r.removeSubrange(range)
            if r.hasSuffix(".git") { r.removeLast(4) }
        }
        return r
    }

    static func isRef(_ repo: String) -> Bool {
        let r = name(repo)
        return r.range(of: github, options: .regularExpression) != nil || r.range(of: url, options: .regularExpression) != nil
    }

    /// How a repository reads: owner/name on GitHub, host/path elsewhere.
    static func label(_ repo: String) -> String {
        var r = name(repo).replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
        if r.hasSuffix(".git") { r.removeLast(4) }
        return r
    }

    static func same(_ a: String, _ b: String) -> Bool { name(a).lowercased() == name(b).lowercased() }
}
