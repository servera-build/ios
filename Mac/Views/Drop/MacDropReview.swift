import SwiftUI

/// What a dropped folder will become (ADR 0083): the things it makes, the one or two that are the
/// person's to decide, and Deploy. The same rows then say how far each has come.
struct MacDropReview: View {
    let installation: Installation
    let item: MacDropReviewItem
    /// It is making them: it stays open until it is done or stopped.
    @Binding var working: Bool
    let done: (DropRun) -> Void
    @State private var plan: DropPlan
    @State private var name: String
    @State private var keepsVariables = true
    @State private var run: DropRun?
    /// The values typed for what the apps read, by service id and key; the Compose file's by key.
    @State private var values: [String: [String: String]] = [:]
    @State private var composeValues: [String: String] = [:]
    /// The offered databases that are kept, by template.
    @State private var databases: Set<String>
    /// The repository the folder is a clone of, when this installation can build from it.
    @State private var repo: DropRepo?
    @State private var usesRepo = true
    /// Until the repositories were read the source is not known.
    @State private var looked: Bool
    @State private var options = false
    /// What the Compose file brings besides what is built from the folder.
    @State private var images: [AddComposePreview.Plan.Service] = []
    /// Why the Compose file cannot be read.
    @State private var unread: String?
    @Environment(Session.self) private var session

    init(installation: Installation, item: MacDropReviewItem, working: Binding<Bool>, done: @escaping (DropRun) -> Void) {
        self.installation = installation
        self.item = item
        _working = working
        self.done = done
        _plan = State(initialValue: item.plan)
        _name = State(initialValue: item.plan.name)
        _looked = State(initialValue: item.git == nil)
        _databases = State(initialValue: Set(item.plan.databases.map(\.template)))
    }

    private var fromRepo: Bool { usesRepo && repo != nil }
    private var tooLarge: Bool { !fromRepo && plan.bytes > DropArchive.maxBytes }
    private var canDeploy: Bool { (!plan.services.isEmpty || !images.isEmpty) && unread == nil && !tooLarge && looked && (!item.target.isNewProject || !name.trimmed.isEmpty) }
    private var variables: Int { plan.services.reduce(0) { $0 + $1.variables.count } }

    var body: some View {
        if plan.kind == .unclear {
            unclear
        } else {
            DialogFrame(item.target.projectName.map { "Add to \($0)" } ?? "Deploy \(item.tree.name)") {
                VStack(alignment: .leading, spacing: 16) {
                    Pane {
                        ForEach(plan.services) { thing($0) }
                        ForEach(images, id: \.name) { image($0) }
                        // A file of images only has nothing to show until the server has read it.
                        if plan.services.isEmpty, images.isEmpty {
                            Row("Compose File", lead: mark(.file)) { if unread == nil { Spinner(size: 16).foregroundStyle(.fgMuted) } }
                        }
                        ForEach(plan.databases) { database($0) }
                        if run == nil { source }
                    }
                    if run == nil {
                        needed
                        if options { more.transition(.opacity) }
                        warnings
                    }
                    if let failure = run?.failure, run?.state == .failed { say(failure, .danger) }
                }
                .disabled(working)
            } footer: {
                footer
            }
            .task { await look() }
            .task { await readImages() }
            .onChange(of: run?.state) { _, state in
                working = state == .running || state == .done
                if state == .done, let run { done(run) }
            }
        }
    }

    // MARK: What it becomes

    private func thing(_ service: DropPlan.Service) -> some View {
        Row(service.name, lead: mark(service.builder == "static" ? .globe : service.stack == "Dockerfile" ? .container : .box)) {
            end(service.id) { Text(service.stack).type(.body).foregroundStyle(.fgMuted) }
        }
    }

    private func image(_ service: AddComposePreview.Plan.Service) -> some View {
        Row(service.name, lead: logo(service.database)) { end("compose") { EmptyView() } }
    }

    private func database(_ database: DropPlan.Database) -> some View {
        Group {
            if run == nil || databases.contains(database.template) {
                Row(database.name, lead: logo(database.template)) {
                    end("db:\(database.template)") {
                        Toggle(isOn: Binding { databases.contains(database.template) } set: { on in
                            withAnimation(.panel) { if on { databases.insert(database.template) } else { databases.remove(database.template) } }
                        }) { EmptyView() }
                        .toggleStyle(.design)
                        .accessibilityLabel("Add \(database.name)")
                    }
                }
            }
        }
    }

    /// Where it is built from: only a question when the folder is a clone of a repository that is connected.
    @ViewBuilder
    private var source: some View {
        if let repo {
            Row("Source", lead: mark(.gitBranch), note: usesRepo && item.git?.diverged == true ? "What is on this Mac differs from \(repo.fullName)" : nil, tone: .warning) {
                PickerButton("Source", selection: $usesRepo, options: [(true, repo.fullName), (false, "This folder")])
            }
        }
    }

    private func mark(_ icon: Icons) -> some View { Icon(icon, size: 20).foregroundStyle(.fgMuted).frame(width: 24) }

    private func logo(_ database: String?) -> some View {
        ZStack {
            if let database {
                ServiceIcon(kind: "database", template: database, icon: database, sourceType: nil, repo: nil, image: nil, size: 20)
            } else {
                Image("logo-docker").resizable().scaledToFit()
            }
        }
        .frame(width: 24, height: 20)
    }

    // MARK: How far it is

    /// What stands at a row's end: before, what it is or its switch; then how far it has come.
    @ViewBuilder
    private func end(_ id: String, @ViewBuilder before: () -> some View) -> some View {
        if let run {
            switch run.phase(of: id) {
            case .waiting: EmptyView()
            case .working:
                HStack(spacing: 10) {
                    if let part = run.progress(of: id) {
                        Text(part.formatted(.percent.precision(.fractionLength(0)))).type(.body).monospacedDigit().foregroundStyle(.fgMuted)
                    }
                    Spinner(size: 16).foregroundStyle(.fgMuted)
                }
            case .done: DrawnCheck(size: 18).foregroundStyle(.success)
            case .failed: Icon(.circleAlert, size: 18).foregroundStyle(.danger)
            }
        } else {
            before()
        }
    }

    // MARK: What is asked

    /// A database that is kept fills it: nothing is asked for it.
    private func filled(_ service: String, _ key: String) -> Bool {
        plan.databases.contains { databases.contains($0.template) && $0.fills.contains { $0.service == service && $0.key == key } }
    }

    @ViewBuilder
    private var needed: some View {
        let asked = plan.services.map { service in (service, service.needed.filter { !filled(service.id, $0.key) }) }.filter { !$0.1.isEmpty }
        if !asked.isEmpty || !plan.composeNeeded.isEmpty {
            VStack(spacing: 12) {
                ForEach(plan.composeNeeded) { n in value(n, nil, Binding { composeValues[n.key] ?? "" } set: { composeValues[n.key] = $0 }) }
                ForEach(asked, id: \.0.id) { service, list in
                    ForEach(list) { n in
                        value(n, asked.count > 1 ? service.name : nil, Binding { values[service.id]?[n.key] ?? "" } set: { values[service.id, default: [:]][n.key] = $0 })
                    }
                }
            }
        }
    }

    private func value(_ needed: DropPlan.Needed, _ service: String?, _ text: Binding<String>) -> some View {
        let secret = ["SECRET", "TOKEN", "PASSWORD", "KEY", "PRIVATE"].contains { needed.key.uppercased().contains($0) }
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                Text(needed.key).type(.caption, mono: true).foregroundStyle(.fg)
                if let service { Text(service).type(.caption).foregroundStyle(.fgSubtle) }
            }
            .lineLimit(1).truncationMode(.middle)
            .frame(width: 208, alignment: .leading)
            if secret { Field(needed.key, text: text, prompt: "Later", mono: true, secure: true, submit: deploy) } else {
                CodeLine(label: needed.key, text: text, lang: .value, prompt: needed.hint ?? "Later", onSubmit: deploy)
            }
        }
        .padding(.leading, 20)
    }

    // MARK: The rest

    private var more: some View {
        VStack(alignment: .leading, spacing: 16) {
            if item.target.isNewProject {
                HStack(spacing: 16) {
                    Text("Project").type(.body, .medium).foregroundStyle(.fg).frame(width: 208, alignment: .leading)
                    Field("Project", text: $name, submit: deploy)
                }
                .padding(.leading, 20)
            }
            Pane {
                if variables > 0 { SwitchRow("\(variables) \(variables == 1 ? "variable" : "variables") from .env", isOn: $keepsVariables) }
                if let git = item.git, looked, repo == nil { Row("Repository", value: "\(git.path) is not connected") }
                if !fromRepo {
                    if plan.bytes > 0 { Row("Upload", value: Format.bytes(Double(plan.bytes))) }
                    let left = plan.leftOutSecrets + plan.leftOutDirs
                    if !left.isEmpty { Row("Stays on This Mac", value: left.joined(separator: ", ")) }
                }
            }
        }
    }

    @ViewBuilder
    private var warnings: some View {
        if let unread { say(unread, .danger) }
        ForEach(plan.warnings, id: \.self) { say($0, .warning) }
        if tooLarge { say("\(Format.bytes(Double(plan.bytes))) is more than the 1 GB a folder may have. Name what is not needed in a .serveraignore file.", .danger) }
    }

    private func say(_ text: String, _ ink: Ink) -> some View {
        Text(text).type(.body).lineSpacing(3).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20)
    }

    private var unclear: some View {
        DialogFrame("Nothing to run in \(item.tree.name)", text: "There is no app, no Dockerfile and no index.html in it.") { EmptyView() } footer: {
            if let folder = plan.staticFallback {
                Button("Serve Its Pages") { withAnimation(.panel) { plan = DropPlanner.asStatic(plan, tree: item.tree, dir: folder) } }.buttonStyle(.pill(.primary))
            }
        }
    }

    // MARK: Deploying

    @ViewBuilder
    private var footer: some View {
        if run?.state == .failed {
            Button("Try Again") { run?.start() }.buttonStyle(.pill(.primary)).keyboardShortcut(.defaultAction)
        } else {
            if run == nil, !options { Button("Options") { withAnimation(.panel) { options = true } }.buttonStyle(.pill(.ghost)) }
            Button(action: deploy) {
                HStack(spacing: 8) {
                    if working { Spinner(size: 14) }
                    Text(working ? "Deploying" : "Deploy")
                }
            }
            .buttonStyle(.pill(.primary))
            .environment(\.isWorking, working)
            .disabled(!canDeploy || working)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func deploy() {
        guard canDeploy, run == nil else { return }
        let chosen = plan.databases.filter { databases.contains($0.template) }
        var kept: [String: [DropPlan.Variable]] = [:]
        for service in plan.services {
            var list = keepsVariables ? service.variables : []
            func put(_ key: String, _ value: String) {
                list.removeAll { $0.key == key }
                list.append(.init(key: key, value: value))
            }
            for (key, value) in values[service.id] ?? [:] where !value.isEmpty && !filled(service.id, key) { put(key, value) }
            for database in chosen { for fill in database.fills where fill.service == service.id { put(fill.key, database.reference) } }
            kept[service.id] = list
        }
        let started = DropRun(client: installation.client(), tree: item.tree, plan: plan, target: item.target,
                              projectName: DropPlanner.slug(name.trimmed.isEmpty ? plan.name : name), variables: kept, databases: chosen,
                              composeValues: composeValues.filter { !$0.value.isEmpty },
                              repo: fromRepo ? repo.map { ($0.source, item.git?.branch ?? $0.defaultBranch) } : nil)
        withAnimation(.panel) { run = started; options = false }
        started.start()
    }

    // MARK: Reading

    /// The repositories this installation can build from, for the one the folder is a clone of.
    private func look() async {
        defer { withAnimation(.panel) { looked = true } }
        guard let git = item.git, let workspace = item.target.workspaceID ?? session.workspace?.id else { return }
        let repos: [DropRepo]? = try? await installation.client().get("/git/repos", query: ["workspace": workspace.uuidString])
        repo = repos?.first { r in [r.htmlUrl, r.cloneUrl].compactMap { $0 }.contains { git.matches($0) } }
    }

    private func readImages() async {
        guard let compose = plan.compose else { return }
        do {
            let read: AddComposePreview = try await installation.client().call("POST", "/compose/preview", body: AddComposeFile(content: compose))
            let own = Set(plan.services.map(\.name))
            withAnimation(.panel) { images = read.plan.services.filter { !own.contains($0.name) } }
        } catch { if !Task.isCancelled { withAnimation(.panel) { unread = error.localizedDescription } } }
    }
}
