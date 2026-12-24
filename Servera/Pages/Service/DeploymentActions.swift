import SwiftUI

/// What can be done with a deployment, in one order and with one set of words, for its row and its page.
enum DeployAct: Hashable {
    /// The newest commit of the branch, or the newest image of the tag: what a push would deploy.
    case latest
    /// Its code, with the settings the service has now.
    case redeploy
    /// Its code, its settings and its variables, as they were. What was changed since goes, also what was
    /// never deployed: that is asked first.
    case putBack
    /// One that was held back, as it is and without another look (ADR 0105): nothing is built.
    case anyway
    case cancel
}

extension Session {
    /// Whether this person may change what runs.
    var canDeploy: Bool { role != "viewer" }
}

extension ProjectModel {
    /// Does it, once a phone's owner has agreed; the deployment it began, when it began one.
    @discardableResult
    func act(_ act: DeployAct, on deployment: Deployment?, of item: CanvasService, route: Route) async throws -> Deployment? {
        let name = item.service.name
        #if os(iOS)
        guard await OwnerCheck.confirm(act == .cancel ? "Stop the deployment of \(name)" : act == .putBack ? "Put back a deployment of \(name)"
            : act == .anyway ? "Deploy \(name) anyway" : "Deploy \(name)")
        else { return nil }
        #endif
        let began: Deployment?
        switch act {
        case .latest: return try await begin(item, route: route)
        case .redeploy, .putBack, .anyway:
            guard let deployment else { return nil }
            began = try await again(deployment, act == .putBack ? ["rollback": "true"] : act == .anyway ? ["unchecked": "true"] : [:])
        case .cancel:
            guard let deployment else { return nil }
            try await client.post("/deployments/\(deployment.id.uuidString)/cancel")
            began = nil
        }
        return await self.began(began, item, route)
    }

    /// Deploys the newest of it. Whoever calls has asked the phone's owner.
    func begin(_ item: CanvasService, route: Route) async throws -> Deployment? {
        let began: Deployment = try await client.call("POST", "/services/\(item.id.uuidString)/deployments", query: query)
        return await self.began(began, item, route)
    }

    private func again(_ deployment: Deployment, _ how: [String: String]) async throws -> Deployment {
        try await client.call("POST", "/deployments/\(deployment.id.uuidString)/redeploy", query: how)
    }

    /// The variables of a service that somebody said are meant to be public; nil on an installation that
    /// is older than that.
    func publicVariables(of service: UUID) async throws -> [String]? {
        struct Answer: Decodable, Sendable { let `public`: [String]? }
        let answer: Answer = try await client.get("/services/\(service.uuidString)/variables", query: query)
        return answer.public
    }

    /// Whether variables are meant to be public, in every environment: then nothing is held back for them.
    func set(_ names: [String], public isPublic: Bool, of service: UUID) async throws {
        struct Meant: Encodable, Sendable { let name: String; let `public`: Bool }
        defer { SvcEvents.post() }
        for name in names { try await client.send("POST", "/services/\(service.uuidString)/public-variables", body: Meant(name: name, public: isPublic)) }
    }

    /// Says once and for good that everybody may read these, with the way back in the message; what was
    /// held back for them goes live.
    func publish(_ names: [String], of item: CanvasService, held: Deployment? = nil, route: Route, toasts: Toasts) async throws -> Deployment? {
        #if os(iOS)
        if held != nil { guard await OwnerCheck.confirm("Deploy \(item.service.name)") else { return nil } }
        #endif
        try await set(names, public: true, of: item.id)
        toasts.show("\(listed(names)) \(names.count > 1 ? "are" : "is") meant to be public", action: "Put Back") {
            Task { do { try await self.set(names, public: false, of: item.id) } catch { toasts.fail(error) } }
        }
        guard let held else { return nil }
        return await began(try await again(held, ["unchecked": "true"]), item, route)
    }

    /// Changes one setting, such as the port a service listens on, and deploys that; where other changes wait
    /// already, their deployment takes it along.
    @discardableResult
    func use(_ path: String, _ value: JSONValue, for item: CanvasService, deploys: Bool = true, route: Route) async throws -> Deployment? {
        #if os(iOS)
        if deploys { guard await OwnerCheck.confirm("Deploy \(item.service.name)") else { return nil } }
        #endif
        try await client.changeConfig(of: item.id, query: query) { $0[path] = value }
        guard deploys else { await loadServices(); return nil }
        return try await begin(item, route: route)
    }

    private func began(_ deployment: Deployment?, _ item: CanvasService, _ route: Route) async -> Deployment? {
        if let deployment {
            show(started: deployment, of: item.id)
            DeployActivities.start(deployment, of: item.service, in: self)
        }
        await loadServices()
        return deployment
    }
}

extension Route {
    /// Leads to where a problem is mended.
    func open(_ fix: DeployProblem.Fix, of service: UUID) {
        switch fix {
        case .place(_, let place, let section, let target): open(service: service, at: place, section: section, target: target)
        case .pane(_, let pane): open(settings: pane)
        case .servers: home(.servers)
        case .latest, .port, .ownServer, .checks: break
        }
    }
}

extension Deployment {
    /// Served once and does not any more: it can be put back. The one the service is stopped with is started again.
    func isPast(_ item: CanvasService) -> Bool { ![.active, .crashed].contains(status) && !inProgress && wasLive && !isStopped(item) }
    func againLabel(_ item: CanvasService) -> String { isStopped(item) ? "Start" : "Redeploy" }
}

/// The way to what mends a failed deployment: a place, or the one press that does it.
struct FixButton: View {
    let fix: DeployProblem.Fix
    let item: CanvasService
    let project: ProjectModel
    let checks: URL?
    /// The deployment a press here began.
    let began: (Deployment) async -> Void
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL

    var body: some View {
        if fix == .checks {
            if let checks {
                Button { openURL(checks) } label: { HStack(spacing: 6) { Text(fix.label); Icon(.arrowUpRight, size: 16) } }.buttonStyle(.pill(.primary))
            }
        } else if session.canDeploy {
            switch fix {
            case .latest: WorkButton(fix.label, .primary) { if let started = try await project.act(.latest, on: nil, of: item, route: route) { await began(started) } }
            case .port(let port): WorkButton(fix.label, .primary) { if let started = try await project.use("networking.port", .number(Double(port)), for: item, route: route) { await began(started) } }
            case .ownServer: WorkButton(fix.label, .primary) { if let started = try await project.use("build.buildServer", .bool(false), for: item, route: route) { await began(started) } }
            default: Button(fix.label) { route.open(fix, of: item.id) }.buttonStyle(.pill(.primary))
            }
        }
    }
}

/// The items of a deployment's ⋯. `newest`: the latest is deployed from here, the live one, or the newest
/// where none is. `beside` stands as a button next to the menu already.
struct DeploymentItems: View {
    let project: ProjectModel
    let item: CanvasService
    let deployment: Deployment
    let newest: Bool
    /// It was held back, and can still go live as it is.
    var anyway = false
    var beside: DeployAct?
    /// The one that is asked about before it is put back.
    @Binding var asking: Deployment?
    let began: (Deployment) -> Void
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let d = deployment, source = item.config?.source
        // One act, by how it is. It is not said twice where a button beside the menu does it.
        let does: DeployAct = d.inProgress ? .cancel : d.isPast(item) ? .putBack : .redeploy
        if session.canDeploy {
            if does != beside { button(does == .cancel ? "Cancel" : does == .putBack ? "Put This One Back" : d.againLabel(item), does) }
            if anyway, beside != .anyway { button("Deploy Anyway", .anyway) }
            // Where a push deploys by itself, the newest commit is the live one.
            if newest, !d.inProgress, source?.type == "repo", source?.autoDeploy != true { button("Deploy Latest Commit", .latest) }
        }
        if let commit = d.source?.commit, !commit.isEmpty {
            Button("Copy Commit") { copy(commit, "Commit") }
        } else if let image = d.pulled {
            Button("Copy Image") { copy(image, "Image") }
        }
    }

    private func copy(_ text: String, _ what: String) {
        Clipboard.copy(text)
        toasts.show("\(what) copied")
    }

    private func button(_ label: String, _ act: DeployAct) -> some View {
        Button(label) {
            if act == .putBack, item.pending > 0 { asking = deployment; return }
            Task {
                do { if let started = try await project.act(act, on: deployment, of: item, route: route) { began(started) } } catch { toasts.fail(error) }
            }
        }
    }
}

extension View {
    /// Asks before a deployment is put back over changes that were never deployed.
    func putsBack(_ asking: Binding<Deployment?>, of item: CanvasService, in project: ProjectModel, began: @escaping (Deployment) -> Void) -> some View {
        dialog(item: asking, size: .small) { PutBackQuestion(project: project, item: item, deployment: $0, began: began) }
    }
}

private struct PutBackQuestion: View {
    let project: ProjectModel
    let item: CanvasService
    let deployment: Deployment
    let began: (Deployment) -> Void
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        QuestionFrame("Put This One Back?", text: "Changes that are not deployed yet are lost.", action: "Put Back") {
            guard let started = try await project.act(.putBack, on: deployment, of: item, route: route) else { return }
            dismiss()
            began(started)
        }
    }
}

/// Who asked for a deployment, as the workspace names them; nobody needs to be told what they did
/// themselves. Read only when somebody else did.
@MainActor
@Observable
final class DeployPeople {
    private var names: [UUID: String] = [:]
    @ObservationIgnored private var read = false

    private struct Answer: Decodable, Sendable {
        struct Member: Decodable, Sendable { let userId: UUID; let name: String }
        let members: [Member]
    }

    func load(for deployments: [Deployment], project: ProjectModel, session: Session) async {
        guard !read, let me = session.user?.id, let workspace = project.project?.workspaceId,
              deployments.contains(where: { $0.triggeredBy != nil && $0.triggeredBy != me }) else { return }
        read = true
        guard let answer: Answer = try? await project.client.get("/workspaces/\(workspace.uuidString)/members") else { return }
        names = Dictionary(answer.members.map { ($0.userId, $0.name) }) { first, _ in first }
    }

    func name(_ deployment: Deployment, session: Session) -> String? {
        deployment.triggeredBy.flatMap { $0 == session.user?.id ? nil : names[$0] }
    }
}
