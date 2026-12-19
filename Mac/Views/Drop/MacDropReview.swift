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

    init(installation: Installation, item: MacDropReviewItem, close: @escaping () -> Void, done: @escaping (HomeCreated) -> Void) {
        self.installation = installation
        self.item = item
        self.close = close
        self.done = done
        _plan = State(initialValue: item.plan)
        _name = State(initialValue: item.plan.name)
    }

    private var tooLarge: Bool { plan.bytes > DropArchive.maxBytes }
    private var variableCount: Int { plan.services.reduce(0) { $0 + $1.variables.count } }
    private var canDeploy: Bool {
        !plan.services.isEmpty && !tooLarge && (!item.target.isNewProject || !name.trimmingCharacters(in: .whitespaces).isEmpty)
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
        .onChange(of: run?.state) { _, state in
            guard state == .done, let run, let projectID = run.projectID else { return }
            done(HomeCreated(projectID: projectID, environmentID: run.environmentID))
        }
    }

    private var description: String {
        switch plan.kind {
        case .unclear: "How to run this is not clear."
        default:
            "\(plan.kind.summary) · \(projPlural(plan.services.count, "service")) · \(DropFormat.bytes(plan.bytes)) to upload"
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
            if !plan.leftOutSecrets.isEmpty || !plan.leftOutDirs.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    DSIcon(.lock, size: 13).foregroundStyle(DS.fgSubtle).padding(.top, 2)
                    Text("Stays on this Mac: " + (plan.leftOutSecrets + plan.leftOutDirs).joined(separator: ", "))
                        .ds(DS.Text.caption).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(plan.warnings, id: \.self) { warning in
                note(warning, icon: .triangleExclamationPoint, tone: DS.warning)
            }
            if tooLarge {
                note("\(DropFormat.bytes(plan.bytes)) to upload: more than the 1 GB an upload may be. Add what is not needed to a .serveraignore file.",
                     icon: .circleExclamationPoint, tone: DS.danger)
            } else if plan.bytes > 250 * 1024 * 1024 {
                note("\(DropFormat.bytes(plan.bytes)) to upload: this takes a while.", icon: .triangleExclamationPoint, tone: DS.warning)
            }
        }
    }

    private func serviceRow(_ s: DropPlan.Service) -> some View {
        var parts: [String] = []
        if let root = s.rootDir {
            parts.append("\(root), in the whole workspace")
        } else {
            parts.append(s.dir.isEmpty ? "The whole folder" : s.dir)
        }
        if s.builder == "static" { parts.append(s.staticDir.map { "serves \($0)" } ?? "served as it is") }
        if let dockerfile = s.dockerfile { parts.append(dockerfile) }
        parts.append(DropFormat.bytes(s.bytes))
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
            Text("No Dockerfile, package.json, requirements.txt, go.mod or other app this knows, and no index.html to serve.")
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
        let kept = Dictionary(plan.services.map { ($0.id, keepVariables ? $0.variables : []) }, uniquingKeysWith: { a, _ in a })
        let projectName = DropPlanner.slug(name.isEmpty ? plan.name : name)
        let started = DropRun(client: installation.client(), tree: item.tree, plan: plan, target: item.target,
                              projectName: projectName, variables: kept)
        withAnimation(.dsSoft(DS.Motion.slideIn)) { run = started }
        started.start()
    }
}
