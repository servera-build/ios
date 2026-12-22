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
            .toggleStyle(.automatic)
            .buttonStyle(QuietRound())
            .accessibilityLabel("\(hint): \(label.text)")
            #if os(macOS)
            .help(hint)
            #endif
    }
}

/// The workspace at the start of the path (ADR 0042). Someone alone in the only one sees the product's
/// name; a second workspace, another person, an invitation or another installation makes it a menu.
struct WorkspaceMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route

    var body: some View {
        let shared = session.workspaces.count > 1 || !session.invitations.isEmpty || session.alone == false
        let others = app.installations.count > 1
        if shared || others {
            let workspace = shared ? session.workspace : nil
            PathMenu(label: PathLabel(workspace?.name ?? model.installation.title, menu: true, news: !session.invitations.isEmpty,
                                      image: (workspace?.logo).flatMap { $0.isEmpty ? nil : $0 }.map { AnyView(ProjectLogo(address: $0, installation: model.installation, size: 20)) }),
                     hint: workspace == nil ? "Installation" : "Workspace") {
                if !session.invitations.isEmpty {
                    Section { ForEach(session.invitations) { invitation in Button("Join \(invitation.workspace ?? "Workspace")…") { route.dialog = .invitation(invitation) } } }
                }
                // Alone in one workspace, there is none to choose.
                if shared { Section { WorkspaceChoice() } }
                if others { Section(shared ? "Installations" : "") { InstallationChoice() } }
                Section {
                    if shared, session.workspace != nil { Button("People") { route.open(settings: .people) } }
                    // Workspaces run on the installation's servers: its administrator makes them.
                    if session.isAdmin { Button("New Workspace…") { route.dialog = .newWorkspace } }
                }
            }
        } else {
            // Until it is known who else is here, nothing: the name would be replaced by another.
            PathLabel("Servera").opacity(session.alone == nil ? 0 : 1).animation(.surface, value: session.alone)
        }
    }
}

/// The workspaces of the installation, with a check at the one in view.
struct WorkspaceChoice: View {
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route

    var body: some View {
        ForEach(session.workspaces) { workspace in
            Toggle(workspace.name, isOn: chosen(workspace.id == session.workspace?.id) {
                session.workspaceID = workspace.id
                route.home()
            })
        }
    }
}

/// The installations this device knows.
struct InstallationChoice: View {
    @Environment(AppModel.self) private var app
    @Environment(InstallationModel.self) private var model

    var body: some View {
        ForEach(app.installations) { other in
            Toggle(other.title, isOn: chosen(other.id == model.installation.id) { app.select(other.id) })
        }
    }
}

/// A menu's row with a check while it is the one in view.
@MainActor
func chosen(_ on: Bool, _ choose: @escaping () -> Void) -> Binding<Bool> {
    Binding(get: { on }, set: { _ in if !on { choose() } })
}

/// The project in view, with the others of its workspace in the order they stand on Projects. On a phone there is room for
/// one name: its menu holds the environments too.
struct ProjectMenu: View {
    let project: ProjectModel
    let name: String
    @Environment(InstallationModel.self) private var model
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @State private var asked: EnvironmentAsked?
    @Environment(\.isWide) private var wide
    @Environment(\.isTight) private var tight

    var body: some View {
        let this = model.project(project.id), several = project.environments.count > 1, both = several && !wide
        // Beside an environment, both names give up their arrow where there is little room.
        PathMenu(label: PathLabel(name, menu: !several || !tight, image: (this?.logo).flatMap { $0.isEmpty ? nil : $0 }.map {
            AnyView(ProjectLogo(address: $0, installation: model.installation, size: 20))
        }, under: both && project.environment?.id != project.opening?.id ? project.environment?.short : nil), hint: "Project") {
            if both { EnvironmentChoice(project: project) }
            Section {
                ForEach((model.projects(in: this?.workspaceId) ?? []).byUse) { other in
                    Toggle(isOn: chosen(other.id == project.id) { route.open(project: other.id, at: route.place.projectPlace) }) {
                        Text(other.name)
                        // Only what is not as it should be needs words.
                        let note = ProjectNote(other)
                        if note.tone == .danger || note.tone == .warning { Text(note.whole) }
                    }
                }
            }
            if both { Section { EnvironmentActions(project: project, asked: $asked) } }
            if session.workspaces.first(where: { $0.id == this?.workspaceId })?.role != "viewer" {
                Section { Button("New Project") { route.show(.newProject) } }
            }
        }
        .modifier(EnvironmentDialogs(project: project, asked: $asked))
    }
}

/// The environment in view: only where there is more than one is there anything to say.
struct EnvironmentMenu: View {
    let project: ProjectModel
    /// Something in it is open, whose name comes after it.
    var leads = false
    @State private var asked: EnvironmentAsked?
    @Environment(\.isTight) private var tight
    @Environment(\.isBrief) private var brief

    var body: some View {
        let here = project.environment
        PathMenu(label: PathLabel((brief ? here?.short : here?.label) ?? "", leads: leads, menu: !tight,
                                  image: here?.preview == nil ? nil : AnyView(Icon(.gitPullRequest, size: 16).foregroundStyle(.fgMuted)), most: 224), hint: "Environment") {
            EnvironmentChoice(project: project)
            Section { EnvironmentActions(project: project, asked: $asked) }
        }
        .modifier(EnvironmentDialogs(project: project, asked: $asked))
    }
}

/// The environments of a project, and its pull requests.
private struct EnvironmentChoice: View {
    let project: ProjectModel
    @Environment(Route.self) private var route

    var body: some View {
        let own = project.environments.filter { $0.preview == nil }, previews = project.environments.filter { $0.preview != nil }
        Section { ForEach(own) { row($0) } }
        if !previews.isEmpty { Section("Pull Requests") { ForEach(previews) { row($0) } } }
    }

    private func row(_ environment: ProjEnvironment) -> some View {
        Toggle(environment.label, isOn: chosen(environment.id == project.environmentID) { route.go { $0.environment = environment.id } })
    }
}

private enum EnvironmentAsked { case new, sync }

private struct EnvironmentActions: View {
    let project: ProjectModel
    @Binding var asked: EnvironmentAsked?
    @Environment(Session.self) private var session

    var body: some View {
        if let url = (project.environment?.preview?.url).flatMap(URL.init(string:)) { Link("Open Pull Request", destination: url) }
        if session.deploys(in: project) { Button("Sync \(project.environment.map { $0.preview == nil ? $0.name : "This Environment" } ?? "") From…") { asked = .sync } }
        if session.administers(project) { Button("New Environment…") { asked = .new } }
    }
}

private struct EnvironmentDialogs: ViewModifier {
    let project: ProjectModel
    @Binding var asked: EnvironmentAsked?

    func body(content: Content) -> some View {
        content
            .dialog(isPresented: when(.new)) { NewEnvironmentDialog(project: project) }
            .dialog(isPresented: when(.sync), size: .large) { SyncDialog(project: project) }
    }

    private func when(_ what: EnvironmentAsked) -> Binding<Bool> { Binding(get: { asked == what }, set: { asked = $0 ? what : nil }) }
}

/// The service or volume in view, with the project's other services.
struct ServiceMenu: View {
    let project: ProjectModel
    let place: Place
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model
    @Environment(\.isWide) private var wide
    @Environment(\.isTight) private var tight
    @Environment(\.isBrief) private var brief

    /// Where the path has no room for the environment, one that is not the usual one stands under the name.
    private var under: String? {
        guard !wide || tight || brief, let here = project.environment, here.id != project.opening?.id else { return nil }
        return here.short
    }

    var body: some View {
        let volume = project.item(volume: place.volume), item = project.item(place.service)
        let preview = model.preview(place.service, in: project.id)
        let name = volume.flatMap { v in v.volumes?.first { $0.id == place.volume }?.name } ?? item?.service.name ?? preview?.name ?? ""
        let image = volume != nil ? AnyView(Icon(.hardDrive, size: 18)) : item.map { AnyView(ServiceIcon($0, size: 20)) } ?? preview.map { AnyView(ServiceIcon($0, size: 20)) }
        let others = project.services ?? []
        // Alone in its project, it is only its name.
        if others.count < 2 {
            PathLabel(name, image: image, under: under)
        } else {
            PathMenu(label: PathLabel(name, menu: true, image: image, under: under), hint: volume == nil ? "Service" : "Volume") {
                ForEach(others.sorted { $0.service.name.localizedStandardCompare($1.service.name) == .orderedAscending }) { other in
                    Toggle(isOn: chosen(volume == nil && other.id == place.service) { route.open(service: other.id, at: route.place.servicePlace) }) {
                        Text(other.service.name)
                        if other.condition.word.tone == .danger || other.condition.word.tone == .warning { Text(other.condition.word.label) }
                    }
                }
            }
        }
    }
}
