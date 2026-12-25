import SwiftUI

/// What can be done with a service now, in one order and with one set of words, for its page's ⋯, its
/// card's menu and the Mac's menu bar (docs/design.md, "Actions").
enum ServiceAction: Identifiable, Hashable {
    case cancel, wake, run, stopRun, deploy, redeploy, start, terminal, stop, delete
    var id: Self { self }
    var danger: Bool { self == .delete }

    /// Only what the person may do. `admin`: of the project. They alone delete a service, and have a
    /// shell in a database, which is its superuser's. A `viewer` only looks. `running`: a run of its
    /// schedule is under way.
    static func of(_ item: CanvasService, admin: Bool, viewer: Bool = false, running: Bool = false) -> [ServiceAction] {
        guard !viewer else { return [] }
        guard item.service.kind != "bucket" else { return admin ? [.delete] : [] }
        let state = item.condition, deployment = item.deployment
        var actions: [ServiceAction] = []
        if item.going != nil { actions.append(.cancel) } else {
            if state.is == "asleep" { actions.append(.wake) }
            if item.schedule != nil, state.serves { actions.append(running ? .stopRun : .run) }
            // What its first deployment failed of is mended before it, so another try is not the first thing to do.
            if let deployment { actions.append(deployment.status == .removed ? .start : .redeploy) } else if item.failed != nil { actions.append(.redeploy) } else if item.hasSource { actions.append(.deploy) }
        }
        // It opens in a running container, not in one that is idle or waits for its hour.
        if state.is == "online", item.service.kind != "database" || admin { actions.append(.terminal) }
        if deployment?.status == .active || deployment?.status == .crashed { actions.append(.stop) }
        return admin ? actions + [.delete] : actions
    }

    /// It stands beside the state as a button: the primary one where nothing can happen before it, a
    /// quiet one where it only may be done.
    var button: PillStyle.Kind? {
        switch self {
        case .deploy, .start: .primary
        case .wake, .run, .stopRun: .secondary
        default: nil
        }
    }

    func label(_ item: CanvasService) -> String {
        switch self {
        case .cancel: "Cancel Deployment"
        case .wake: "Wake Up"
        case .run: "Run Now"
        case .stopRun: "Stop Run"
        case .deploy: "Deploy"
        case .redeploy: "Redeploy"
        case .start: "Start"
        case .terminal: "Terminal"
        case .stop: "Stop…"
        case .delete: item.service.kind == "bucket" ? "Delete Bucket…" : "Delete Service…"
        }
    }
}

extension CanvasService {
    /// The schedule it runs on; before its first deployment, the one it will. One that is only saved starts nothing yet.
    var schedule: String? {
        let runs = deployment.flatMap { $0.status == .removed ? nil : $0.config }
        return (runs.map { $0["deploy.cronSchedule"].string } ?? config?.deploy?.cronSchedule).flatMap { $0.isEmpty ? nil : $0 }
    }
    /// A cron job that only sends a request (ADR 0118), by what runs: a directory deployed over it is no request.
    var sendsRequest: Bool {
        let runs = deployment.flatMap { $0.status == .removed ? nil : $0.config }
        return (runs.map { $0["source.type"].string } ?? config?.source?.type) == "http" && (deployment?.source?.upload ?? "").isEmpty
    }
    /// A preview is a copy with the same addresses in it: what it would call by itself is somebody's real one.
    func onlyByHand(preview: Bool) -> Bool { preview && sendsRequest }
    static let onlyByHand = "Only with Run Now in a preview"
    /// The deployment on its way.
    var going: Deployment? { next ?? deployment.flatMap { $0.inProgress ? $0 : nil } }
    var hasSource: Bool { !(config?.source?.type ?? "").isEmpty }
    /// A function whose instances come and go with its requests (ADR 0067).
    var serverless: Bool { config?.source?.type == "code" && config?.deploy?.scale != nil }
}

/// Something that is asked once more before it is done.
struct ServiceQuestion: Identifiable, Equatable {
    enum Kind { case stop, delete }
    let kind: Kind
    let project: UUID
    let service: UUID
    var id: String { "\(kind)-\(service)" }
}

extension ProjectModel {
    /// Does it, or asks first where it cannot be taken back at once.
    func perform(_ action: ServiceAction, on item: CanvasService, route: Route, toasts: Toasts) async throws {
        let path = "/services/\(item.id.uuidString)", name = item.service.name
        switch action {
        case .cancel:
            guard let going = item.going, await owner("Stop the deployment of \(name)") else { return }
            try await client.post("/deployments/\(going.id.uuidString)/cancel")
        case .wake:
            try await client.post("\(path)/wake", query: query)
            if !showsCard(route) { toasts.show("\(name) is waking up") }
        case .run:
            try await client.post("\(path)/cron/run", query: query)
            // Its page says so itself: the run opens in the list as soon as it is recorded.
            if route.place.service != item.id { toasts.show("A run of \(name) started") }
            await wait(forRuns: true, of: item)
        case .stopRun:
            do { try await client.post("\(path)/cron/stop", query: query) } catch let error as APIError where error.status == 404 && error.message == nil {
                throw APIError(status: 404, message: "This installation cannot stop a run yet. Update Servera first.")
            }
            await wait(forRuns: false, of: item)
        case .deploy:
            guard await owner("Deploy \(name)") else { return }
            follow(try await client.call("POST", "\(path)/deployments", query: query), of: item)
        case .redeploy, .start:
            guard let deployment = item.deployment ?? item.failed, await owner("\(action == .start ? "Start" : "Redeploy") \(name)") else { return }
            follow(try await client.post("/deployments/\(deployment.id.uuidString)/redeploy", body: Empty()), of: item)
            if !showsCard(route) { toasts.show("\(action == .start ? "Starting" : "Redeploying") \(name)") }
        case .terminal:
            route.open(terminal: item.id)
            return
        case .stop: route.asking = ServiceQuestion(kind: .stop, project: id, service: item.id); return
        case .delete: route.asking = ServiceQuestion(kind: .delete, project: id, service: item.id); return
        }
        await loadServices()
    }

    /// A run is recorded a moment after it was asked for. Until then its button waits: it would offer the same again.
    private func wait(forRuns going: Bool, of item: CanvasService) async {
        asksForRuns()
        let asked = Date.now
        while runs(item) != going, Date.now.timeIntervalSince(asked) < 1.5 { try? await Task.sleep(for: .seconds(0.1)) }
    }

    /// The map is in view, and a card tells itself what became of an action.
    fileprivate func showsCard(_ route: Route) -> Bool {
        let place = route.place
        return place.project == id && place.projectPlace == .services && place.near == nil && place.page == nil
    }

    /// A phone asks for its owner before it changes what runs (ADR 0075).
    private func owner(_ reason: String) async -> Bool {
        #if os(iOS)
        await OwnerCheck.confirm(reason)
        #else
        true
        #endif
    }

    /// A deployment started here shows at once, and is followed on the phone's Lock Screen (ADR 0077).
    private func follow(_ deployment: Deployment, of item: CanvasService) {
        show(started: deployment, of: item.id)
        #if os(iOS)
        DeployActivities.start(deployment, of: item.service, in: self)
        #endif
    }
}

/// The actions of a service as the items of a menu, the one that ends it apart from the rest.
struct ServiceActionItems: View {
    let project: ProjectModel
    let item: CanvasService
    /// Left out: what has a button of its own beside the menu, or is done elsewhere.
    var without: [ServiceAction] = []
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let actions = ServiceAction.of(item, admin: session.isWorkspaceAdmin, viewer: session.workspace?.role == "viewer", running: project.runs(item)).filter { !without.contains($0) }
        ForEach(actions) { action in
            if action.danger, actions.first != action { Divider() }
            Button(action.label(item), role: action.danger ? .destructive : nil) {
                Task { do { try await project.perform(action, on: item, route: route, toasts: toasts) } catch { toasts.fail(error) } }
            }
        }
    }
}

/// The ⋯ beside a service's state, where there is anything to do. Deleting it is in its settings: nothing
/// here can be mistaken for it.
struct ServiceMore: View {
    let project: ProjectModel
    let item: CanvasService
    var lead: ServiceAction?
    @Environment(Session.self) private var session

    var body: some View {
        let without = [.delete, lead].compactMap(\.self)
        if ServiceAction.of(item, admin: session.isWorkspaceAdmin, viewer: !session.canDeploy, running: project.runs(item)).contains(where: { !without.contains($0) }) {
            Menu { ServiceActionItems(project: project, item: item, without: without) } label: {
                Icon(.ellipsis).foregroundStyle(.fg).frame(width: Size.button, height: Size.button)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(QuietRound(filled: true))
            .fixedSize()
            .accessibilityLabel("More")
            .accessibilityIdentifier("service-menu")
        }
    }
}

/// The question before a service stops or goes.
struct ServiceQuestionDialog: View {
    let question: ServiceQuestion
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    /// Held, so the words stay while the service leaves the map behind them.
    @State private var item: CanvasService?
    @State private var way = WayBack.unknown
    /// Its last backup did not come through: whether to go on is another question.
    @State private var unsaved: String?
    @State private var here = Here()
    @State private var reach = WhoLosesIt()

    private var project: ProjectModel { model.open(question.project) }

    var body: some View {
        Group {
            if let item {
                switch question.kind {
                case .stop: stop(item)
                case .delete: if let unsaved { deleteAnyway(item, unsaved) } else { delete(item) }
                }
            } else {
                Spinner(size: 20).frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        .onChange(of: project.item(question.service)?.id, initial: true) { item = item ?? project.item(question.service) }
        // Asked before the project was read, it waits for it; what is no longer there has nothing to ask.
        .task {
            guard item == nil else { return }
            await project.load()
            if project.item(question.service) == nil { dismiss() }
        }
        .known(to: here)
        .task { if question.kind == .delete { way = await model.wayBack() } }
        .task { if question.kind == .delete { reach = await .of(question.service, in: project) } }
    }

    private func stop(_ item: CanvasService) -> some View {
        QuestionFrame("Stop \(item.service.name)?",
                      text: item.service.kind == "database" ? "Apps that use it lose their connection until it is started again. Its data stays."
                          : item.schedule != nil ? "It does not run again until you start it." : "It goes offline until it is started again.",
                      action: "Stop") {
            guard let deployment = item.deployment else { return }
            #if os(iOS)
            guard await OwnerCheck.confirm("Stop \(item.service.name)", asked: true) else { return }
            #endif
            try await project.client.post("/deployments/\(deployment.id.uuidString)/cancel")
            await project.loadServices()
            if !project.showsCard(route) { toasts.show("\(item.service.name) stopped") }
            dismiss()
        }
    }

    private func delete(_ item: CanvasService) -> some View {
        QuestionFrame("Delete \(item.service.name)?",
                      text: "\(reach.users.isEmpty ? "" : "\(RestoredUsers.who(reach.users)) \(reach.users.count == 1 ? "uses" : "use") it. ")\(item.service.kind == "database" ? "It is backed up once more, then stops" : "It stops")\(reach.everywhere ? " in every environment" : ""). \(way.words)",
                      action: "Delete", typing: way == .none ? item.service.name : nil) { try await remove(item, unsaved: false) }
    }

    private func deleteAnyway(_ item: CanvasService, _ reason: String) -> some View {
        QuestionFrame("Delete \(item.service.name) Without a Backup?", warning: true,
                      text: "Backing it up failed, so nothing was deleted yet. \(way == .none ? "Deleted now, every change since its last backup is lost." : way.words)",
                      details: reason, action: "Delete Without Backup") { try await remove(item, unsaved: true) }
    }

    private struct Deletion: Encodable, Sendable {
        let confirmName: String
        let skipFinalBackup: Bool
    }

    private func remove(_ item: CanvasService, unsaved goOn: Bool) async throws {
        do {
            try await model.deleting(item.id) {
                try await project.client.deleteAfterBackup("/services/\(item.id.uuidString)", body: Deletion(confirmName: item.service.name, skipFinalBackup: goOn))
            }
        } catch let error as APIError where error.code == "final_backup_failed" {
            let why = (error.message ?? "").replacing("final backup failed, nothing was deleted: ", with: "")
            guard here.on else { toasts.show("\(item.service.name) was not deleted: \(why)", tone: .danger); return }
            withAnimation(.surface) { unsaved = why }
            return
        }
        dismiss()
        if route.place.service == item.id { route.settle { $0.leaveService() } }
        model.sayDeleted(item.id, name: item.service.name, keeps: way != .none, toasts: toasts)
        await project.loadServices()
    }
}

/// Who loses a service when it is deleted: those that use it, in any environment, and whether it is in
/// more than one of them.
struct WhoLosesIt: Equatable {
    var users: [String] = []
    var everywhere = false

    init() {}

    /// `previews`: a pull request's environment has what its base has.
    init(_ id: UUID, canvases: [Canvas], previews: Int) {
        for canvas in canvases {
            let from = Set((canvas.connections ?? []).filter { $0.to == id }.map(\.from))
            // Its standby follows it, and goes with it.
            for s in canvas.services where from.contains(s.id) && s.service.standbyOf != id && !users.contains(s.service.name) { users.append(s.service.name) }
        }
        everywhere = canvases.count { $0.services.contains { $0.id == id } } + previews > 1
    }

    @MainActor
    static func of(_ id: UUID, in project: ProjectModel) async -> WhoLosesIt {
        let client = project.client, path = "/projects/\(project.id.uuidString)/canvas", lasting = project.environments.filter { $0.preview == nil }
        var canvases: [Canvas] = []
        for environment in lasting {
            if let canvas: Canvas = try? await client.get(path, query: ["environment": environment.id.uuidString]) { canvases.append(canvas) }
        }
        return WhoLosesIt(id, canvases: canvases, previews: project.environments.count - lasting.count)
    }
}
