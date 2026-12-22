import SwiftUI

/// Repository addresses as the API takes them (lib/github.ts).
enum ProjRepoRef {
    /// owner/name, the way a GitHub repository is written.
    private static let github = #"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})/[A-Za-z0-9._-]{1,100}$"#
    private static let url = #"^https?://[^/\s?#]+/[^\s?#]+/[^\s?#]+$"#

    /// owner/name for GitHub (from what may be its address), any other server's repository by its address.
    static func name(_ repo: String) -> String {
        var r = repo.trimmingCharacters(in: .whitespaces)
        while r.hasSuffix("/") { r.removeLast() }
        if let range = r.range(of: #"^https://(www\.)?github\.com/"#, options: [.regularExpression, .caseInsensitive]) {
            r.removeSubrange(range)
            if r.hasSuffix(".git") { r.removeLast(4) }
        }
        return r
    }

    static func isRef(_ repo: String) -> Bool {
        let r = name(repo)
        return r.range(of: github, options: .regularExpression) != nil || r.range(of: url, options: .regularExpression) != nil
    }

    /// How a repository reads: owner/name on GitHub, host/path elsewhere.
    static func label(_ repo: String) -> String {
        var r = name(repo).replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
        if r.hasSuffix(".git") { r.removeLast(4) }
        return r
    }

    static func same(_ a: String, _ b: String) -> Bool { name(a).lowercased() == name(b).lowercased() }
}

/// The repository list of the workspace's Git accounts, loaded once per sheet.
@MainActor
@Observable
final class ProjRepoList {
    var repos: [ProjRepo]?
    var failure: String?
    var loading = false

    func load(_ client: APIClient, workspace: UUID?) async {
        guard let workspace else { failure = "No workspace"; return }
        loading = true
        defer { loading = false }
        do {
            let list: [ProjRepo] = try await client.get("/git/repos", query: ["workspace": workspace.uuidString])
            repos = list.sorted { $0.pushedAt > $1.pushedAt }
            failure = nil
        } catch {
            // A refresh that fails keeps the list it had.
            if repos == nil { failure = error.localizedDescription }
        }
    }
}

/// A field that opens the repository list (RepoPicker.tsx): the chosen one, or "Choose a repository".
struct ProjRepoField: View {
    let client: APIClient
    let workspace: UUID?
    @Binding var repo: String
    /// The repository's default branch, when it was picked from the list.
    let picked: (String?) -> Void
    var openAtOnce = false
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Repository").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            Button { open = true } label: {
                HStack(spacing: 10) {
                    ProjProviderMark(repo: repo)
                    Text(repo.isEmpty ? "Choose a repository" : ProjRepoRef.label(repo))
                        .foregroundStyle(repo.isEmpty ? Theme.fgSubtle : Theme.fg)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Repository")
            .accessibilityValue(repo)
        }
        .sheet(isPresented: $open) {
            ProjRepoSheet(client: client, workspace: workspace, value: repo) { chosen, branch in
                repo = chosen
                picked(branch)
                open = false
            }
        }
        .task { if openAtOnce, repo.isEmpty { open = true } }
    }
}

/// A Git provider's mark: GitHub's logo, a branch for the others.
struct ProjProviderMark: View {
    let repo: String
    var provider: String?

    var body: some View {
        let isGitHub = (provider ?? (ProjRepoRef.name(repo).contains("://") ? "git" : "github")) == "github"
        Group {
            if isGitHub, provider != nil || !repo.isEmpty {
                Image("logo-github").resizable().renderingMode(.template).scaledToFit()
            } else {
                Image(systemName: "arrow.triangle.branch").resizable().scaledToFit()
            }
        }
        .frame(width: 17, height: 17)
        .foregroundStyle(repo.isEmpty && provider == nil ? Theme.fgSubtle : Theme.fg)
        .accessibilityHidden(true)
    }
}

/// The repositories, searched as you type; what is typed, when it names a repository the list
/// lacks (a public one), is offered first as it is.
struct ProjRepoSheet: View {
    let client: APIClient
    let workspace: UUID?
    let value: String
    let pick: (String, String?) -> Void
    @State private var list = ProjRepoList()
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    CardList { rows }
                    HStack {
                        Spacer()
                        Button {
                            Task { await list.load(client, workspace: workspace) }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                                .symbolEffect(.rotate, isActive: list.loading)
                        }
                        .font(.ui.footnote)
                        .foregroundStyle(Theme.fgMuted)
                    }
                }
                .padding(16)
            }
            .background(Theme.bg)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search, or paste a repository's address")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Repository")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { await list.load(client, workspace: workspace) }
    }

    private var filtered: [ProjRepo] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return list.repos ?? [] }
        return (list.repos ?? []).filter { "\($0.fullName) \($0.connection ?? "") \($0.source)".lowercased().contains(q) }
    }

    @ViewBuilder
    private var rows: some View {
        let typed = ProjRepoRef.name(query)
        if ProjRepoRef.isRef(typed), !(list.repos ?? []).contains(where: { ProjRepoRef.same($0.source, typed) }) {
            Button { pick(typed, nil) } label: {
                HStack(spacing: 12) {
                    ProjProviderMark(repo: typed)
                    Text("Use \(Text(ProjRepoRef.label(typed)).fontWeight(.medium).foregroundStyle(Theme.fg))")
                        .foregroundStyle(Theme.fgMuted)
                        .lineLimit(1)
                    Spacer()
                }
                .font(.ui.subheadline)
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        if list.repos == nil, let failure = list.failure {
            Text("Connect GitHub, GitLab, Gitea or Forgejo to list your repositories, or paste a public one's address.")
                .font(.ui.footnote)
                .foregroundStyle(Theme.fgMuted)
                .accessibilityHint(failure)
                .padding(14)
        } else if list.repos == nil {
            ForEach(0..<5, id: \.self) { i in
                HStack(spacing: 12) {
                    SkeletonBlock(radius: 8).frame(width: 16, height: 16)
                    SkeletonBlock().frame(width: [160, 110, 190, 130, 150][i], height: 11)
                    Spacer()
                    SkeletonBlock().frame(width: 48, height: 9)
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
            }
        } else if filtered.isEmpty {
            OldEmptyRow(text: (list.repos ?? []).isEmpty ? "Your Git accounts have no repositories yet." : "No repository matches. Paste its address.")
        }
        ForEach(filtered) { r in
            Button { pick(r.source, r.defaultBranch) } label: {
                HStack(spacing: 12) {
                    ProjProviderMark(repo: r.source, provider: r.provider)
                    Text(r.fullName).font(.ui.subheadline).foregroundStyle(Theme.fg).lineLimit(1)
                    Spacer(minLength: 8)
                    if r.private {
                        Image(systemName: "lock").font(.ui.caption).foregroundStyle(Theme.fgSubtle).accessibilityLabel("Private")
                    }
                    Text(projRelative(r.pushedAt)).font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                    Image(systemName: "checkmark").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fg)
                        .opacity(ProjRepoRef.same(r.source, value) ? 1 : 0)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

/// The repository's branches, read from its Git server, the default one first and marked
/// (BranchPicker): never typed; without a repository there is nothing to pick, and when the
/// branches cannot be read the default branch is built.
struct ProjBranchField: View {
    let client: APIClient
    let workspace: UUID?
    let repo: String
    @Binding var branch: String
    @State private var answer: ProjBranches?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Branch").font(.ui.footnote.weight(.medium)).foregroundStyle(Theme.fgMuted)
            if let answer {
                let sorted = [answer.defaultBranch] + answer.branches.filter { $0 != answer.defaultBranch }
                Menu {
                    Picker("Branch", selection: Binding(get: { branch.isEmpty ? answer.defaultBranch : branch }, set: { branch = $0 })) {
                        ForEach(sorted, id: \.self) { b in
                            Text(b == answer.defaultBranch ? "\(b) (default)" : b).tag(b)
                        }
                    }
                } label: { field(branch.isEmpty ? answer.defaultBranch : branch, muted: false) }
            } else {
                field(branch.isEmpty ? (ProjRepoRef.isRef(repo) ? "Default branch" : "Choose a repository first") : branch,
                      muted: branch.isEmpty, loading: ProjRepoRef.isRef(repo) && failure == nil)
                if let failure {
                    Text("Its branches could not be read: \(failure)").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
            }
        }
        .task(id: repo) { await load() }
    }

    private func field(_ text: String, muted: Bool, loading: Bool = false) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.branch").font(.ui.footnote).foregroundStyle(Theme.fgSubtle)
            if loading {
                SkeletonBlock().frame(width: 90, height: 11)
            } else {
                Text(text).font(muted ? .body : .body.monospaced()).foregroundStyle(muted ? Theme.fgSubtle : Theme.fg).lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.up.chevron.down").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Theme.field, in: .rect(cornerRadius: Theme.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
        .contentShape(.rect)
    }

    private func load() async {
        answer = nil
        failure = nil
        let name = ProjRepoRef.name(repo)
        guard ProjRepoRef.isRef(name), let workspace else { return }
        do {
            answer = try await client.get("/git/branches", query: ["repo": name, "workspace": workspace.uuidString])
        } catch {
            failure = error.localizedDescription
        }
    }
}
