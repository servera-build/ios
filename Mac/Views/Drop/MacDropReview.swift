import SwiftUI

/// What a dropped folder will become, before anything is created (ADR 0083): the services and how
/// each is built, what stays on the Mac, and Deploy. Once started, the same card shows each step.
struct MacDropReview: View {
    let installation: Installation
    let item: MacDropReviewItem
    let close: () -> Void
    let done: (HomeCreated) -> Void
    @State private var plan: DropPlan
    @State private var name: String
    @State private var keepVariables = true
    @State private var run: DropRun?
    /// The values typed for what the apps read, by service id and key; the Compose file's by key.
    @State private var values: [String: [String: String]] = [:]
    @State private var composeValues: [String: String] = [:]
    /// The databases offered that the person keeps, by template.
    @State private var databases: Set<String>
    /// The repository the folder is a clone of, when this installation can build from it, and
    /// whether to build from it rather than upload the files.
    @State private var repo: DropRepo?
    @State private var useRepo = true
    /// The repositories were asked for: until then the source is not known.
    @State private var repoChecked = false
    private var fromRepo: Bool { useRepo && repo != nil }
    @Environment(Session.self) private var session

    init(installation: Installation, item: MacDropReviewItem, close: @escaping () -> Void, done: @escaping (HomeCreated) -> Void) {
        self.installation = installation
        self.item = item
        self.close = close
        self.done = done
        _plan = State(initialValue: item.plan)
        _name = State(initialValue: item.plan.name)
        _databases = State(initialValue: Set(item.plan.databases.map(\.template)))
    }

    private var tooLarge: Bool { plan.bytes > DropArchive.maxBytes }
    /// What a kept database fills: no field is asked for it.
    private func filled(_ service: String, _ key: String) -> Bool {
        plan.databases.contains { databases.contains($0.template) && $0.fills.contains { $0.service == service && $0.key == key } }
    }
    private var asked: [(DropPlan.Service, [DropPlan.Needed])] {
        plan.services.compactMap { s in
            let open = s.needed.filter { !filled(s.id, $0.key) }
            return open.isEmpty ? nil : (s, open)
        }
    }
    private var emptyCount: Int {
        let apps = asked.reduce(0) { n, pair in n + pair.1.filter { (values[pair.0.id]?[$0.key] ?? "").isEmpty }.count }
        return apps + plan.composeNeeded.filter { (composeValues[$0.key] ?? "").isEmpty }.count
    }
    private var variableCount: Int { plan.services.reduce(0) { $0 + $1.variables.count } }
    private var canDeploy: Bool {
        !plan.services.isEmpty && (fromRepo || !tooLarge) && (item.git == nil || repoChecked) && (!item.target.isNewProject || !name.trimmingCharacters(in: .whitespaces).isEmpty)
    }
    private var title: String {
        item.target.isNewProject ? "Deploy \(item.tree.name)" : "Add \(item.tree.name) to \(item.target.projectName ?? "the project")"
    }

    var body: some View {
        DSDialog(title: title, description: run == nil ? description : nil, size: .lg) {
            if let run {
                progress(run)
            } else {
                review
            }
        } footer: {
            footer
        }
        .task { await findRepo() }
        .onChange(of: run?.state) { _, state in
            guard state == .done, let run, let projectID = run.projectID else { return }
            done(HomeCreated(projectID: projectID, environmentID: run.environmentID))
        }
    }

    private var description: String {
        switch plan.kind {
        case .unclear: "How to run this is not clear."
        default:
            fromRepo
                ? "\(plan.kind.summary) · \(projPlural(plan.services.count, "service")) · from \(repo?.fullName ?? "the repository")"
                : "\(plan.kind.summary) · \(projPlural(plan.services.count, "service")) · \(DropFormat.bytes(plan.bytes)) to upload"
        }
    }

    // MARK: Review

    @ViewBuilder
    private var review: some View {
        VStack(alignment: .leading, spacing: 20) {
            if item.target.isNewProject {
                DSField(label: "Project") {
                    DSTextField("Name", text: $name)
                }
            }
            if let git = item.git, plan.kind != .unclear {
                source(git)
            }
            if plan.kind == .unclear {
                unclear
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(plan.kind == .compose ? "Built from this folder" : "Services")
                        .ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted)
                    CardList {
                        ForEach(plan.services) { s in serviceRow(s) }
                    }
                    if plan.kind == .compose {
                        Text("The Compose file's other services (databases, images) are created as an import from Compose creates them.")
                            .ds(DS.Text.caption).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if variableCount > 0 {
                CardList {
                    SetItemRow(title: "Variables from .env", detail: "\(projPlural(variableCount, "variable")), set on the services. The file itself is not uploaded.") {
                        EmptyView()
                    } trailing: {
                        Toggle("Variables from .env", isOn: $keepVariables).toggleStyle(.ds).labelsHidden()
                    }
                }
            }
            if !plan.databases.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Databases").ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted)
                    CardList {
                        ForEach(plan.databases) { d in
                            let what = d.fills.map(\.key)
                            SetItemRow(title: "Add \(d.name)",
                                       detail: "For \(Array(Set(what)).sorted().joined(separator: ", ")): set to its address, nothing to type.") {
                                EmptyView()
                            } trailing: {
                                Toggle("Add \(d.name)", isOn: Binding(get: { databases.contains(d.template) },
                                                                       set: { if $0 { databases.insert(d.template) } else { databases.remove(d.template) } }))
                                    .toggleStyle(.ds).labelsHidden()
                            }
                        }
                    }
                }
            }
            if !asked.isEmpty || !plan.composeNeeded.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Needs values").ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted)
                    CardList {
                        ForEach(plan.composeNeeded) { n in
                            neededRow(n, value: Binding(get: { composeValues[n.key] ?? "" }, set: { composeValues[n.key] = $0 }))
                        }
                        ForEach(asked, id: \.0.id) { service, needed in
                            ForEach(needed) { n in
                                neededRow(n, service: asked.count > 1 ? service.name : nil,
                                          value: Binding(get: { values[service.id]?[n.key] ?? "" },
                                                         set: { values[service.id, default: [:]][n.key] = $0 }))
                            }
                        }
                    }
                    Text(emptyCount > 0 ? "\(projPlural(emptyCount, "variable")) left empty: not set now, and can be set later under Variables."
                                         : "Set on the services before their first deploy.")
                        .ds(DS.Text.caption).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !fromRepo, !plan.leftOutSecrets.isEmpty || !plan.leftOutDirs.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    DSIcon(.lock, size: 13).foregroundStyle(DS.fgSubtle).padding(.top, 2)
                    Text("Stays on this Mac: " + (plan.leftOutSecrets + plan.leftOutDirs).joined(separator: ", "))
                        .ds(DS.Text.caption).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(plan.warnings, id: \.self) { warning in
                note(warning, icon: .triangleExclamationPoint, tone: DS.warning)
            }
            if fromRepo {
                EmptyView()
            } else if tooLarge {
                note("\(DropFormat.bytes(plan.bytes)) to upload: more than the 1 GB an upload may be. Add what is not needed to a .serveraignore file.",
                     icon: .circleExclamationPoint, tone: DS.danger)
            } else if plan.bytes > 250 * 1024 * 1024 {
                note("\(DropFormat.bytes(plan.bytes)) to upload: this takes a while.", icon: .triangleExclamationPoint, tone: DS.warning)
            }
        }
    }

    /// Where the services build from: the repository the folder is a clone of, or its files.
    @ViewBuilder
    private func source(_ git: DropGit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Source").ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted)
            if !repoChecked {
                HStack(spacing: 8) {
                    DSSpinner(size: 12)
                    Text("Looking for \(git.path) on this installation…").ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                }
                .padding(.vertical, 4)
            } else if let repo {
                CardList {
                    choice(on: useRepo, title: "\(repo.fullName)\(git.branch.map { " · \($0)" } ?? "")", badge: "Recommended",
                           detail: "Built from the repository and deployed again on every push.") { useRepo = true }
                    choice(on: !useRepo, title: "The files on this Mac",
                           detail: "Uploaded as they are now; a new version is another drop.") { useRepo = false }
                }
                if useRepo, git.diverged {
                    note("This Mac's \(git.branch ?? "branch") is not where \(repo.fullName)'s is: what is deployed is the repository's, not these files. Changes not committed are not deployed either.",
                         icon: .triangleExclamationPoint, tone: DS.warning)
                } else if useRepo {
                    Text("Changes not committed or not pushed are not deployed.").ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                }
            } else {
                note("\(git.path) is not connected to this installation, so the files on this Mac are uploaded. Connect it in Settings to deploy on every push.",
                     icon: .circleExclamationPoint, tone: DS.fgMuted)
            }
        }
    }

    private func choice(on: Bool, title: String, badge: String? = nil, detail: String, select: @escaping () -> Void) -> some View {
        Button(action: select) {
            HStack(alignment: .top, spacing: 12) {
                Circle().strokeBorder(on ? DS.accent : DS.borderStrong, lineWidth: on ? 5 : 1).frame(width: 16, height: 16).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title).ds(DS.Text.body, .medium).foregroundStyle(DS.fg).lineLimit(1)
                        if let badge { DSBadge(badge, tone: .success) }
                    }
                    Text(detail).ds(DS.Text.caption).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The repositories this installation can build from, for the one the folder is a clone of.
    private func findRepo() async {
        defer { withAnimation(.dsSoft(DS.Motion.slideIn)) { repoChecked = true } }
        guard let git = item.git, let workspace = item.target.workspaceID ?? session.workspace?.id else { return }
        let repos: [DropRepo]? = try? await installation.client().get("/git/repos", query: ["workspace": workspace.uuidString])
        repo = repos?.first { r in [r.htmlUrl, r.cloneUrl].compactMap { $0 }.contains { git.matches($0) } }
    }

    /// A variable asked for: its name and where it was found, and the field for its value.
    private func neededRow(_ n: DropPlan.Needed, service: String? = nil, value: Binding<String>) -> some View {
        let secret = ["SECRET", "TOKEN", "PASSWORD", "KEY", "PRIVATE"].contains { n.key.uppercased().contains($0) }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(n.key).ds(DS.Text.body, .medium, design: .mono).foregroundStyle(DS.fg).lineLimit(1)
                Text([service, n.source].compactMap { $0 }.joined(separator: " · ")).ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
            }
            Spacer(minLength: 12)
            DSTextField(secret ? "Value" : (n.hint ?? "Value"), text: value, secure: secret, mono: true)
                .frame(width: 260)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func serviceRow(_ s: DropPlan.Service) -> some View {
        var parts: [String] = []
        if fromRepo {
            parts.append(s.dir.isEmpty ? "The repository's root" : s.dir)
        } else if let root = s.rootDir {
            parts.append("\(root), in the whole workspace")
        } else {
            parts.append(s.dir.isEmpty ? "The whole folder" : s.dir)
        }
        if s.builder == "static" { parts.append(s.staticDir.map { "serves \($0)" } ?? "served as it is") }
        if let dockerfile = s.dockerfile { parts.append(dockerfile) }
        if !fromRepo { parts.append(DropFormat.bytes(s.bytes)) }
        return SetItemRow(title: s.name, detail: parts.joined(separator: " · ")) {
            DSIcon(s.builder == "static" ? .globe : s.stack == "Dockerfile" ? .package : .box, size: 18)
                .foregroundStyle(DS.fgMuted).frame(width: 24)
        } trailing: {
            DSBadge(s.stack, tone: .info)
        }
    }

    @ViewBuilder
    private var unclear: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No Dockerfile, no app Railpack builds (package.json, index.php, main.py, go.mod and the like) and no index.html to serve.")
                .ds(DS.Text.body).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
            if let dir = plan.staticFallback {
                CardList {
                    SetItemRow(title: "Serve it as a static site", detail: "The HTML in \(dir.isEmpty ? "the folder" : dir), as files.") {
                        DSIcon(.globe, size: 18).foregroundStyle(DS.fgMuted).frame(width: 24)
                    } trailing: {
                        DSButton("Use This", size: .sm) {
                            withAnimation(.dsSoft(DS.Motion.slideIn)) { plan = DropPlanner.asStatic(plan, tree: item.tree, dir: dir) }
                        }
                    }
                }
            }
        }
    }

    private func note(_ text: String, icon: DSIcons, tone: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            DSIcon(icon, size: 13).padding(.top, 2)
            Text(text).ds(DS.Text.caption).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tone)
    }

    // MARK: Running

    private func progress(_ run: DropRun) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CardList {
                ForEach(run.lines) { line in
                    HStack(alignment: .center, spacing: 12) {
                        mark(line.phase).frame(width: 18)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(line.title).ds(DS.Text.body, .medium).foregroundStyle(line.phase == .waiting ? DS.fgSubtle : DS.fg)
                            if let detail = line.detail {
                                Text(detail).ds(DS.Text.caption).foregroundStyle(line.phase == .failed ? DS.danger : DS.fgMuted)
                                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                            }
                            if let p = line.progress, line.phase == .working {
                                ProgressView(value: max(0, min(1, p))).progressViewStyle(.linear).tint(DS.fg).frame(maxWidth: 280)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
            }
            if run.state == .failed, let failure = run.failure {
                note("Stopped: \(failure) What was created so far stays; Retry carries on from here.", icon: .circleExclamationPoint, tone: DS.danger)
            }
        }
    }

    @ViewBuilder
    private func mark(_ phase: DropRun.Line.Phase) -> some View {
        switch phase {
        case .waiting: Circle().strokeBorder(DS.borderStrong, lineWidth: 1.5).frame(width: 14, height: 14)
        case .working: DSSpinner(size: 14)
        case .done: DSIcon(.circleCheck, size: 16).foregroundStyle(DS.success)
        case .failed: DSIcon(.circleExclamationPoint, size: 16).foregroundStyle(DS.danger)
        }
    }

    // MARK: Actions

    @ViewBuilder
    private var footer: some View {
        switch run?.state {
        case .running?, .done?:
            DSButton("Deploying…", variant: .primary, loading: true) {}
        case .failed?:
            DSButton("Close", variant: .ghost) { close() }
            DSButton("Retry", variant: .primary, icon: .rotateCcw) { run?.start() }.keyboardShortcut(.defaultAction)
        default:
            DSButton("Cancel", variant: .ghost) { close() }.keyboardShortcut(.cancelAction)
            DSButton("Deploy", variant: .primary) { deploy() }
                .keyboardShortcut(.defaultAction)
                .disabled(!canDeploy)
        }
    }

    private func deploy() {
        guard canDeploy else { return }
        let chosen = plan.databases.filter { databases.contains($0.template) }
        var kept: [String: [DropPlan.Variable]] = [:]
        for s in plan.services {
            var list = keepVariables ? s.variables : []
            func put(_ key: String, _ value: String) {
                list.removeAll { $0.key == key }
                list.append(.init(key: key, value: value))
            }
            for (key, value) in values[s.id] ?? [:] where !value.isEmpty && !filled(s.id, key) { put(key, value) }
            for d in chosen { for f in d.fills where f.service == s.id { put(f.key, d.reference) } }
            kept[s.id] = list
        }
        let projectName = DropPlanner.slug(name.isEmpty ? plan.name : name)
        let started = DropRun(client: installation.client(), tree: item.tree, plan: plan, target: item.target,
                              projectName: projectName, variables: kept, databases: chosen,
                              composeValues: composeValues.filter { !$0.value.isEmpty },
                              repo: useRepo ? repo.map { ($0.source, $0.fullName, item.git?.branch ?? $0.defaultBranch) } : nil)
        withAnimation(.dsSoft(DS.Motion.slideIn)) { run = started }
        started.start()
    }
}
