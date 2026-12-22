import SwiftUI

/// What can be done with a service now, in one order and with one set of words, for its page's ⋯, its
/// card's menu and the Mac's menu bar (docs/design.md, "Actions").
enum ServiceAction: Identifiable, Hashable {
    case cancel, wake, run, deploy, redeploy, start, terminal, stop, delete
    var id: Self { self }
    var danger: Bool { self == .delete }

    /// Only what the person may do. `admin`: of the project. They alone delete a service, and have a
    /// shell in a database, which is its superuser's. A `viewer` only looks.
    static func of(_ item: CanvasService, admin: Bool, viewer: Bool = false) -> [ServiceAction] {
        guard !viewer else { return [] }
        guard item.service.kind != "bucket" else { return admin ? [.delete] : [] }
        let state = item.condition, deployment = item.deployment
        var actions: [ServiceAction] = []
        if item.going != nil { actions.append(.cancel) } else {
            if state.is == "asleep" { actions.append(.wake) }
            if item.schedule != nil, state.serves { actions.append(.run) }
            if let deployment { actions.append(deployment.status == .removed ? .start : .redeploy) } else if item.hasSource { actions.append(.deploy) }
        }
        // It opens in a running container, not in one that is idle or waits for its hour.
        if state.is == "online", item.service.kind != "database" || admin { actions.append(.terminal) }
        if deployment?.status == .active { actions.append(.stop) }
        return admin ? actions + [.delete] : actions
    }

    /// It stands beside the state as a button: the primary one where nothing can happen before it, a
    /// quiet one where it only may be done.
    var button: PillStyle.Kind? {
        switch self {
        case .deploy, .start: .primary
        case .wake, .run: .secondary
        default: nil
        }
    }

    func label(_ item: CanvasService) -> String {
        switch self {
        case .cancel: "Cancel Deployment"
        case .wake: "Wake Up"
        case .run: "Run Now"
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
    var schedule: String? { config?.deploy?.cronSchedule.flatMap { $0.isEmpty ? nil : $0 } }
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
            toasts.show("\(name) is waking up")
        case .run:
            try await client.post("\(path)/cron/run", query: query)
            toasts.show("A run of \(name) started")
        case .deploy:
            guard await owner("Deploy \(name)") else { return }
            follow(try await client.call("POST", "\(path)/deployments", query: query), of: item)
        case .redeploy, .start:
            guard let deployment = item.deployment, await owner("\(action == .start ? "Start" : "Redeploy") \(name)") else { return }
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
        guard let environmentID else { return }
        DeployActivities.start(deployment, context: ServiceContext(installation: installation, projectID: id, environmentID: environmentID, item: item,
                                                                    reload: {}, select: { _ in }))
        #endif
    }
}

/// The actions of a service as the items of a menu, the one that ends it apart from the rest.
struct ServiceActionItems: View {
    let project: ProjectModel
    let item: CanvasService
    /// The action that has a button of its own beside the menu.
    var lead: ServiceAction?
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let actions = ServiceAction.of(item, admin: session.isWorkspaceAdmin, viewer: session.workspace?.role == "viewer").filter { $0 != lead }
        ForEach(actions) { action in
            if action.danger, actions.first != action { Divider() }
            Button(action.label(item), role: action.danger ? .destructive : nil) {
                Task { do { try await project.perform(action, on: item, route: route, toasts: toasts) } catch { toasts.fail(error) } }
            }
        }
    }
}

/// The ⋯ beside a service's state, where there is anything to do.
struct ServiceMore: View {
    let project: ProjectModel
    let item: CanvasService
    var lead: ServiceAction?
    @Environment(Session.self) private var session

    var body: some View {
        if ServiceAction.of(item, admin: session.isWorkspaceAdmin, viewer: !session.canDeploy).contains(where: { $0 != lead }) {
            Menu { ServiceActionItems(project: project, item: item, lead: lead) } label: {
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
    @State private var reach = WhoLosesIt()

    private var project: ProjectModel { model.open(question.project) }

    var body: some View {
        Group {
            if let item {
                switch question.kind {
                case .stop: stop(item)
                case .delete: if let unsaved { deleteAnyway(item, unsaved) } else { delete(item) }
                }
            }
        }
        .onAppear { item = item ?? project.item(question.service) }
        .task { if question.kind == .delete { way = await model.wayBack() } }
        .task { if question.kind == .delete { reach = await .of(question.service, in: project) } }
    }

    private func stop(_ item: CanvasService) -> some View {
        QuestionFrame("Stop \(item.service.name)?",
                      text: item.service.kind == "database" ? "Apps that use it lose their connection until it is started again. Its data stays."
                                                            : "It goes offline until it is started again.",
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
            try await project.client.send("DELETE", "/services/\(item.id.uuidString)", body: Deletion(confirmName: item.service.name, skipFinalBackup: goOn))
        } catch let error as APIError where error.code == "final_backup_failed" {
            withAnimation(.surface) { unsaved = (error.message ?? "").replacing("final backup failed, nothing was deleted: ", with: "") }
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
