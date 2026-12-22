import SwiftUI

/// Moving from Railway, one question at a time: the token, the project, what of it comes over. Railway is
/// only read, and nothing is made here until Import.
struct RailwayImportPage: View {
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route

    var body: some View {
        RailwayImportView(move: route.work as? RailwayMove ?? RailwayMove.aside ?? RailwayMove(client: model.installation.client()))
            .onAppear { RailwayMove.aside = nil }
    }
}

/// The answers so far. The token is kept nowhere but here.
@MainActor
@Observable
final class RailwayMove {
    enum Question { case token, project, review }

    let client: APIClient
    private(set) var at = Question.token
    /// Which way the questions go, for their motion.
    private(set) var forward = true
    var token = "" { didSet { if token != oldValue { problem = nil } } }
    var problem: String?
    private(set) var projects: [RailwayProject] = []
    private(set) var project: RailwayProject?
    var left: RailwayChoice?
    var copiesData = true
    private(set) var plan: RailwayPlan?
    var failure: String?
    /// Import, once it is pressed.
    let pressed = ImportRun()

    /// Set aside while its person connects GitHub in Settings, where the page is left; the next import
    /// goes on with it.
    static var aside: RailwayMove?

    init(client: APIClient) { self.client = client }

    private struct Ask: Encodable, Sendable { let token: String; var projectId: String? }

    func readProjects() async {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        do {
            projects = try await client.post("/import/railway/projects", body: Ask(token: token))
            plan = nil
            project = nil
            if projects.isEmpty { problem = "This token sees no projects: choose their workspace when you create one" }
            if projects.count == 1 { choose(projects[0]) } else if !projects.isEmpty { go(.project) }
        } catch { problem = ImportFailure.isAway(error) ? ImportFailure.says(error) : error.localizedDescription }
    }

    func choose(_ next: RailwayProject) {
        if next.id != project?.id {
            project = next
            left = RailwayChoice(next)
            plan = nil
            failure = nil
        }
        go(.review)
    }

    func readPlan() async {
        guard let project, plan == nil else { return }
        do {
            let answer: RailwayPlan = try await client.post("/import/railway/plan", body: Ask(token: token.trimmingCharacters(in: .whitespacesAndNewlines), projectId: project.id))
            guard project.id == self.project?.id else { return }
            plan = answer
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { failure = ImportFailure.isAway(error) ? ImportFailure.says(error) : error.localizedDescription }
    }

    func back() {
        switch at {
        case .token: break
        case .project: go(.token)
        case .review: go(projects.count > 1 ? .project : .token)
        }
    }

    private func go(_ next: Question) {
        let order: [Question] = [.token, .project, .review]
        forward = order.firstIndex(of: next)! > order.firstIndex(of: at)!
        withAnimation(.panel) { at = next }
    }

    /// Makes the project; the remarks are what went wrong while it was made, which the plan did not know.
    func run(deploy: Bool, workspace: UUID?) async throws -> (made: HomeCreated, remarks: [String])? {
        guard let plan, let left, let project else { return nil }
        struct Body: Encodable, Sendable {
            let token: String, projectId: String, environmentIds: [String], withoutServices: [String], withoutDomains: [String]
            let deploy: Bool, copyData: Bool, workspaceId: UUID?
        }
        struct Answer: Decodable, Sendable {
            struct Ref: Decodable, Sendable { let id: UUID }
            let project: Ref, environment: Ref, plan: RailwayPlan
        }
        let what = RailwayComing(plan, without: left)
        let copies = what.databases.contains { $0.comes && $0.plan.dataCopy }
        let answer: Answer = try await client.post("/import/railway", body: Body(
            token: token.trimmingCharacters(in: .whitespacesAndNewlines), projectId: project.id,
            environmentIds: plan.environments.map(\.railwayId).filter { !left.environments.contains($0) },
            withoutServices: (what.services + what.databases).filter { !$0.comes }.map(\.id), withoutDomains: what.domains.filter { !$0.comes }.map(\.id),
            deploy: deploy, copyData: deploy && copiesData && copies, workspaceId: workspace))
        let known = Set(plan.remarks)
        return (HomeCreated(projectID: answer.project.id, environmentID: answer.environment.id), answer.plan.remarks.filter { !known.contains($0) })
    }
}

private struct RailwayImportView: View {
    @State private var move: RailwayMove
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide
    @Environment(\.accessibilityReduceMotion) private var still

    init(move: RailwayMove) { _move = State(initialValue: move) }

    var body: some View {
        let side: CGFloat = still ? 0 : move.forward ? 24 : -24
        ZStack {
            Group {
                switch move.at {
                case .token: TokenQuestion(move: move)
                case .project: ProjectQuestion(move: move)
                case .review: ReviewQuestion(move: move)
                }
            }
            .transition(.asymmetric(insertion: .offset(x: side).combined(with: .opacity), removal: .opacity))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Rectangle().fill(.bg).ignoresSafeArea() }
        #if os(macOS)
        .onExitCommand(perform: escape)
        #endif
        .onAppear { route.escape = escape; route.work = move }
        .onDisappear { route.escape = nil }
        .modifier(OnSheet(on: !wide))
        .interactiveDismissDisabled(move.at != .token)
    }

    /// One question back; from the first the page is left, unless its token would be lost.
    private func escape() { if move.at != .token { move.back() } else if move.token.isEmpty { route.farther() } }

    private struct OnSheet: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View { if on { content.modifier(ToastLayer()) } else { content } }
    }
}

/// One question: what it asks, in the same place every time, and under it the answers.
private struct RailwayQuestion<Content: View, More: View, Foot: View>: View {
    let title: String
    var line: String?
    /// A field, not a list.
    var narrow = false
    var back: (() -> Void)?
    @ViewBuilder var content: Content
    @ViewBuilder var more: More
    @ViewBuilder var foot: Foot
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    Text(title).type(.heading, .semibold).foregroundStyle(.fg).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 44)
                        .accessibilityAddTraits(.isHeader)
                    HStack {
                        if let back { IconButton(.chevronLeft, "Back", size: 20, action: back).padding(.leading, -8) }
                        else if !wide { IconButton(.x, "Close", size: 20) { route.farther() }.padding(.leading, -8) }
                        Spacer()
                        more.padding(.trailing, -8)
                    }
                }
                .frame(minHeight: Size.target)
                if let line { Text(line).type(.lead).foregroundStyle(.fgMuted).multilineTextAlignment(.center).padding(.top, 8) }
                content.frame(maxWidth: narrow ? 360 : .infinity).padding(.top, 32)
            }
            .frame(maxWidth: 536)
            .padding(.horizontal, 20)
            .padding(.top, wide ? 72 : 20)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        // A stack: an empty foot without one lies over the whole page and takes its presses.
        .safeAreaInset(edge: .bottom, spacing: 0) { VStack(spacing: 0) { foot }.padding(.bottom, wide ? 24 : 8) }
    }
}

// MARK: - The token

private struct TokenQuestion: View {
    let move: RailwayMove
    @Environment(Session.self) private var session

    var body: some View {
        @Bindable var move = move
        if session.user != nil, session.role == "viewer" {
            RailwayQuestion(title: "Move from Railway", line: "Viewers cannot import") {} more: {} foot: {}
        } else {
            RailwayQuestion(title: "Move from Railway", line: "Your apps keep running there until you switch", narrow: true) {
                VStack(spacing: 24) {
                    RailwayTokenField(token: $move.token, note: "Kept encrypted, and forgotten when the move is finished", error: move.problem, focusesFirst: Self.types) {
                        Task { await move.readProjects() }
                    }
                    WorkButton("Continue", .primary, .tall, fill: true) { await move.readProjects() }
                        .disabled(move.token.isBlank)
                }
            } more: {} foot: {}
        }
    }

    /// A finger's keyboard would cover what the question says.
    #if os(macOS)
    private static let types = true
    #else
    private static let types = false
    #endif
}

// MARK: - The project

private struct ProjectQuestion: View {
    let move: RailwayMove
    @State private var query = ""

    var body: some View {
        let all = move.projects.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let words = query.trimmingCharacters(in: .whitespaces)
        let shown = words.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(words) }
        RailwayQuestion(title: "Choose a Project", back: move.back) {
            VStack(spacing: 12) {
                if all.count > 10 {
                    Field("Search projects", text: $query, prompt: "Search") { if shown.count == 1 { move.choose(shown[0]) } }
                }
                Pane {
                    ForEach(shown) { project in
                        // Two of the same name are told apart by their size.
                        let twin = all.contains { $0.id != project.id && $0.name == project.name }
                        Row(project.name, value: twin ? Format.plural(project.services, "service") : nil) { move.choose(project) }
                    }
                    if shown.isEmpty { EmptyRow("No project by that name") }
                }
            }
        } more: {} foot: {}
    }
}

// MARK: - What comes over

private struct ReviewQuestion: View {
    let move: RailwayMove
    @State private var github: GitHub?
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Toasts.self) private var toasts

    private struct GitHub: Decodable, Sendable { let configured: Bool?; let staticToken: Bool? }

    /// Lists longer than this get a way to take none of it.
    private static let long = 10

    var body: some View {
        let what = move.plan.flatMap { plan in move.left.map { RailwayComing(plan, without: $0) } }
        let coming = what?.coming ?? []
        RailwayQuestion(title: "What Comes Over", back: move.back) {
            if let failure = move.failure, move.plan == nil {
                PageError(failure, title: "The project could not be read") { move.failure = nil; await move.readPlan() }
            } else {
                Groups {
                    environments
                    if let plan = move.plan, let what {
                        services(what)
                        databases(what)
                        domains(what)
                        if plan.isEmpty { Pane { EmptyRow("\(plan.projectName) has no services") } }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Services").type(.subtitle, .semibold).foregroundStyle(.fg).padding(.horizontal, 4).frame(minHeight: Size.smallButton)
                            SkeletonRows(min(max(move.project?.services ?? 3, 1), 8), marks: true)
                        }
                    }
                }
                .disabled(move.pressed.working)
                .animation(.surface, value: move.plan == nil)
            }
        } more: {
            if !coming.isEmpty {
                RowMenu { Button("Import Without Deploying") { start(deploy: false) }.disabled(move.pressed.working) }.padding(.trailing, 10)
            }
        } foot: {
            if let plan = move.plan, !plan.isEmpty {
                ImportPill(project: plan.projectName, action: coming.isEmpty ? "Import" : "Import \(Format.plural(coming.count, "Service"))",
                           ready: !coming.isEmpty, run: move.pressed) { start(deploy: true) }
            }
        }
        .animation(.panel, value: move.plan == nil)
        .task { await move.readPlan() }
        .task { github = try? await move.client.get("/github") }
    }

    private func start(deploy: Bool) {
        move.pressed.start {
            guard let (made, remarks) = try await move.run(deploy: deploy, workspace: session.workspace?.id) else { return }
            await model.load()
            route.arrive(at: made)
            if !remarks.isEmpty { toasts.show(remarks.joined(separator: "\n"), tone: .warning) }
        }
    }

    private func leave(_ change: (inout RailwayChoice) -> Void) {
        guard var left = move.left else { return }
        change(&left)
        withAnimation(.surface) { move.left = left }
    }

    // MARK: Groups

    /// Known before the plan is read; the main one first.
    @ViewBuilder
    private var environments: some View {
        let all = move.project?.environments ?? []
        if all.count > 1 {
            Pane("Environments") {
                ForEach(all.filter { $0.name == "production" } + all.filter { $0.name != "production" }) { env in
                    TakeRow(env.name, on: move.left?.environments.contains(env.id) == false) { leave { $0.environments.toggle(env.id) } }
                }
            }
        }
    }

    @ViewBuilder
    private func services(_ what: RailwayComing) -> some View {
        if !what.services.isEmpty {
            Pane("Services") {
                ForEach(what.services) { row($0) }
                if let github, github.configured != true, github.staticToken != true, what.coming.contains(where: Self.onGitHub) {
                    Row("GitHub is not connected", note: "Private repositories cannot be built", tone: .warning) {
                        if session.isAdmin {
                            Button("Connect…") { RailwayMove.aside = move; route.open(settings: .sources) }.buttonStyle(.pill(.secondary, .small))
                        }
                    }
                }
            } action: {
                if what.services.count > Self.long {
                    let none = what.services.allSatisfy { !$0.comes }
                    Button(none ? "All" : "None") {
                        leave { left in for s in what.services { if none { left.services.remove(s.id) } else { left.services.insert(s.id) } } }
                    }
                    .buttonStyle(.pill(.ghost, .small)).padding(.trailing, -10)
                }
            }
        }
    }

    @ViewBuilder
    private func databases(_ what: RailwayComing) -> some View {
        if !what.databases.isEmpty {
            let copies = what.databases.contains { $0.comes && $0.plan.dataCopy }
            Pane("Databases") {
                ForEach(what.databases) { row($0) }
                if what.databases.contains(where: \.plan.dataCopy) {
                    SwitchRow("Copy the data", note: move.copiesData ? "Opens each to the internet, behind its password, until it is copied" : "The databases start empty",
                              isOn: Binding(get: { move.copiesData && copies }, set: { move.copiesData = $0 }))
                        .disabled(!copies)
                }
            }
        }
    }

    @ViewBuilder
    private func domains(_ what: RailwayComing) -> some View {
        if !what.domains.isEmpty {
            Pane("Domains") {
                ForEach(what.domains) { d in
                    TakeRow(d.plan.hostname, on: d.comes, value: d.plan.taken == true ? "On this Servera already" : ImportWords.dns(d.plan.state, d.plan.provider), fixed: d.fixed) {
                        leave { $0.domains.toggle(d.id) }
                    }
                }
            }
        }
    }

    private func row(_ s: RailwayComing.Service) -> some View {
        // Left behind, and missed by what comes.
        let missed = !s.comes && !s.usedBy.isEmpty
        let said = missed ? "\(ImportWords.names(s.usedBy)) \(s.usedBy.count > 1 ? "use" : "uses") it"
            : [s.only.joined(separator: ", "), s.plan.becomes ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        let source = s.plan.config?.source
        return TakeRow(title: s.plan.name, on: s.comes, notes: s.remarks, value: said.isEmpty ? nil : said, warns: missed,
                       lead: { ServiceIcon(kind: s.plan.kind, template: s.plan.template, icon: s.plan.template, sourceType: source?.type, repo: source?.repo, image: source?.image, size: 22) }) {
            leave { $0.services.toggle(s.id) }
        }
    }

    private static func onGitHub(_ s: RailwayComing.Service) -> Bool {
        guard s.plan.config?.source?.type == "repo", let repo = s.plan.config?.source?.repo else { return false }
        return !repo.contains("://") || repo.contains("github.com")
    }
}
