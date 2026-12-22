import SwiftUI

/// A drop read and planned, waiting for the person's word.
struct MacDropReviewItem: Identifiable {
    let id = UUID()
    let tree: any DropTree
    let plan: DropPlan
    let target: DropTarget
    /// The repository the folder is a clone of, when it is one.
    let git: DropGit?
    /// The dropped file, kept open for reading until the review ends.
    let url: URL
    let scoped: Bool
}

/// A folder for an installation that does not plan one (from before ADR 0106): this Mac reads it, plans it
/// and makes what it becomes, step by step (ADR 0083).
struct MacOlderDrop: ViewModifier {
    @Binding var ask: FolderAsk?
    @State private var review: MacDropReviewItem?
    @State private var reading = false
    @State private var working = false
    @Environment(InstallationModel.self) private var model
    @Environment(Route.self) private var route
    @Environment(Toasts.self) private var toasts

    func body(content: Content) -> some View {
        content
            .overlay {
                if reading {
                    HStack(spacing: 10) {
                        Spinner(size: 14)
                        Text("Reading the Folder").type(.body, .medium)
                    }
                    .foregroundStyle(.fg)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glass()
                    .transition(.opacity)
                }
            }
            .dialog(item: Binding { review } set: { if $0 == nil { finish(nil) } }, size: .large, locked: working) { item in
                MacDropReview(installation: model.installation, item: item, working: $working) { finish($0) }
            }
            .onChange(of: ask) {
                guard let given = ask, let url = given.urls.first else { return }
                ask = nil
                read(url, for: given.place ?? FolderPlace())
            }
    }

    private func read(_ url: URL, for place: FolderPlace) {
        guard FolderWork.isFolder(url) || url.pathExtension.lowercased() == "zip" else { return toasts.fail("Drop a folder or a .zip") }
        let target = DropTarget(projectID: place.project, environmentID: place.environment, projectName: model.project(place.project)?.name, workspaceID: place.workspace)
        let scoped = url.startAccessingSecurityScopedResource()
        route.adding = nil
        withAnimation(.panel) { reading = true }
        Task {
            do {
                let (tree, plan, git) = try await Task.detached(priority: .userInitiated) { () throws -> (any DropTree, DropPlan, DropGit?) in
                    let isZip = url.pathExtension.lowercased() == "zip"
                    if isZip {
                        let tree = try ZipTree(url: url)
                        return (tree, DropPlanner.plan(tree), DropGit.read(folder: nil, tree: tree))
                    }
                    let tree = try FolderTree(url: url, prune: DropPlanner.prune)
                    return (tree, DropPlanner.plan(tree, pruned: tree.pruned), DropGit.read(folder: url, tree: tree))
                }.value
                withAnimation(.panel) { reading = false }
                review = MacDropReviewItem(tree: tree, plan: plan, target: target, git: git, url: url, scoped: scoped)
            } catch {
                withAnimation(.panel) { reading = false }
                if scoped { url.stopAccessingSecurityScopedResource() }
                toasts.fail(error)
            }
        }
    }

    private func finish(_ run: DropRun?) {
        if let review, review.scoped { review.url.stopAccessingSecurityScopedResource() }
        review = nil
        working = false
        guard let run, let id = run.projectID else { return }
        Task {
            let project = model.open(id)
            await model.load()
            await project.loadServices()
            let one = run.single
            route.arrive(at: HomeCreated(projectID: id, environmentID: run.environmentID, serviceID: one?.service), on: one == nil ? .overview : .deployments, deployment: one?.deployment)
        }
    }
}
