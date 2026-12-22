import SwiftUI

/// Import from Railway as the window's page (ImportRailwayDialog.tsx, given the room a Mac has):
/// the three steps down the left as an assistant lists them, each step on the right with its
/// actions under it. Every environment of the project comes over by default: its services,
/// variables, domains and volumes, in a new project.
struct MacRailwayImportScreen: View {
    let installation: Installation
    let workspaceID: UUID?
    let onCreated: (HomeCreated) -> Void
    let back: () -> Void
    @State private var model: HomeNewProjectModel?

    var body: some View {
        ZStack {
            DS.bg
            if let model {
                MacRailwayImportPage(model: model, leave: back)
                    .toast(Binding(get: { model.toast }, set: { model.toast = $0 }))
            }
        }
        .macPageBar(title: "Import from Railway", back: back)
        .onAppear {
            if model == nil { model = HomeNewProjectModel(installation: installation, workspaceID: workspaceID, onCreated: onCreated) }
        }
    }
}

private struct MacRailwayImportPage: View {
    let model: HomeNewProjectModel
    let leave: () -> Void
    @State private var step = Step.token
    @State private var token = ""
    @State private var projects: [HomeRailwayProject] = []
    @State private var projectID = ""
    @State private var environmentIDs: Set<String> = []
    @State private var plan: HomeImportPlan?
    @State private var deploy = true
    @State private var copyData = false
    @State private var busy = false
    @State private var failure: String?

    enum Step: Int, CaseIterable {
        case token, project, review

        var title: String {
            switch self {
            case .token: "Token"
            case .project: "Project"
            case .review: "Review"
            }
        }

        var detail: String {
            switch self {
            case .token: "Let Servera read your Railway projects"
            case .project: "The project and its environments"
            case .review: "What the import makes"
            }
        }
    }

    private struct Request: Encodable, Sendable {
        let token: String
        let projectId: String
        let environmentIds: [String]
        var deploy: Bool?
        var copyData: Bool?
        var workspaceId: UUID?
    }

    private struct Result: Decodable, Sendable {
        struct Ref: Decodable, Sendable { let id: UUID }
        let project: Ref
        let environment: Ref
        let plan: HomeImportPlan
        let copyingData: [String]?
    }

    private var project: HomeRailwayProject? { projects.first { $0.id == projectID } }
    private var request: Request {
        // The environments in Railway's order, as the dashboard sends them.
        Request(token: token.trimmingCharacters(in: .whitespaces), projectId: projectID,
                environmentIds: (project?.environments ?? []).map(\.id).filter(environmentIDs.contains))
    }

    var body: some View {
        HStack(spacing: 0) {
            rail
                .frame(width: 260)
                .frame(maxHeight: .infinity, alignment: .top)
                .dsHairline(.trailing)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch step {
                        case .token: tokenStep
                        case .project: projectStep
                        case .review: reviewStep
                        }
                        if let failure { errorBox(failure) }
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(.horizontal, 40).padding(.vertical, 32)
                    .frame(maxWidth: .infinity)
                }
                .frame(minHeight: 0, maxHeight: .infinity)
                footer
            }
            .frame(minWidth: 0, maxWidth: .infinity)
        }
        .dsHairline(.top)
        .onChange(of: step) { failure = nil }
    }

    // MARK: The steps on the left

    private var rail: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                DSIcon(.download, size: 22).foregroundStyle(DS.fg)
                Text("Move a project from Railway").ds(DS.Text.lead, .semibold).foregroundStyle(DS.fg)
                Text("Its services, variables, domains and volumes, recreated in a new Servera project. Nothing changes on Railway.")
                    .ds(DS.Text.caption, leading: .relaxed).foregroundStyle(DS.fgMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 28)
            ForEach(Step.allCases, id: \.self) { s in
                stepRow(s, last: s == .review)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 28)
    }

    private func stepRow(_ s: Step, last: Bool) -> some View {
        let done = s.rawValue < step.rawValue
        let current = s == step
        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(current ? DS.accent : done ? DS.success.opacity(0.18) : .clear)
                    Circle().strokeBorder(current ? DS.accent : done ? DS.success.opacity(0.4) : DS.border, lineWidth: 1)
                    if done {
                        DSIcon(.check, size: 12, stroke: 2.5).foregroundStyle(DS.success)
                    } else {
                        Text("\(s.rawValue + 1)").ds(DS.Text.caption, .semibold, leading: .none)
                            .foregroundStyle(current ? DS.accentFg : DS.fgSubtle)
                    }
                }
                .frame(width: 24, height: 24)
                if !last { Rectangle().fill(DS.border).frame(width: 1, height: 28) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).ds(DS.Text.body, current ? .semibold : .medium).foregroundStyle(current || done ? DS.fg : DS.fgMuted)
                Text(s.detail).ds(DS.Text.caption).foregroundStyle(DS.fgSubtle).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 3)
        }
        .contentShape(.rect)
        // A step already done can be gone back to; one ahead waits for the steps before it.
        .onTapGesture { if done, !busy { withAnimation(.snappy) { step = s } } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    // MARK: Steps

    private var tokenStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Your Railway API token", detail: "Servera reads the projects the token can see, then the one you pick. Nothing is changed on Railway.")
            VStack(alignment: .leading, spacing: 6) {
                Text("Railway API token").ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted)
                DSTextField("", text: $token, secure: true, autofocus: true) { Task { await advance() } }
                    .accessibilityLabel("Railway API token")
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("Create an account or team token at")
                Button {
                    if let url = URL(string: "https://railway.com/account/tokens") { NSWorkspace.shared.open(url) }
                } label: {
                    HStack(spacing: 2) {
                        Text("railway.com/account/tokens").foregroundStyle(DS.fg)
                        DSIcon(.externalLink, size: 11).foregroundStyle(DS.fgMuted)
                    }
                }
                .buttonStyle(.plain)
            }
            .ds(DS.Text.caption)
            .foregroundStyle(DS.fgMuted)
            Text("Servera keeps it, encrypted, for the cutover (pausing the apps and copying the data a last time) and drops it when you finish the move.")
                .ds(DS.Text.caption, leading: .relaxed)
                .foregroundStyle(DS.fgSubtle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var projectStep: some View {
        heading("Which project", detail: "Every environment comes over by default, each with its own services, branches, variables and domains, as on Railway.")
        if projects.isEmpty {
            Text("This token has no access to any Railway project.")
                .ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                .frame(maxWidth: .infinity).padding(.vertical, 28)
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(DS.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
        } else {
            group("Project") {
                ForEach(Array(projects.enumerated()), id: \.element.id) { i, p in
                    let on = p.id == projectID
                    Button { select(p) } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle().strokeBorder(on ? DS.accent : DS.borderStrong, lineWidth: on ? 5 : 1)
                            }
                            .frame(width: 16, height: 16)
                            Text(p.name).ds(DS.Text.body, .medium).foregroundStyle(DS.fg).lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(homePlural(p.services, "service")) · \(homePlural(p.environments.count, "environment"))")
                                .ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        // The card's corners only where the row is the card's first or last.
                        .background {
                            if on {
                                let r = DS.Radius.card
                                UnevenRoundedRectangle(topLeadingRadius: i == 0 ? r : 0, bottomLeadingRadius: i == projects.count - 1 ? r : 0,
                                                       bottomTrailingRadius: i == projects.count - 1 ? r : 0, topTrailingRadius: i == 0 ? r : 0,
                                                       style: .continuous)
                                    .fill(DS.accent.opacity(0.06))
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .overlay(alignment: .top) { if i > 0 { DS.border.frame(height: 1) } }
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        if let project, !project.environments.isEmpty {
            let envs = project.environments.sorted { ($0.name == "production" ? 0 : 1) < ($1.name == "production" ? 0 : 1) }
            group("Environments") {
                ForEach(Array(envs.enumerated()), id: \.element.id) { i, e in
                    let on = environmentIDs.contains(e.id)
                    Button {
                        if on { environmentIDs.remove(e.id) } else { environmentIDs.insert(e.id) }
                    } label: {
                        HStack(spacing: 12) {
                            DSCheckboxMark(checked: on)
                            Text(e.name).ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
                            Spacer(minLength: 8)
                            if e.name == "production" { Text("Main environment").ds(DS.Text.caption).foregroundStyle(DS.fgMuted) }
                        }
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .top) { if i > 0 { DS.border.frame(height: 1) } }
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder
    private var reviewStep: some View {
        if let plan {
            let warnings = plan.environments.reduce(0) { $0 + $1.services.reduce(0) { $0 + $1.warnings.count } }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(plan.projectName).ds(DS.Text.title, .semibold).foregroundStyle(DS.fg)
                    if warnings > 0 { DSBadge(homePlural(warnings, "warning"), tone: .warning, icon: .triangleExclamationPoint) }
                }
                Text("\(homePlural(plan.environments.count, "environment")) · \(homePlural(plan.serviceCount, "service"))")
                    .ds(DS.Text.body).foregroundStyle(DS.fgMuted)
            }
            ForEach(Array(plan.environments.enumerated()), id: \.element.id) { i, e in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(e.name).ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg)
                        Text([homePlural(e.services.count, "service"),
                              e.sharedVariables.isEmpty ? nil : homePlural(e.sharedVariables.count, "shared variable"),
                              i == 0 && plan.environments.count > 1 ? "main environment" : nil].compactMap { $0 }.joined(separator: " · "))
                            .ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                    }
                    card {
                        ForEach(Array(e.services.enumerated()), id: \.element.id) { j, s in
                            serviceRow(s).overlay(alignment: .top) { if j > 0 { DS.border.frame(height: 1) } }
                        }
                    }
                }
            }
            if let domains = plan.domains, !domains.isEmpty { domainsSection(domains, multi: plan.environments.count > 1) }
            let checklist = plan.checklist + plan.environments.flatMap { e in e.checklist.map { plan.environments.count > 1 ? "\(e.name): \($0)" : $0 } }
            if !checklist.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        DSIcon(.listChecks, size: 14)
                        Text("After the import").ds(DS.Text.caption, .semibold)
                    }
                    .foregroundStyle(DS.fgMuted)
                    ForEach(checklist, id: \.self) { c in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•")
                            Text(c).fixedSize(horizontal: false, vertical: true)
                        }
                        .ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 12) {
                option("Deploy every service after the import, in every environment (databases first)", on: $deploy)
                if plan.environments.contains(where: { $0.services.contains(where: \.dataCopy) }) {
                    option("Copy the database data too (Postgres, MySQL, MariaDB, MongoDB, Redis)",
                           detail: "Servera opens a temporary TCP proxy on each Railway database, copies the data (Postgres and MongoDB over an encrypted connection, Redis by replication), and removes the proxy again. While it exists, the database is reachable from the internet (password protected). Progress shows in each database's deployment log.",
                           on: $copyData)
                }
            }
            .padding(.top, 4)
        }
    }

    private func serviceRow(_ s: HomeImportPlan.Service) -> some View {
        let src = s.config?.source
        let source: String = switch src?.type {
        case "repo": "\(src?.repo ?? "")\(src?.branch.map { " @ \($0)" } ?? "")\(src?.rootDir.map { " · \($0)" } ?? "")"
        case "image": src?.image ?? ""
        default: "No source"
        }
        let builder = src?.type == "repo" ? (s.config?.build?.builder.flatMap { $0.isEmpty ? nil : $0 } ?? "railpack") : nil
        return HStack(alignment: .top, spacing: 12) {
            ServiceIcon(kind: s.kind, template: s.template, icon: s.template, sourceType: src?.type, repo: src?.repo, image: src?.image, size: 22)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(s.name).ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
                    DSBadge(s.kind == "database" ? (s.template ?? "database") : "app")
                    if let builder { DSBadge(builder, tone: .info) }
                }
                if !source.isEmpty {
                    Text(source).ds(DS.Text.caption, design: .mono).foregroundStyle(DS.fgMuted).lineLimit(1).truncationMode(.middle).help(source)
                }
                HStack(spacing: 14) {
                    Text(homePlural(s.variables.count, "variable"))
                    if s.generateDomain {
                        HStack(spacing: 4) {
                            DSIcon(.globe, size: 12)
                            Text("Generated domain\(s.domainPort.map { " → :\($0)" } ?? "")")
                        }
                    }
                    ForEach(s.customDomains, id: \.self) { d in
                        HStack(spacing: 4) { DSIcon(.globe, size: 12); Text(d) }
                    }
                    if let mount = s.volumeMount {
                        HStack(spacing: 4) { DSIcon(.hardDrive, size: 12); Text(mount) }
                    }
                }
                .ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                .padding(.top, 2)
                ForEach(s.warnings, id: \.self) { w in
                    HStack(alignment: .top, spacing: 6) {
                        DSIcon(.triangleExclamationPoint, size: 12).padding(.top, 1)
                        Text(w).fixedSize(horizontal: false, vertical: true)
                    }
                    .ds(DS.Text.caption).foregroundStyle(DS.warning)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    /// The custom domains, where they point now and what happens to them. The import never changes
    /// DNS: Railway keeps serving them until the cutover, from the project's Moving from Railway panel.
    private func domainsSection(_ domains: [HomeImportPlan.Domain], multi: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Domains").ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg)
            Text("Each is added to Servera, and DNS stays as it is: Railway keeps serving them until you switch, from the project's Moving from Railway panel.")
                .ds(DS.Text.caption, leading: .relaxed).foregroundStyle(DS.fgMuted)
                .fixedSize(horizontal: false, vertical: true)
            card {
                ForEach(Array(domains.enumerated()), id: \.offset) { i, d in
                    let now = svcDNSState(d.state, provider: d.provider)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.hostname).ds(DS.Text.body, design: .mono).foregroundStyle(DS.fg).lineLimit(1)
                            Text("\(d.service)\(multi ? " · \(d.environment)" : "") · \(Text(now.label).foregroundStyle(tone(now.tone)))")
                                .ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                        }
                        Spacer(minLength: 8)
                        Text(d.cloudflare ? "Switched through Cloudflare"
                             : d.dnsHost == "Cloudflare" ? "On Cloudflare: connect it to switch for you" : "You change its record")
                            .ds(DS.Text.caption).foregroundStyle(DS.fgMuted).multilineTextAlignment(.trailing)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .overlay(alignment: .top) { if i > 0 { DS.border.frame(height: 1) } }
                }
            }
        }
    }

    // MARK: Parts

    private func heading(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).ds(DS.Text.title, .semibold).foregroundStyle(DS.fg)
            Text(detail).ds(DS.Text.body, leading: .relaxed).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted)
            card(content: content)
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
            .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
    }

    private func option(_ title: String, detail: String? = nil, on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            HStack(alignment: .top, spacing: 10) {
                DSCheckboxMark(checked: on.wrappedValue).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).ds(DS.Text.body).foregroundStyle(DS.fg).fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        Text(detail).ds(DS.Text.caption, leading: .relaxed).foregroundStyle(DS.fgMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }

    private func tone(_ t: SvcTone) -> Color {
        switch t {
        case .success: DS.success
        case .warning: DS.warning
        case .danger: DS.danger
        case .neutral: DS.fgMuted
        }
    }

    private func errorBox(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            DSIcon(.circleExclamationPoint, size: 14).padding(.top, 1)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .ds(DS.Text.caption, leading: .snug)
        .foregroundStyle(DS.danger)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.dangerSoft, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if step == .token {
                DSButton("Cancel", variant: .ghost, action: leave)
            } else {
                DSButton("Back", variant: .ghost, icon: .arrowLeft) {
                    withAnimation(.snappy) { step = Step(rawValue: step.rawValue - 1) ?? .token }
                }
                .disabled(busy)
            }
            Spacer()
            DSButton(primaryTitle, variant: .primary, icon: step == .token ? .keyRound : nil, loading: busy) { Task { await advance() } }
                .disabled(busy || !canContinue)
                .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
        .background(DS.surface2.opacity(0.5))
        .dsHairline(.top)
    }

    private var canContinue: Bool {
        switch step {
        case .token: !token.trimmingCharacters(in: .whitespaces).isEmpty
        case .project: !projectID.isEmpty && !environmentIDs.isEmpty
        case .review: plan != nil
        }
    }

    private var primaryTitle: String {
        switch step {
        case .token: return "Continue"
        case .project: return "Review Import"
        case .review:
            guard let plan else { return "Import" }
            let verb = copyData ? "Import, deploy and copy data" : deploy ? "Import and deploy" : "Import"
            let what = plan.environments.count > 1 ? homePlural(plan.environments.count, "environment") : homePlural(plan.serviceCount, "service")
            return "\(verb) \(what)"
        }
    }

    // MARK: Calls

    private func advance() async {
        guard canContinue, !busy else { return }
        switch step {
        case .token: await listProjects()
        case .project: await loadPlan()
        case .review: await runImport()
        }
    }

    private func select(_ p: HomeRailwayProject) {
        projectID = p.id
        // Everything by default: a project is all of its environments.
        environmentIDs = Set(p.environments.map(\.id))
    }

    private func listProjects() async {
        struct Body: Encodable, Sendable { let token: String }
        busy = true
        defer { busy = false }
        do {
            let list: [HomeRailwayProject] = try await model.client.post("/import/railway/projects",
                                                                         body: Body(token: token.trimmingCharacters(in: .whitespaces)))
            projects = list
            if let first = list.first { select(first) }
            withAnimation(.snappy) { step = .project }
        } catch {
            failure = homeMessage(error)
        }
    }

    private func loadPlan() async {
        busy = true
        defer { busy = false }
        do {
            plan = try await model.client.post("/import/railway/plan", body: request)
            withAnimation(.snappy) { step = .review }
        } catch {
            failure = homeMessage(error)
        }
    }

    private func runImport() async {
        busy = true
        defer { busy = false }
        var body = request
        body.deploy = deploy || copyData
        body.copyData = copyData
        body.workspaceId = model.workspaceID
        do {
            let result: Result = try await model.client.post("/import/railway", body: body)
            // Problems found while creating (a taken domain, a port) were not in the reviewed plan.
            let before = Set(plan?.warnings ?? [])
            let added = result.plan.warnings.filter { !before.contains($0) }
            var note: String?
            if !added.isEmpty {
                note = "Imported with \(homePlural(added.count, "problem")): \(added.joined(separator: "; "))"
            } else if let copying = result.copyingData, !copying.isEmpty {
                note = "Copying data of \(copying.joined(separator: ", ")) from Railway: see the database's deployment log"
            }
            model.onCreated(HomeCreated(projectID: result.project.id, environmentID: result.environment.id, note: note, failed: !added.isEmpty))
        } catch {
            failure = homeMessage(error)
        }
    }
}

extension View {
    /// A page of the whole window: Back and its title where the sidebar's toggle and the window's
    /// title were, the bar on the page's own ground.
    func macPageBar(title: String, back: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 12) {
                    DSButton("Back", variant: .ghost, size: .sm, icon: .arrowLeft, action: back)
                        .keyboardShortcut("[", modifiers: .command)
                    Text(title).ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg).fixedSize()
                }
                .padding(.leading, 4)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .navigationTitle(title)
        .toolbar(removing: .title)
        .macToolbarGround()
    }
}
