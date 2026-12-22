import SwiftUI

extension View {
    /// Takes a folder or an archive dropped anywhere on it from Finder: a new project, or with `project` more
    /// of it. A Compose file brings its services.
    func takesFolders(_ project: ProjectModel? = nil) -> some View {
        #if os(macOS)
        modifier(TakesFolders(project: project))
        #else
        self
        #endif
    }

    /// Marks a project's card as a place a folder can be dropped on.
    func takesFolder(into project: UUID) -> some View {
        #if os(macOS)
        macDropCard(project)
        #else
        self
        #endif
    }
}

extension Route {
    /// Goes to what was just made: the service, or the project's map.
    func arrive(at made: HomeCreated, on place: ServicePlace = .overview, deployment: UUID? = nil) {
        go { p in
            p.page = nil
            p.leaveProject()
            p.home = .projects
            p.project = made.projectID
            p.environment = made.environmentID
            p.projectPlace = .services
            p.service = made.serviceID
            p.servicePlace = place
            p.deployment = deployment
        }
    }
}

#if os(macOS)
private struct TakesFolders: ViewModifier {
    let project: ProjectModel?
    @Environment(InstallationModel.self) private var model
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts

    @ViewBuilder
    func body(content: Content) -> some View {
        if AddSurface.mayAdd(project, session, model) { taking(content) } else { content }
    }

    private func taking(_ content: Content) -> some View {
        content.macFolderDrop(place: place, projects: project == nil && route.place.home == .projects ? model.projects(in: session.workspace?.id) ?? [] : [], any: model.plansFolders == true,
                              otherFile: compose) { route.folder = FolderAsk(urls: $0, place: $1) }
    }

    private var place: MacDropPlace {
        guard let project, let environment = project.environmentID else { return .projects(workspaceID: session.workspace?.id) }
        return .project(id: project.id, name: model.project(project.id)?.name ?? "", environmentID: environment)
    }

    /// A Compose file: the page that shows what it becomes.
    private func compose(_ url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= 256 * 1024, let text = String(data: data, encoding: .utf8) else {
            toasts.fail("The file could not be read, or is larger than 256 KiB")
            return false
        }
        route.compose = text
        route.show(.importCompose(project: project?.id))
        return true
    }
}
#endif
