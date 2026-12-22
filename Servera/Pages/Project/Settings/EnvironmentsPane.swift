import SwiftUI

/// The project's environments, the previews its pull requests get, and what GitHub is shown of a build.
struct EnvironmentsPane: View {
    let project: ProjectModel
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @State private var previews = PreviewsModel()
    @State private var fresh = FreshRow()
    @State private var all = false
    @State private var adding = false
    @State private var renaming: ProjEnvironment?
    @State private var deleting: ProjEnvironment?

    var body: some View {
        if let details = project.project {
            let admin = session.administers(project)
            Groups {
                environments(admin: admin)
                PreviewsGroup(project: project, model: previews, delete: { deleting = $0 }) {
                    if previews.known && previews.previews?.tellsGitHub(previews.reach) == true || details.githubBuildLogs { BuildLogs(project: project, on: details.githubBuildLogs, admin: admin) }
                }
            }
            .dialog(isPresented: $adding) {
                NewEnvironmentDialog(project: project) { id in
                    all = true
                    fresh.mark(id)
                }
            }
            .dialog(item: $renaming) { environment in RenameEnvironmentDialog(project: project, environment: environment) { fresh.mark(environment.id) } }
            .dialog(item: $deleting, size: .small) { DeleteEnvironmentDialog(project: project, environment: $0) { await previews.load(project) } }
            .task(id: project.id) { await previews.run(project) }
        }
    }

    /// Its own, and a preview that no pull request stands for, so that it can be deleted.
    private func environments(admin: Bool) -> some View {
        let own = project.environments.filter { $0.preview == nil }
        let listed = previews.previews.map { Set($0.previews.compactMap(\.environmentId)) }
        let lost = listed != nil || previews.failure != nil ? project.environments.filter { $0.preview != nil && listed?.contains($0.id) != true } : []
        let rows = own + lost
        return Pane("Environments") {
            ForEach(rows.firstOnes(all: all)) { environment in
                Group {
                    if admin {
                        Row(environment.name, value: environment.preview?.title, action: { open(environment) }) {
                            RowMenu("More for \(environment.name)") {
                                Button("Rename…") { renaming = environment }
                                // A project keeps one, and previews are copies of one.
                                if environment.preview != nil || own.count > 1 { Button("Delete…", role: .destructive) { deleting = environment } }
                            }
                        }
                    } else {
                        Row(environment.name, value: environment.preview?.title, action: { open(environment) })
                    }
                }
                .fresh(fresh.id == environment.id)
            }
            MoreRow(rows, all: $all)
            if admin { ActionRow("New Environment", icon: .plus) { adding = true } }
        }
    }

    private func open(_ environment: ProjEnvironment) { route.open(project: project.id, environment: environment.id) }
}

/// A failed build's last lines in its GitHub check (ADR 0064): off unless chosen, since everyone who
/// reads the repository reads the check. Public repositories never get them.
private struct BuildLogs: View {
    let project: ProjectModel
    let on: Bool
    let admin: Bool
    @State private var asking = false
    @State private var wanted: Bool?
    /// Why it could not be turned off.
    @State private var problem: String?

    private static let title = "Build logs on GitHub"

    var body: some View {
        Group {
            if admin {
                Row(Self.title, note: problem, tone: .danger) {
                    Toggle(isOn: Binding { wanted ?? on } set: { next in
                        problem = nil
                        if next { asking = true } else { Task { do { try await set(false) } catch { withAnimation(.surface) { problem = error.localizedDescription } } } }
                    }) { EmptyView() }
                        .toggleStyle(.design).accessibilityLabel(Self.title)
                }
            } else {
                Row(Self.title, value: on ? "On" : "Off")
            }
        }
        .confirm("Show Build Logs on GitHub?", isPresented: $asking,
                 text: "The last 50 lines of a failed build are shown with its commit, to everyone who can read the repository. Those of a public repository stay here.",
                 action: "Show", danger: false) {
            try await set(true)
            asking = false
        }
    }

    private func set(_ next: Bool) async throws {
        wanted = next
        defer { wanted = nil }
        try await project.client.patch("/projects/\(project.id.uuidString)", body: ["githubBuildLogs": next])
        await project.load()
    }
}
