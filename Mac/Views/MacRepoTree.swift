import SwiftUI

/// The repository's folders as a menu beside Root directory and Watch paths (pathSuggestions.ts):
/// folders under the root first, then the rest, from GET /git/tree.
struct MacRepoTreeMenu: View {
    enum Kind { case folders, patterns }

    let repo: String
    let branch: String
    let rootDir: String
    let kind: Kind
    var exclude: [String] = []
    /// Names the menu beside its icon.
    var showsTitle = false
    let pick: (String) -> Void
    @Environment(Session.self) private var session: Session?
    @State private var tree: Tree?
    @State private var failed = false

    struct Tree: Decodable, Sendable {
        struct Folder: Decodable, Sendable {
            let path: String
            let extensions: [String]?
        }
        let folders: [Folder]
        let truncated: Bool?
    }

    private var title: String { kind == .folders ? "Folders in the repository" : "Patterns from the repository" }

    var body: some View {
        Menu {
            Section(title) {
                if let tree {
                    let items = suggestions(tree).filter { !exclude.contains($0) }
                    if items.isEmpty { Text("None") }
                    ForEach(items.prefix(300), id: \.self) { item in
                        Button(item) { pick(item) }
                    }
                    if tree.truncated == true { Text("Only part of this repository was listed.") }
                } else {
                    Text(failed ? "The repository could not be read." : "Reading the repository…")
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: kind == .folders ? "folder" : "text.badge.plus")
                if showsTitle { Text(title).font(.caption) }
            }
            .contentShape(.rect)
        }
        .menuStyle(.button).toggleStyle(.automatic)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .foregroundStyle(Theme.fgMuted)
        .fixedSize()
        .help(title)
        .task(id: "\(repo)@\(branch)") { await load() }
    }

    private func load() async {
        guard let session, let workspace = session.workspace, !repo.isEmpty else { return }
        do {
            tree = try await session.client.get("/git/tree", query: ["repo": repo, "branch": branch, "workspace": workspace.id.uuidString])
            failed = false
        } catch {
            failed = true
        }
    }

    private func clean(_ root: String) -> String {
        var r = root.trimmingCharacters(in: .whitespaces)
        if r.hasPrefix("./") { r.removeFirst(2) }
        return r.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Folders under the root directory first, then the rest.
    private func rootFirst(_ folders: [Tree.Folder]) -> [Tree.Folder] {
        let root = clean(rootDir)
        guard !root.isEmpty else { return folders }
        let inRoot: (String) -> Bool = { $0 == root || $0.hasPrefix(root + "/") }
        return folders.filter { inRoot($0.path) } + folders.filter { !inRoot($0.path) }
    }

    private func suggestions(_ tree: Tree) -> [String] {
        let folders = rootFirst(tree.folders).filter { !$0.path.isEmpty }
        switch kind {
        case .folders:
            return folders.map { "/\($0.path)" }
        case .patterns:
            return folders.flatMap { f in ["/\(f.path)/**"] + (f.extensions ?? []).map { "/\(f.path)/**/*.\($0)" } }
        }
    }
}
