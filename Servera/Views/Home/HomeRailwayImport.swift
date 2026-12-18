import SwiftUI

// Importing a Railway project (features/projects/ImportRailwayDialog.tsx), every environment by
// default: services, variables, domains and volumes are recreated in a new project, each
// environment with its own services and settings. Three steps: the token, the project, the review.

struct HomeRailwayProject: Decodable, Sendable, Identifiable {
    struct Environment: Decodable, Sendable, Identifiable {
        let id: String
        let name: String
    }
    let id: String
    let name: String
    let services: Int
    let environments: [Environment]
}

struct HomeImportPlan: Decodable, Sendable {
    struct Env: Decodable, Sendable, Identifiable {
        let railwayId: String
        let name: String
        let services: [Service]
        let sharedVariables: [String]
        let checklist: [String]
        var id: String { railwayId }
    }
    struct Service: Decodable, Sendable, Identifiable {
        struct Config: Decodable, Sendable {
            struct Source: Decodable, Sendable {
                let type: String?
                let repo: String?
                let branch: String?
                let rootDir: String?
                let image: String?
            }
            struct Build: Decodable, Sendable { let builder: String? }
            let source: Source?
            let build: Build?
        }
        let railwayId: String
        let name: String
        let kind: String
        let template: String?
        let config: Config?
        let variables: [String]
        let generateDomain: Bool
        let domainPort: Int?
        let customDomains: [String]
        let volumeMount: String?
        let warnings: [String]
        let dataCopy: Bool
        var id: String { railwayId }
    }
    struct Domain: Decodable, Sendable {
        let environment: String
        let hostname: String
        let service: String
        let state: String?
        let provider: String?
        let cloudflare: Bool
        let dnsHost: String?
    }
    let projectName: String
    let environments: [Env]
    let checklist: [String]
    let domains: [Domain]?

    var serviceCount: Int { Set(environments.flatMap { $0.services.map(\.railwayId) }).count }
    var warnings: [String] { environments.flatMap { e in e.services.flatMap { s in s.warnings.map { "\(s.name) (\(e.name)): \($0)" } } } }
}

private struct HomeImportResult: Decodable, Sendable {
    struct Ref: Decodable, Sendable { let id: UUID }
    let project: Ref
    let environment: Ref
    let plan: HomeImportPlan
    let copyingData: [String]?
}

struct HomeRailwayImport: View {
    let model: HomeNewProjectModel
    @State private var step = 0
    @State private var token = ""
    @State private var projects: [HomeRailwayProject] = []
    @State private var projectID = ""
    @State private var environmentIDs: Set<String> = []
    @State private var plan: HomeImportPlan?
    @State private var deploy = true
    @State private var copyData = false
    @State private var busy = false
    @State private var failure: String?
    @FocusState private var tokenFocused: Bool

    private struct Request: Encodable, Sendable {
        let token: String
        let projectId: String
        let environmentIds: [String]
        var deploy: Bool?
        var copyData: Bool?
        var workspaceId: UUID?
    }

    private var project: HomeRailwayProject? { projects.first { $0.id == projectID } }
    private var request: Request {
        // The environments in Railway's order, as the dashboard sends them.
        Request(token: token, projectId: projectID, environmentIds: (project?.environments ?? []).map(\.id).filter(environmentIDs.contains))
    }

    var body: some View {
        PaneScroll {
            Text("Recreate a Railway project's services, variables, domains and volumes in Servera.")
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fgMuted)
            steps
            switch step {
            case 0: tokenStep
            case 1: projectStep
            default: reviewStep
            }
            if let failure { HomeErrorLine(text: failure) }
        }
        .safeAreaInset(edge: .bottom) { footer }
        .navigationTitle("Import from Railway")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: step) { failure = nil }
        .onAppear { if step == 0 { tokenFocused = true } }
    }

    private var steps: some View {
        HStack(spacing: 8) {
            ForEach(Array(["Token", "Project", "Review"].enumerated()), id: \.offset) { i, label in
                if i > 0 { Rectangle().fill(Theme.border).frame(width: 22, height: 1) }
                HStack(spacing: 6) {
                    ZStack {
                        Circle().fill(i == step ? Theme.accent : i < step ? Theme.success.opacity(0.18) : .clear)
                        Circle().strokeBorder(i == step ? Theme.accent : i < step ? Theme.success.opacity(0.4) : Theme.border, lineWidth: 1)
                        if i < step {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.success)
                        } else {
                            Text("\(i + 1)").font(.ui.caption2.weight(.medium)).foregroundStyle(i == step ? Theme.accentFg : Theme.fgSubtle)
                        }
                    }
                    .frame(width: 20, height: 20)
                    Text(label).font(.ui.caption.weight(i == step ? .medium : .regular)).foregroundStyle(i == step ? Theme.fg : Theme.fgMuted)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(i == step ? .isSelected : [])
            }
        }
    }

    // MARK: Steps

    private var tokenStep: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Railway API token").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            SecureField("", text: $token)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($tokenFocused)
                .submitLabel(.continue)
                .onSubmit { Task { await listProjects() } }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                .accessibilityLabel("Railway API token")
            Text("Create an account or team token at \(Text("[railway.com/account/tokens](https://railway.com/account/tokens)").foregroundStyle(Theme.fg)). Servera keeps it, encrypted, for the cutover (pausing the apps and copying the data a last time) and drops it when you finish the move.")
                .font(.ui.caption)
                .foregroundStyle(Theme.fgSubtle)
                .tint(Theme.fg)
        }
    }

    @ViewBuilder
    private var projectStep: some View {
        if projects.isEmpty {
            Text("This token has no access to any Railway project.")
                .font(.ui.subheadline)
                .foregroundStyle(Theme.fgMuted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
        } else {
            PaneSection("Project") {
                CardList {
                    ForEach(projects) { p in
                        Button { select(p) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: p.id == projectID ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(p.id == projectID ? Theme.fg : Theme.fgSubtle)
                                Text(p.name).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                                Spacer(minLength: 8)
                                Text("\(homePlural(p.services, "service")) · \(homePlural(p.environments.count, "environment"))")
                                    .font(.ui.caption)
                                    .foregroundStyle(Theme.fgMuted)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 48)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(p.id == projectID ? .isSelected : [])
                    }
                }
            }
        }
        if let project, !project.environments.isEmpty {
            PaneSection("Environments", detail: nil) {
                CardList {
                    ForEach(project.environments.sorted { ($0.name == "production" ? 0 : 1) < ($1.name == "production" ? 0 : 1) }) { e in
                        ToggleRow(label: e.name, detail: e.name == "production" ? "Main environment" : nil, isOn: Binding(
                            get: { environmentIDs.contains(e.id) },
                            set: { on in if on { environmentIDs.insert(e.id) } else { environmentIDs.remove(e.id) } }))
                    }
                }
                Text("Each environment comes over with its own services, branches, variables and domains, as on Railway.")
                    .font(.ui.caption)
                    .foregroundStyle(Theme.fgMuted)
            }
        }
    }

    @ViewBuilder
    private var reviewStep: some View {
        if let plan {
            HomeImportPlanView(plan: plan)
            CardList {
                ToggleRow(label: "Deploy every service after the import, in every environment (databases first)", isOn: $deploy)
                if plan.environments.contains(where: { $0.services.contains(where: \.dataCopy) }) {
                    ToggleRow(label: "Copy the database data too (Postgres, MySQL, MariaDB, MongoDB, Redis)",
                              detail: "Servera opens a temporary TCP proxy on each Railway database, copies the data (Postgres and MongoDB over an encrypted connection, Redis by replication), and removes the proxy again. While it exists, the database is reachable from the internet (password protected). Progress shows in each database's deployment log.",
                              isOn: $copyData)
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if step > 0 {
                Button {
                    withAnimation(.snappy) { step -= 1 }
                } label: { Label("Back", systemImage: "arrow.left") }
                .buttonStyle(SecondaryButtonStyle())
            }
            Button {
                Task {
                    switch step {
                    case 0: await listProjects()
                    case 1: await loadPlan()
                    default: await runImport()
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if busy { ProgressView().tint(Theme.accentFg) }
                    Text(primaryTitle).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(busy || !canContinue)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Theme.bg)
    }

    private var canContinue: Bool {
        switch step {
        case 0: !token.trimmingCharacters(in: .whitespaces).isEmpty
        case 1: !projectID.isEmpty && !environmentIDs.isEmpty
        default: plan != nil
        }
    }

    private var primaryTitle: String {
        switch step {
        case 0: return "Continue"
        case 1: return "Review Import"
        default:
            guard let plan else { return "Import" }
            let verb = copyData ? "Import, deploy and copy data" : deploy ? "Import and deploy" : "Import"
            let what = plan.environments.count > 1 ? homePlural(plan.environments.count, "environment") : homePlural(plan.serviceCount, "service")
            return "\(verb) \(what)"
        }
    }

    // MARK: Calls

    private func select(_ p: HomeRailwayProject) {
        projectID = p.id
        // Everything by default: a project is all of its environments.
        environmentIDs = Set(p.environments.map(\.id))
    }

    private func listProjects() async {
        struct Body: Encodable, Sendable { let token: String }
        guard canContinue else { return }
        busy = true
        defer { busy = false }
        do {
            let list: [HomeRailwayProject] = try await model.client.post("/import/railway/projects", body: Body(token: token.trimmingCharacters(in: .whitespaces)))
            projects = list
            if let first = list.first { select(first) }
            withAnimation(.snappy) { step = 1 }
        } catch {
            failure = homeMessage(error)
        }
    }

    private func loadPlan() async {
        busy = true
        defer { busy = false }
        do {
            plan = try await model.client.post("/import/railway/plan", body: request)
            withAnimation(.snappy) { step = 2 }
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
            let result: HomeImportResult = try await model.client.post("/import/railway", body: body)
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

/// What the import will make: each environment's services, the domains, and what is left to do.
struct HomeImportPlanView: View {
    let plan: HomeImportPlan

    var body: some View {
        let warnings = plan.environments.reduce(0) { $0 + $1.services.reduce(0) { $0 + $1.warnings.count } }
        let checklist = plan.checklist + plan.environments.flatMap { e in e.checklist.map { plan.environments.count > 1 ? "\(e.name): \($0)" : $0 } }
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 8) {
                Text(plan.projectName).font(.ui.headline).foregroundStyle(Theme.fg)
                Text("\(homePlural(plan.environments.count, "environment")) · \(homePlural(plan.serviceCount, "service"))")
                    .font(.ui.subheadline)
                    .foregroundStyle(Theme.fgMuted)
                if warnings > 0 {
                    Label(homePlural(warnings, "warning"), systemImage: "exclamationmark.triangle")
                        .font(.ui.caption.weight(.medium))
                        .foregroundStyle(Theme.warning)
                }
            }
            ForEach(Array(plan.environments.enumerated()), id: \.element.id) { i, e in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(e.name).font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg)
                        Text([homePlural(e.services.count, "service"),
                              e.sharedVariables.isEmpty ? nil : homePlural(e.sharedVariables.count, "shared variable"),
                              i == 0 && plan.environments.count > 1 ? "main environment" : nil].compactMap { $0 }.joined(separator: " · "))
                            .font(.ui.caption)
                            .foregroundStyle(Theme.fgMuted)
                    }
                    CardList {
                        ForEach(e.services) { s in service(s) }
                    }
                }
            }
            if let domains = plan.domains, !domains.isEmpty {
                PaneSection("Domains", detail: "Each is added to Servera, and DNS stays as it is: Railway keeps serving them until you switch, from the project's Moving from Railway panel.") {
                    CardList {
                        ForEach(Array(domains.enumerated()), id: \.offset) { _, d in
                            let state = Self.dnsState(d.state, d.provider)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(d.hostname).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg).lineLimit(1)
                                Text("\(d.service)\(plan.environments.count > 1 ? " · \(d.environment)" : "") · \(Text(state.0).foregroundStyle(state.1))")
                                    .font(.ui.caption)
                                    .foregroundStyle(Theme.fgMuted)
                                Text(d.cloudflare ? "Switched through Cloudflare" : d.dnsHost == "Cloudflare" ? "On Cloudflare: connect it to switch for you" : "You change its record")
                                    .font(.ui.caption)
                                    .foregroundStyle(Theme.fgSubtle)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                    }
                }
            }
            if !checklist.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("After the import", systemImage: "checklist").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                    ForEach(checklist, id: \.self) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•")
                            Text(item).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fgMuted)
                    }
                }
            }
        }
    }

    private func service(_ s: HomeImportPlan.Service) -> some View {
        let src = s.config?.source
        let source: String = switch src?.type {
        case "repo": "\(src?.repo ?? "")\(src?.branch.map { " @ \($0)" } ?? "")\(src?.rootDir.map { " · \($0)" } ?? "")"
        case "image": src?.image ?? ""
        default: "No source"
        }
        let builder = src?.type == "repo" ? (s.config?.build?.builder.flatMap { $0.isEmpty ? nil : $0 } ?? "railpack") : nil
        return HStack(alignment: .top, spacing: 12) {
            ServiceIcon(kind: s.kind, template: s.template, icon: s.template, sourceType: src?.type, repo: src?.repo, image: src?.image, size: 22)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(s.name).font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                    badge(s.kind == "database" ? (s.template ?? "database") : "app")
                    if let builder { badge(builder) }
                }
                Text(source).font(.ui.caption.monospaced()).foregroundStyle(Theme.fgMuted).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 12) {
                    Text(homePlural(s.variables.count, "variable"))
                    if s.generateDomain {
                        Label("Generated domain\(s.domainPort.map { " → :\($0)" } ?? "")", systemImage: "globe")
                    }
                    ForEach(s.customDomains, id: \.self) { Label($0, systemImage: "globe") }
                    if let mount = s.volumeMount { Label(mount, systemImage: "externaldrive") }
                }
                .font(.ui.caption)
                .foregroundStyle(Theme.fgMuted)
                .labelStyle(HomeTightLabel())
                ForEach(s.warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle").font(.ui.caption).foregroundStyle(Theme.warning).labelStyle(HomeTightLabel())
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.ui.caption2.weight(.medium))
            .foregroundStyle(Theme.fgMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.surface3, in: .rect(cornerRadius: 5))
    }

    /// A domain's DNS state in words and its tone (lib/domainState.ts).
    static func dnsState(_ state: String?, _ provider: String?) -> (String, Color) {
        switch state {
        case "live": ("Live", Theme.success)
        case "local": ("Local", Theme.fgMuted)
        case "ready": ("Waiting for certificate", Theme.warning)
        case "proxied": ("Behind Cloudflare proxy", Theme.warning)
        case "elsewhere": (provider.map { "Points to \($0)" } ?? "Points elsewhere", Theme.warning)
        case "missing": ("No DNS record", Theme.warning)
        case "error": ("Check failed", Theme.danger)
        default: ("Checking…", Theme.fgMuted)
        }
    }
}

/// A label with its mark close to its words, as the dashboard's small inline facts.
struct HomeTightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}
