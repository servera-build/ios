import SwiftUI

/// "A Git repository", wherever it lives: GitHub's mark, and GitLab's over its corner with a cut between the two.
struct GitReposMark: View {
    var size: CGFloat = 20

    var body: some View {
        let part = size * 0.625
        ZStack(alignment: .topLeading) {
            ProviderShape(d: Self.github, box: 24).fill(.fg).frame(width: part, height: part)
            ZStack {
                ProviderShape(d: Self.gitlab, box: 24).fill(.black)
                ProviderShape(d: Self.gitlab, box: 24).stroke(.black, style: StrokeStyle(lineWidth: part / 6, lineJoin: .round))
            }
            .frame(width: part, height: part).offset(x: size - part, y: size - part).blendMode(.destinationOut)
            ProviderShape(d: Self.gitlab, box: 24).fill(Shade(0xFC6D26).color).frame(width: part, height: part).offset(x: size - part, y: size - part)
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .compositingGroup()
        .accessibilityHidden(true)
    }

    private static let github = "M12 .3a12 12 0 0 0-3.8 23.38c.6.12.83-.26.83-.57L9 21.07c-3.34.72-4.04-1.61-4.04-1.61-.55-1.39-1.34-1.76-1.34-1.76-1.08-.74.09-.73.09-.73 1.2.09 1.83 1.24 1.83 1.24 1.07 1.83 2.81 1.3 3.5 1 .1-.78.42-1.31.76-1.61-2.67-.3-5.47-1.33-5.47-5.93 0-1.31.47-2.38 1.24-3.22-.14-.3-.54-1.52.1-3.18 0 0 1-.32 3.3 1.23a11.5 11.5 0 0 1 6 0c2.28-1.55 3.29-1.23 3.29-1.23.64 1.66.24 2.88.12 3.18a4.65 4.65 0 0 1 1.23 3.22c0 4.61-2.8 5.63-5.48 5.92.42.36.81 1.1.81 2.22l-.01 3.29c0 .31.2.69.82.57A12 12 0 0 0 12 .3"
    /// Simple Icons (CC0-1.0).
    private static let gitlab = "m23.6004 9.5927-.0337-.0862L20.3.9814a.851.851 0 0 0-.3362-.405.8748.8748 0 0 0-.9997.0539.8748.8748 0 0 0-.29.4399l-2.2055 6.748H7.5375l-2.2057-6.748a.8573.8573 0 0 0-.29-.4412.8748.8748 0 0 0-.9997-.0537.8585.8585 0 0 0-.3362.4049L.4332 9.5015l-.0325.0862a6.0657 6.0657 0 0 0 2.0119 7.0105l.0113.0087.03.0213 4.976 3.7264 2.462 1.8633 1.4995 1.1321a1.0085 1.0085 0 0 0 1.2197 0l1.4995-1.1321 2.4619-1.8633 5.006-3.7489.0125-.01a6.0682 6.0682 0 0 0 2.0094-7.003z"
}

/// Whose a repository is: GitHub's mark, the mark of a Git server that has one, or a branch.
struct GitMark: View {
    let repo: String
    var provider: String?
    var size: CGFloat = 18

    var body: some View {
        let provider = provider ?? (repo.isEmpty ? "github" : Self.provider(of: repo))
        Group {
            if provider == "github" {
                Image("logo-github").resizable().renderingMode(.template).scaledToFit().padding(1)
            } else if let provider, TemplateMark.has(provider) {
                TemplateMark(icon: provider, size: size)
            } else {
                Icon(.gitBranch, size: size)
            }
        }
        .foregroundStyle(.fg)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static let names = ["github": "GitHub", "gitlab": "GitLab", "gitea": "Gitea", "forgejo": "Forgejo"]

    /// The provider a repository's address points at, when the address says it; nil for plain Git.
    static func provider(of repo: String) -> String? {
        if SvcRepo.isGitHub(repo) { return "github" }
        let host = URL(string: repo)?.host()?.lowercased() ?? ""
        return host == "codeberg.org" ? "forgejo" : host.split(whereSeparator: { ".-".contains($0) }).map(String.init).first { names[$0] != nil && $0 != "github" }
    }
}

/// The repositories of the Git accounts the workspace may use, the one last worked on first, found by
/// typing. What is typed, when it names a repository the list lacks (a public one, or one on a server
/// that is not connected), is offered first as it is.
struct RepositoryList: View {
    var value = ""
    let pick: (String, String?) -> Void

    private struct Repository: Decodable, Sendable, Identifiable {
        let fullName: String
        let `private`: Bool?
        let defaultBranch: String?
        let cloneUrl: String?
        let pushedAt: Date?
        let provider: String?
        let connection: String?

        /// What it becomes in a service's source: GitHub's owner/name, the address elsewhere.
        var source: String { provider == nil || provider == "github" || (cloneUrl ?? "").isEmpty ? fullName : cloneUrl! }
        var id: String { source }
    }

    @Environment(ServiceSettings.self) private var settings
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss
    @State private var repositories: [Repository]?
    @State private var failure: String?
    @State private var query = ""

    private var hits: [Repository] {
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !typed.isEmpty else { return repositories ?? [] }
        return (repositories ?? []).filter { "\($0.fullName) \($0.connection ?? "") \($0.source)".lowercased().contains(typed) }
    }

    private var typed: String? {
        let name = SvcRepo.name(query)
        return SvcRepo.isRef(name) && !(repositories ?? []).contains { same($0.source, name) } ? name : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Field("Search", text: $query, prompt: "Search, or paste a repository’s address", focusesFirst: true) {
                if let typed { pick(typed, nil) } else if let first = hits.first { pick(first.source, first.defaultBranch) }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let typed {
                        PickRow { pick(typed, nil) } label: {
                            GitMark(repo: typed)
                            Text("Use \(SvcRepo.label(typed))")
                        }
                    }
                    if repositories == nil, failure == nil {
                        ForEach(0..<6, id: \.self) { i in
                            HStack(spacing: 12) {
                                Skeleton(width: 18, height: 18, radius: 9)
                                Skeleton(width: [160, 112, 192, 128, 144, 176][i])
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: Size.target + 8)
                        }
                    } else if repositories == nil {
                        nothing("Connect GitHub, GitLab, Gitea or Forgejo to list your repositories, or paste a public one’s address.")
                    } else if hits.isEmpty, typed == nil {
                        nothing(repositories!.isEmpty ? "Your Git accounts have no repositories yet." : "No repository matches. Paste its address.")
                    }
                    ForEach(hits) { repository in
                        PickRow(on: same(repository.source, value)) { pick(repository.source, repository.defaultBranch) } label: {
                            GitMark(repo: repository.source, provider: repository.provider)
                            Text(repository.fullName).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if repository.private == true { Icon(.lock, size: 14).foregroundStyle(.fgSubtle).accessibilityLabel("Private") }
                            if let at = repository.pushedAt { Text(Format.ago(at)).type(.caption).foregroundStyle(.fgSubtle) }
                        }
                    }
                }
            }
            .frame(height: 320)
            .padding(.horizontal, -10)
            HStack {
                if settings.session.isAdmin || settings.canEdit {
                    Button("Git Servers") {
                        dismiss()
                        route.open(settings: .sources)
                    }
                    .buttonStyle(.pill(.ghost, .small))
                }
                Spacer(minLength: 0)
                WorkButton("Refresh", .ghost, .small) { await load() }
            }
            .padding(.horizontal, -14)
        }
        .task { await load() }
    }

    private func nothing(_ text: String) -> some View {
        Text(text).type(.body).foregroundStyle(.fgMuted).multilineTextAlignment(.center).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.vertical, 24)
    }

    private func same(_ a: String, _ b: String) -> Bool { SvcRepo.name(a).lowercased() == SvcRepo.name(b).lowercased() }

    private func load() async {
        guard let workspace = settings.session.workspace?.id else { return }
        do {
            let list: [Repository] = try await settings.client.get("/git/repos", query: ["workspace": workspace.uuidString])
            repositories = list.sorted { ($0.pushedAt ?? .distantPast) > ($1.pushedAt ?? .distantPast) }
        } catch is CancellationError {
        } catch {
            // Reading them again and failing keeps the list there was.
            failure = error.localizedDescription
        }
    }
}

/// Another repository for a service that has one.
struct RepositoryDialog: View {
    let value: String
    let pick: (String, String?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DialogFrame("Repository") {
            RepositoryList(value: value) { repo, branch in
                pick(repo, branch)
                dismiss()
            }
        }
    }
}

/// The branches of a repository, read from its Git server, the default one first and marked. A branch
/// is not typed: when they cannot be read, the default one is built, or the one already set.
struct BranchField: View {
    let repo: String
    let value: String
    let pick: (String) -> Void

    private struct Branches: Decodable, Sendable { let defaultBranch: String?; let branches: [String]? }
    private struct Branch: Identifiable, Sendable { let id: String }

    @Environment(ServiceSettings.self) private var settings
    @State private var answer: Branches?
    @State private var failure: String?
    @State private var searching = false

    /// More than a menu can show at a glance are searched instead.
    private static let most = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let answer {
                let first = answer.defaultBranch ?? "", shown = value.isEmpty ? first : value
                let all = (first.isEmpty ? [] : [first]) + (answer.branches ?? []).filter { $0 != first }
                if all.count > Self.most {
                    Button { searching = true } label: { face(shown) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Branch").accessibilityValue(shown)
                        .dialog(isPresented: $searching, size: .small) {
                            SearchList("Branch", prompt: "Find a branch", none: "No branch matches", items: all.map(Branch.init), chosen: shown, text: \.id) { branch in
                                Text(branch.id).type(.caption, mono: true).truncationMode(.middle)
                                if branch.id == first { Text("default").type(.caption).foregroundStyle(.fgSubtle) }
                            } pick: { pick($0.id) }
                        }
                } else {
                    Menu {
                        ForEach(all, id: \.self) { branch in
                            Toggle(branch == first ? "\(branch) (default)" : branch, isOn: chosen(branch == shown) { pick(branch) })
                        }
                    } label: { face(shown) }
                        .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain)
                        .accessibilityLabel("Branch").accessibilityValue(shown)
                }
            } else {
                FieldFace(arrow: false) {
                    if failure == nil, value.isEmpty { Skeleton(width: 96) } else {
                        Text(value.isEmpty ? "Default branch" : value).type(value.isEmpty ? .body : .caption, mono: !value.isEmpty)
                            .foregroundStyle(value.isEmpty ? .fgSubtle : .fg).lineLimit(1).truncationMode(.middle)
                    }
                }
                .opacity(failure == nil || !value.isEmpty ? 1 : 0.6)
                if let failure {
                    Text("Its branches could not be read: \(failure)").type(.caption).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task(id: repo) { await load() }
    }

    private func face(_ branch: String) -> some View {
        FieldFace { Text(branch).type(.caption, mono: true).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle) }
    }

    private func load() async {
        answer = nil
        failure = nil
        guard SvcRepo.isRef(repo), let workspace = settings.session.workspace?.id else { return }
        do {
            answer = try await settings.client.get("/git/branches", query: ["repo": repo, "workspace": workspace.uuidString])
        } catch is CancellationError {
        } catch { failure = error.localizedDescription }
    }
}

/// A repository's folders, to choose one from and to make patterns of.
struct RepositoryTree {
    private struct Folder: Decodable, Sendable { let path: String; let extensions: [String]? }
    private struct Answer: Decodable, Sendable { let folders: [Folder]?; let truncated: Bool? }

    private var answer: Answer?

    init() {}
    private init(answer: Answer?) { self.answer = answer }

    /// Said under what it offers when the server listed only part of a large repository.
    var note: String? { answer?.truncated == true ? "Only part of this repository was listed." : nil }

    @MainActor
    static func read(_ settings: ServiceSettings) async -> RepositoryTree {
        let repo = SvcRepo.name(settings["source.repo"].string)
        guard SvcRepo.isRef(repo), let workspace = settings.session.workspace?.id else { return RepositoryTree() }
        let answer: Answer? = try? await settings.client.get("/git/tree", query: ["repo": repo, "branch": settings["source.branch"].string ?? "", "workspace": workspace.uuidString])
        return RepositoryTree(answer: answer)
    }

    /// A root directory without slashes: "apps/api".
    static func root(_ text: String?) -> String {
        let text = (text ?? "").trimmingCharacters(in: .whitespaces)
        return (text.hasPrefix("./") ? String(text.dropFirst(2)) : text).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Those under the root directory first, then the rest.
    private func ordered(_ rootDirectory: String?) -> [Folder] {
        let root = Self.root(rootDirectory), all = (answer?.folders ?? []).filter { !$0.path.isEmpty }
        guard !root.isEmpty else { return all }
        let inside = all.filter { $0.path == root || $0.path.hasPrefix(root + "/") }
        return inside + all.filter { $0.path != root && !$0.path.hasPrefix(root + "/") }
    }

    func folders(under root: String?) -> [String] { ordered(root).map { "/\($0.path)" } }

    /// Each folder, and each kind of file in it.
    func patterns(under root: String?) -> [String] {
        ordered(root).flatMap { folder in ["/\(folder.path)/**"] + (folder.extensions ?? []).map { "/\(folder.path)/**/*.\($0)" } }
    }

    /// Those that contain what was typed; where a folder's name starts with it, first.
    static func filter(_ all: [String], typed: String, without: [String]) -> [String] {
        let typed = typed.trimmingCharacters(in: .whitespaces).lowercased().replacing(/^\/+/, with: ""), skip = Set(without)
        let hits = all.filter { !skip.contains($0) && (typed.isEmpty || $0.lowercased().contains(typed)) }
        guard !typed.isEmpty else { return hits }
        let starts = hits.filter { $0.lowercased().contains("/" + typed) }, first = Set(starts)
        return starts + hits.filter { !first.contains($0) }
    }
}

// MARK: - Another source

/// The dialogs that give a service another source, or none.
struct SourceDialogs: ViewModifier {
    @Binding var asking: SourceQuestion?
    /// What it would be disconnected from.
    let name: String
    @Environment(ServiceSettings.self) private var settings

    func body(content: Content) -> some View {
        content.dialog(item: $asking) { question in
            Group {
                switch question {
                case .repository: ConnectRepository()
                case .image: ConnectImage()
                case .disconnect: Disconnect(name: name)
                }
            }
            .environment(settings)
        }
    }
}

/// An image's name, until it can be one.
struct ImageForm: View {
    let title: String
    var text: String?
    let save: (String) async throws -> Void
    @State private var image: String
    @Environment(\.dismiss) private var dismiss

    init(_ title: String, text: String? = nil, now: String = "", save: @escaping (String) async throws -> Void) {
        self.title = title
        self.text = text
        self.save = save
        _image = State(initialValue: now)
    }

    var body: some View {
        let image = image.trimmingCharacters(in: .whitespacesAndNewlines)
        SettingForm(title, text: text, submit: "Use Image") {
            try await save(AddUnderstand.readImage(image) ?? image)
            dismiss()
        } fields: {
            FormInput(label: "Image", text: $image, prompt: "ghcr.io/owner/app:latest", mono: true, focusesFirst: true, check: SettingCheck.image, wants: "Enter an image", patient: true)
        }
    }
}

/// First which one, then its branch.
private struct ConnectRepository: View {
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var repo = ""
    @State private var branch = ""

    var body: some View {
        if repo.isEmpty {
            DialogFrame("Use a Repository") {
                RepositoryList { repo, branch in
                    withAnimation(.panel) {
                        self.repo = repo
                        self.branch = branch ?? ""
                    }
                }
            }
        } else {
            SettingForm("Use a Repository", submit: "Use Repository") {
                let repo = repo, branch = branch
                try await settings.save {
                    $0["source.type"] = .string("repo")
                    $0["source.repo"] = .string(repo)
                    $0["source.branch"] = .text(branch)
                    $0["source.image"] = .null
                    $0["source.autoDeploy"] = .bool(true)
                }
                dismiss()
            } fields: {
                FormField("Repository") {
                    Button { withAnimation(.panel) { repo = "" } } label: {
                        FieldFace {
                            GitMark(repo: repo)
                            Text(SvcRepo.label(repo)).type(.body).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .buttonStyle(.plain)
                }
                FormField("Branch") { BranchField(repo: repo, value: branch) { branch = $0 } }
            }
        }
    }
}

private struct ConnectImage: View {
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        ImageForm("Use an Image") { image in
            try await settings.save {
                $0["source.type"] = .string("image")
                $0["source.image"] = .string(image)
                $0["source.autoDeploy"] = .bool(false)
            }
        }
    }
}

/// Asks before a service is left without a source. What was set for the old one goes with it.
private struct Disconnect: View {
    let name: String
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        QuestionFrame("Disconnect \(name)?", text: settings.item.deployment?.status == .active
            ? "\(settings.name) keeps running. Nothing new can be deployed until it has another source." : "Nothing can be deployed until it has another source.", action: "Disconnect") {
            try await settings.save {
                for path in ["type", "repo", "branch", "image", "waitForCI", "rootDir", "watchPaths"] { $0["source.\(path)"] = .null }
                $0["source.autoDeploy"] = .bool(false)
            }
            dismiss()
        }
    }
}
