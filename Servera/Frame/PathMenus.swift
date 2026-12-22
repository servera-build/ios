import SwiftUI

// The menus behind the names of the path.

/// A menu in the bar, in the bar's own look.
private struct PathMenu<Content: View>: View {
    let label: PathLabel
    let hint: String
    @ViewBuilder var content: Content

    var body: some View {
        Menu { content } label: { label }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(QuietRound())
            .accessibilityLabel("\(hint): \(label.text)")
            #if os(macOS)
            .help(hint)
            #endif
    }
}

/// What the installation is called here: alone in one workspace of one installation it is only
/// "Servera"; with more of either, or an invitation, a menu.
struct WorkspaceMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts

    private var several: Bool { session.workspaces.count > 1 || !session.invitations.isEmpty }

    var body: some View {
        if several || app.installations.count > 1 {
            PathMenu(label: PathLabel(several ? session.workspace?.name ?? "" : model.installation.title, menu: true,
                                      image: session.invitations.isEmpty ? nil : AnyView(Dot(.change, label: "Invitation"))),
                     hint: "Workspace") {
                if !session.invitations.isEmpty {
                    Section("Invitations") {
                        ForEach(session.invitations) { invitation in
                            Menu(invitation.workspace ?? "Workspace") {
                                Button("Join") { Task { await answer(invitation, join: true) } }
                                Button("Decline", role: .destructive) { Task { await answer(invitation, join: false) } }
                            }
                        }
                    }
                }
                if session.workspaces.count > 1 {
                    Section("Workspaces") {
                        ForEach(session.workspaces) { workspace in
                            Toggle(isOn: chosen(workspace.id == session.workspace?.id) { session.workspaceID = workspace.id }) {
                                Text(workspace.name)
                                if let projects = model.projects(in: workspace.id) { Text(Format.plural(projects.count, "project")) }
                            }
                        }
                    }
                }
                if app.installations.count > 1 {
                    Section("Installations") {
                        ForEach(app.installations) { other in
                            Toggle(other.title, isOn: chosen(other.id == model.installation.id) { app.select(other.id) })
                        }
                    }
                }
                Section {
                    Button("People…") { route.open(settings: .people) }
                }
            }
        } else {
            PathLabel("Servera")
        }
    }

    private func answer(_ invitation: Session.Invitation, join: Bool) async {
        struct Accepted: Decodable, Sendable { let workspaceId: UUID }
        let path = "/me/invites/\(invitation.id.uuidString)"
        do {
            if join {
                let accepted: Accepted = try await session.client.call("POST", "\(path)/accept", body: Empty())
                await session.load()
                session.workspaceID = accepted.workspaceId
            } else {
                try await session.client.send("POST", "\(path)/decline")
                await session.load()
            }
        } catch { toasts.fail(error) }
    }
}

/// A menu's row with a check while it is the one in view.
@MainActor
func chosen(_ on: Bool, _ choose: @escaping () -> Void) -> Binding<Bool> {
    Binding(get: { on }, set: { _ in if !on { choose() } })
}

/// The project in view, with the others of its workspace.
struct ProjectMenu: View {
    let project: ProjectModel
    let name: String
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route

    var body: some View {
        let this = model.project(project.id)
        PathMenu(label: PathLabel(name, menu: true, image: (this?.logo).flatMap { $0.isEmpty ? nil : $0 }.map {
            AnyView(ProjectLogo(address: $0, installation: model.installation, size: 20))
        }), hint: "Project") {
            Section {
                ForEach((model.projects(in: this?.workspaceId) ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { other in
                    Toggle(isOn: chosen(other.id == project.id) { route.open(project: other.id, at: route.place.projectPlace) }) {
                        Text(other.name)
                        if let text = ProjectNote(other).text { Text(text) }
                    }
                }
            }
            Section { Button("New Project…") { route.show(.newProject) } }
        }
    }
}

/// The environment in view: only where there is more than one is there anything to say.
struct EnvironmentMenu: View {
    let project: ProjectModel
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @State private var adding = false
    @State private var syncing = false

    var body: some View {
        let own = project.environments.filter { $0.preview == nil }, previews = project.environments.filter { $0.preview != nil }
        PathMenu(label: PathLabel(project.environment?.label ?? "", menu: true), hint: "Environment") {
            Section { ForEach(own) { row($0) } }
            if !previews.isEmpty { Section("Pull Requests") { ForEach(previews) { row($0) } } }
            Section {
                if project.environments.count > 1, session.deploys(in: project) { Button("Sync From…") { syncing = true } }
                if session.administers(project) { Button("New Environment…") { adding = true } }
            }
        }
        .dialog(isPresented: $adding) { NewEnvironmentDialog(project: project) }
        .dialog(isPresented: $syncing, size: .large) { SyncDialog(project: project) }
    }

    private func row(_ environment: ProjEnvironment) -> some View {
        Toggle(environment.label, isOn: chosen(environment.id == project.environmentID) { route.go { $0.environment = environment.id } })
    }
}

/// The service or volume in view, with the project's other services.
struct ServiceMenu: View {
    let project: ProjectModel
    let place: Place
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model

    var body: some View {
        let volume = project.item(volume: place.volume), item = project.item(place.service)
        let preview = model.preview(place.service, in: project.id)
        let name = volume.flatMap { v in v.volumes?.first { $0.id == place.volume }?.name } ?? item?.service.name ?? preview?.name ?? ""
        PathMenu(label: PathLabel(name, menu: true, image: volume != nil ? AnyView(Icon(.hardDrive, size: 18))
            : item.map { AnyView(ServiceIcon($0, size: 20)) } ?? preview.map { AnyView(ServiceIcon($0, size: 20)) }), hint: "Service") {
            ForEach((project.services ?? []).sorted { $0.service.name.localizedStandardCompare($1.service.name) == .orderedAscending }) { other in
                Toggle(isOn: chosen(other.id == place.service) { route.open(service: other.id, at: route.place.servicePlace) }) {
                    Text(other.service.name)
                    // Only what is not as it should be needs a word.
                    if other.condition.word.tone != .success { Text(other.condition.word.label) }
                }
            }
        }
    }
}
