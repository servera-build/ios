import SwiftUI
import UIKit

// Starting a project (features/new/NewProjectPage.tsx): one palette, as Railway's. Deploy a
// repository, a database, a ready-made template or an image, or start empty; paste a repository
// or an image and it is offered at once; describe what you want and your AI agent can build it.
// Every choice creates the project, deploys what was picked and opens it.

/// A page of the new-project palette.
enum HomeNewRoute: Hashable {
    case repo(String)
    case database
    case template
    case image(String)
    case compose
    case railway
}

/// What the palette's pages share: where projects are made, the one being made now, and what
/// happens when it is there.
@MainActor
@Observable
final class HomeNewProjectModel {
    let installation: Installation
    let workspaceID: UUID?
    let onCreated: (HomeCreated) -> Void
    /// The choice being made into a project ("repo:owner/name", "db:postgres:"), with a spinner.
    private(set) var busy: String?
    var toast: Toast?

    init(installation: Installation, workspaceID: UUID?, onCreated: @escaping (HomeCreated) -> Void) {
        self.installation = installation
        self.workspaceID = workspaceID
        self.onCreated = onCreated
    }

    var client: APIClient { installation.client() }

    /// Creates a project in the workspace, then what goes in it, then hands over to open it.
    func start(name: String, label: String, fill: ((UUID, UUID) async throws -> UUID?)? = nil) {
        guard busy == nil else { return }
        busy = label
        Task {
            defer { busy = nil }
            do {
                let created = try await createProject(name: name)
                var result = HomeCreated(projectID: created.project.id, environmentID: created.environment.id)
                do {
                    result.serviceID = try await fill?(created.project.id, created.environment.id)
                } catch {
                    result.note = "The project was created, but adding to it failed: \(homeMessage(error))"
                    result.failed = true
                }
                onCreated(result)
            } catch {
                toast = Toast(text: homeMessage(error), failed: true)
            }
        }
    }

    func createProject(name: String) async throws -> HomeCreatedProject {
        struct Body: Encodable, Sendable { let name: String; let workspaceId: UUID? }
        return try await client.post("/projects", body: Body(name: name, workspaceId: workspaceID))
    }

    /// A service from the input; an app with a source deploys at once.
    private func service(_ input: HomeCreateService) -> (UUID, UUID) async throws -> UUID? {
        { [client] projectID, environmentID in
            let service: HomeServiceRef = try await client.post("/projects/\(projectID.uuidString)/services", body: input)
            if input.source != nil {
                try await client.send("POST", "/services/\(service.id.uuidString)/deployments", query: ["environment": environmentID.uuidString])
            }
            return service.id
        }
    }

    func deployRepo(_ repo: String, branch: String? = nil) {
        var name = repo.split(separator: "/").last.map(String.init) ?? repo
        if name.hasSuffix(".git") { name.removeLast(4) }
        start(name: name, label: "repo:\(repo)",
              fill: service(HomeCreateService(source: .init(type: "repo", repo: repo, branch: branch, autoDeploy: true))))
    }

    func deployImage(_ image: String) {
        let last = image.split(separator: "/").last.map(String.init) ?? image
        let name = last.split(whereSeparator: { $0 == ":" || $0 == "@" }).first.map(String.init) ?? last
        start(name: name, label: "image:\(image)",
              fill: service(HomeCreateService(source: .init(type: "image", image: image, autoDeploy: false))))
    }

    func deployDatabase(_ key: String, name: String, version: String? = nil) {
        start(name: name.lowercased(), label: "db:\(key):\(version ?? "")", fill: service(HomeCreateService(template: key, version: version)))
    }

    func deployStack(_ stack: HomeStack) {
        start(name: stack.key, label: "stack:\(stack.key)") { [client] projectID, _ in
            let services: [HomeServiceRef] = try await client.call("POST", "/projects/\(projectID.uuidString)/stacks/\(stack.key)", body: Empty())
            return services.first?.id
        }
    }

    func bucket() { start(name: "storage", label: "bucket", fill: service(HomeCreateService(template: "bucket"))) }

    func empty() {
        let adjectives = ["amber", "brisk", "calm", "clever", "crisp", "gentle", "golden", "lively", "lucky", "mellow", "quiet", "sunny", "swift", "tidy", "vivid", "witty"]
        let nouns = ["harbor", "meadow", "orbit", "pine", "river", "summit", "canyon", "comet", "garden", "lantern", "maple", "prairie", "reef", "willow", "voyage", "beacon"]
        start(name: "\(adjectives.randomElement()!)-\(nouns.randomElement()!)", label: "empty")
    }
}

/// The new-project palette as a sheet: its first page, and the pages it opens pushed on top.
struct HomeNewProjectSheet: View {
    let installation: Installation
    let workspaceID: UUID?
    var start: HomeNewRoute?
    let onCreated: (HomeCreated) -> Void
    @State private var model: HomeNewProjectModel?
    @State private var path: [HomeNewRoute] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let model {
                    HomeNewRoot(model: model, path: $path)
                        .navigationDestination(for: HomeNewRoute.self) { route in
                            switch route {
                            case .repo(let query): HomeRepoPage(model: model, initialQuery: query)
                            case .database: HomeDatabasePage(model: model)
                            case .template: HomeTemplatePage(model: model)
                            case .image(let query): HomeImagePage(model: model, initialQuery: query)
                            case .compose: HomeComposeImport(model: model)
                            case .railway: HomeRailwayImport(model: model)
                            }
                        }
                        .toast(Binding(get: { model.toast }, set: { model.toast = $0 }))
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .tint(Theme.fg)
        .onAppear {
            guard model == nil else { return }
            model = HomeNewProjectModel(installation: installation, workspaceID: workspaceID, onCreated: onCreated)
            if let start { path = [start] }
        }
    }
}

// MARK: - The first page

/// Every way to start, filtered by what is typed; a pasted repository or image is offered first,
/// and words with spaces offer a prompt for an AI agent.
private struct HomeNewRoot: View {
    let model: HomeNewProjectModel
    @Binding var path: [HomeNewRoute]
    @State private var query = ""
    @State private var stacks: [HomeStack] = []
    @State private var copied = false

    private struct Choice: Identifiable {
        let id: String
        let words: String
        let title: String
        let icon: HomeRowIcon
        var more = false
        var busy: String?
        let action: () -> Void
    }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let url = HomeRepoText.githubURL(q) ?? (HomeRepoText.isOtherURL(q) ? HomeRepoText.trimmed(q) : nil)
        let ownerName = url == nil && HomeRepoText.isOwnerName(q) ? q : nil
        let image = url == nil && q.count > 1 && !q.contains(" ") && HomeRepoText.isImage(q) && (q.contains(":") || q.contains("/")) ? q : nil
        let prose = q.contains(" ") && url == nil
        let shouldFilter = url == nil && image == nil
        let templateWords = stacks.map { "\($0.name) \($0.key)" }.joined(separator: " ")
        let choices: [Choice] = [
            Choice(id: "repo", words: "git repository repo github gitlab gitea forgejo source code", title: "Git Repository",
                   icon: .symbol("arrow.triangle.branch"), more: true) { path.append(.repo((url ?? ownerName) == nil ? q : "")) },
            Choice(id: "database", words: "database postgres postgresql mysql mariadb redis valkey mongodb", title: "Database",
                   icon: .symbol("cylinder"), more: true) { path.append(.database) },
            Choice(id: "template", words: "template stack app \(templateWords)", title: "Template",
                   icon: .symbol("square.3.layers.3d"), more: true) { path.append(.template) },
            Choice(id: "image", words: "docker image container registry", title: "Docker Image",
                   icon: .logo("logo-docker"), more: true) { path.append(.image(image ?? "")) },
            Choice(id: "bucket", words: "bucket storage s3 files object", title: "Bucket",
                   icon: .symbol("archivebox"), busy: "bucket") { model.bucket() },
            Choice(id: "compose", words: "docker compose yaml yml file import stack", title: "Docker Compose",
                   icon: .symbol("doc.text"), more: true) { path.append(.compose) },
            Choice(id: "railway", words: "import railway move migrate", title: "Import from Railway",
                   icon: .symbol("square.and.arrow.down")) { path.append(.railway) },
            Choice(id: "empty", words: "empty project blank", title: "Empty Project",
                   icon: .symbol("square.dashed"), busy: "empty") { model.empty() },
        ]
        let shown = shouldFilter ? choices.filter { HomePalette.matches("\($0.words)", q) } : choices

        PaneScroll {
            CardList {
                if let repo = url ?? ownerName {
                    HomePaletteRow(icon: .provider(HomeRepoText.provider(repo)), busy: model.busy == "repo:\(repo)") {
                        Text("Deploy \(Text(HomeRepoText.label(repo)).fontWeight(.semibold))\(HomeRepoText.provider(repo) == "github" ? " from GitHub" : "")")
                    } action: { model.deployRepo(repo) }
                }
                if let image {
                    HomePaletteRow(icon: .logo("logo-docker"), busy: model.busy == "image:\(image)") {
                        Text("Deploy the \(Text(image).fontWeight(.semibold)) image")
                    } action: { model.deployImage(image) }
                }
                ForEach(shown) { choice in
                    HomePaletteRow(icon: choice.icon, more: choice.more, busy: choice.busy != nil && model.busy == choice.busy) {
                        Text(choice.title)
                    } action: { choice.action() }
                    .accessibilityIdentifier("new-\(choice.id)")
                }
            }
            if prose {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Or let your AI agent build it").font(.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle).padding(.leading, 4)
                    CardList {
                        HomePaletteRow(icon: .symbol("sparkles")) {
                            Text("\(copied ? "Copied the prompt" : "Copy a prompt for your agent") \(Text("“\(q)”").foregroundStyle(Theme.fgSubtle))")
                        } action: {
                            UIPasteboard.general.string = HomeNewProjectText.agentPrompt(origin: homeOrigin(model.installation), description: q)
                            copied = true
                        }
                        .sensoryFeedback(.success, trigger: copied) { _, new in new }
                    }
                }
            }
        }
        .navigationTitle("New Project")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Describe your project, or paste a repository or image")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .onChange(of: query) { copied = false }
        .task { if let list: [HomeStack] = try? await model.client.get("/stacks") { stacks = list } }
    }
}

enum HomeNewProjectText {
    /// A prompt that has an AI agent build what was described, on this installation.
    static func agentPrompt(origin: String, description: String) -> String {
        [
            "Build this and deploy it on Servera (\(origin)): \(description)",
            "",
            "1. Install the Servera CLI: `curl -fsSL \(origin)/cli/install.sh | sh`",
            "2. Sign in: `servera login \(origin)`. Tell me the code it shows; I approve it in the browser.",
            "3. Add its MCP server for yourself: `servera mcp install` (or `--agent <yours>`), then reload your tools.",
            "4. Write the code, then with the servera tools create a project, add the databases it needs, set its variables, deploy it, give it a domain, and tell me the URL.",
            "Ask me before deleting anything.",
        ].joined(separator: "\n")
    }
}

// MARK: - Repositories

/// The repositories of the Git accounts the workspace may use, newest activity first (RepoPicker.tsx,
/// RepoOptions); a typed repository the list lacks is offered first, as it is.
private struct HomeRepoPage: View {
    let model: HomeNewProjectModel
    @State var initialQuery: String
    @State private var query = ""
    @State private var repos: Loadable<[HomeGitRepo]> = .loading
    @State private var refreshing = false

    var body: some View {
        let list = (repos.value ?? []).sorted { ($0.pushedAt ?? .distantPast) > ($1.pushedAt ?? .distantPast) }
        let typed = HomeRepoText.name(query)
        let custom = HomeRepoText.isRef(typed) && !list.contains { HomeRepoText.same($0.source, typed) }
        let shown = list.filter { HomePalette.matches("\($0.fullName) \($0.connection ?? "") \($0.source)", query) }
        let busy = model.busy?.hasPrefix("repo:") == true ? String(model.busy!.dropFirst(5)) : nil

        PaneScroll {
            CardList {
                if custom {
                    HomePaletteRow(icon: .provider(HomeRepoText.provider(typed)), busy: busy.map { HomeRepoText.same($0, typed) } ?? false) {
                        Text("Deploy \(Text(HomeRepoText.label(typed)).fontWeight(.semibold))")
                    } action: { model.deployRepo(typed) }
                }
                switch repos {
                case .loading:
                    ForEach(0..<5, id: \.self) { i in
                        HStack(spacing: 12) {
                            SkeletonBlock(radius: 8).frame(width: 18, height: 18)
                            SkeletonBlock().frame(width: [160, 112, 190, 130, 146][i], height: 12)
                            Spacer()
                            SkeletonBlock().frame(width: 48, height: 10)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 48)
                    }
                case .failed:
                    VStack(alignment: .leading, spacing: 4) {
                        NavigationLink { SettingsScreen() } label: {
                            Text("Connect GitHub, GitLab, Gitea or Forgejo").font(.footnote.weight(.medium)).foregroundStyle(Theme.fg).underline()
                        }
                        Text("to list your repositories, or paste a public one's address.").font(.footnote).foregroundStyle(Theme.fgMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                case .loaded:
                    if shown.isEmpty, !custom {
                        EmptyRow(text: list.isEmpty ? "Your Git accounts have no repositories yet." : "No repository matches. Paste its address.")
                    }
                    ForEach(shown) { repo in
                        HomePaletteRow(icon: .provider(repo.provider ?? "github"), busy: busy.map { HomeRepoText.same($0, repo.source) } ?? false) {
                            Text(repo.fullName)
                        } trailing: {
                            HStack(spacing: 8) {
                                if repo.private { Image(systemName: "lock").font(.caption).accessibilityLabel("Private") }
                                if let at = repo.pushedAt { Text(relativeTime(at)) }
                            }
                            .font(.caption)
                            .foregroundStyle(Theme.fgSubtle)
                        } action: { model.deployRepo(repo.source, branch: repo.defaultBranch) }
                    }
                }
            }
            HStack {
                NavigationLink { SettingsScreen() } label: { Text("Git servers") }
                Spacer()
                Button {
                    Task { refreshing = true; await load(); refreshing = false }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .symbolEffect(.rotate, isActive: refreshing)
                }
            }
            .font(.footnote)
            .foregroundStyle(Theme.fgMuted)
            .padding(.horizontal, 4)
        }
        .navigationTitle("Git Repository")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search repositories, or paste an address")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .onAppear { if !initialQuery.isEmpty { query = initialQuery; initialQuery = "" } }
        .task { await load() }
    }

    private func load() async {
        var query: [String: String] = [:]
        if let id = model.workspaceID { query["workspace"] = id.uuidString }
        do {
            let list: [HomeGitRepo] = try await model.client.get("/git/repos", query: query)
            repos = .loaded(list)
        } catch {
            // A refresh that fails keeps the list it had.
            if repos.value == nil { repos = .failed(homeMessage(error)) }
        }
    }
}

// MARK: - Databases

private struct HomeDatabasePage: View {
    let model: HomeNewProjectModel
    @State private var query = ""
    @State private var templates: [HomeTemplate]?

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        PaneScroll {
            CardList {
                if let templates {
                    let rows = templates.flatMap { t -> [(id: String, t: HomeTemplate, v: String?)] in
                        // Earlier versions, once the person searches for one.
                        let earlier = q.isEmpty ? [] : (t.versions ?? []).dropFirst().map { (id: "\(t.key)-\($0)", t: t, v: Optional($0)) }
                        return [(id: t.key, t: t, v: nil)] + earlier
                    }.filter { row in HomePalette.matches("\(row.t.name) \(row.t.key) \(row.v ?? row.t.versions?.first ?? "")", q) }
                    if rows.isEmpty { EmptyRow(text: "No database matches.") }
                    ForEach(rows, id: \.id) { row in
                        let t = row.t
                        let version = row.v
                        HomePaletteRow(icon: .service(t.key, t.icon), busy: model.busy == "db:\(t.key):\(version ?? "")") {
                            Text(t.name)
                        } trailing: {
                            if let shown = version ?? t.versions?.first {
                                Text(shown).font(.caption).foregroundStyle(Theme.fgSubtle)
                            }
                        } action: { model.deployDatabase(t.key, name: t.name, version: version) }
                    }
                } else {
                    EmptyRow(text: "Loading…")
                }
            }
        }
        .navigationTitle("Database")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Choose a database")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .task { templates = (try? await model.client.get("/templates") as [HomeTemplate]) ?? [] }
    }
}

// MARK: - Templates

/// The ready-made apps by category, alphabetically, each with its templates by name; a chosen
/// category narrows the list, and the search still runs over names, categories and descriptions.
private struct HomeTemplatePage: View {
    let model: HomeNewProjectModel
    @State private var query = ""
    @State private var stacks: [HomeStack]?
    @State private var category: String?

    var body: some View {
        let all = stacks ?? []
        let categories = Array(Set(all.map(\.category))).sorted { $0.localizedCompare($1) == .orderedAscending }
        let shown = categories.filter { category == nil || $0 == category }
        let matching = { (c: String) in
            all.filter { $0.category == c && HomePalette.matches("\($0.name) \($0.key) \($0.category) \($0.description)", query) }
                .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        }
        PaneScroll {
            if stacks == nil {
                CardList { EmptyRow(text: "Loading…") }
            } else if shown.allSatisfy({ matching($0).isEmpty }) {
                CardList { EmptyRow(text: "No template matches.") }
            }
            ForEach(shown, id: \.self) { c in
                let items = matching(c)
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if category == nil {
                            Text(c).font(.caption.weight(.medium)).foregroundStyle(Theme.fgSubtle).padding(.leading, 4)
                        }
                        CardList {
                            ForEach(items) { stack in row(stack) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Template")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: all.isEmpty ? "Search templates" : "Search \(all.count) templates")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .toolbar {
            if categories.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    // One menu however many categories there are, so the list never moves as they grow.
                    Menu {
                        Picker("Category", selection: $category) {
                            Text("All categories  \(all.count)").tag(String?.none)
                            Divider()
                            ForEach(categories, id: \.self) { c in
                                Text("\(c)  \(all.filter { $0.category == c }.count)").tag(Optional(c))
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(category ?? "All categories")
                            Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                        }
                        .font(.subheadline.weight(category == nil ? .regular : .medium))
                        .fixedSize()
                    }
                    .accessibilityLabel("Category")
                }
            }
        }
        .task { stacks = (try? await model.client.get("/stacks") as [HomeStack]) ?? [] }
    }

    private func row(_ stack: HomeStack) -> some View {
        Button { model.deployStack(stack) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "square.3.layers.3d")
                    .font(.title3)
                    .foregroundStyle(stack.mark?.color.flatMap(Color.init(homeHex:)) ?? Theme.fgMuted)
                    .frame(width: 26)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(stack.name).font(.body.weight(.medium)).foregroundStyle(Theme.fg)
                        if model.busy == "stack:\(stack.key)" { ProgressView().controlSize(.small) }
                    }
                    Text(stack.description).font(.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 12) {
                        Text(stack.services.map(\.name).joined(separator: " + "))
                        Text(stack.license)
                    }
                    .font(.caption2)
                    .foregroundStyle(Theme.fgSubtle)
                    .padding(.top, 3)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(model.busy != nil)
    }
}

// MARK: - Image

private struct HomeImagePage: View {
    let model: HomeNewProjectModel
    @State var initialQuery: String
    @State private var query = ""
    @FocusState private var focused: Bool

    private static let examples = ["nginx:alpine", "ghcr.io/owner/app:latest", "quay.io/owner/app:tag", "registry.gitlab.com/owner/app:tag", "traefik/whoami"]

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let valid = !q.isEmpty && HomeRepoText.isImage(q)
        PaneScroll {
            VStack(alignment: .leading, spacing: 10) {
                TextField("nginx:alpine", text: $query)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($focused)
                    .onSubmit { if valid, model.busy == nil { model.deployImage(q) } }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 48)
                    .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                    .accessibilityLabel("Image")
                HStack(spacing: 8) {
                    if !q.isEmpty && !valid {
                        Text("Not an image reference").foregroundStyle(Theme.warning)
                    } else if valid {
                        Text("Deploy \(Text(q).font(.footnote.monospaced()).foregroundStyle(Theme.fg))").foregroundStyle(Theme.fgMuted)
                    } else {
                        Text("Enter an image from Docker Hub or any public registry").foregroundStyle(Theme.fgMuted)
                    }
                    Spacer(minLength: 4)
                    HomeInfoButton(text: "The image is pulled on the server and pinned by digest; private registries are not supported yet.")
                }
                .font(.footnote)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background((!q.isEmpty && !valid ? Theme.warning.opacity(0.12) : Theme.surface2.opacity(0.7)), in: .rect(cornerRadius: Theme.control))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Examples").font(.caption.weight(.medium)).foregroundStyle(Theme.fgMuted)
                ForEach(Self.examples, id: \.self) { example in
                    Button(example) { query = example }
                        .font(.footnote.monospaced())
                        .foregroundStyle(Theme.fgMuted)
                        .padding(.vertical, 3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.deployImage(q)
            } label: {
                HStack(spacing: 8) {
                    if model.busy == "image:\(q)" { ProgressView().tint(Theme.accentFg) }
                    Text("Deploy")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!valid || model.busy != nil)
        }
        .navigationTitle("Docker Image")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !initialQuery.isEmpty { query = initialQuery; initialQuery = "" }
            focused = true
        }
    }
}

// MARK: - Rows and text

/// What a palette row shows on its left.
enum HomeRowIcon {
    case symbol(String)
    case logo(String)
    case provider(String)
    case service(String, String)
}

/// A row of the palette: its mark, its words, and a spinner while its project is being made, or a
/// chevron when it opens a page.
struct HomePaletteRow<Label: View, Trailing: View>: View {
    let icon: HomeRowIcon
    var more = false
    var busy = false
    @ViewBuilder let label: Label
    @ViewBuilder let trailing: Trailing
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                iconView.frame(width: 22, height: 22)
                label
                    .font(.body)
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if busy { ProgressView().controlSize(.small) } else { trailing }
                if more { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle) }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var iconView: some View {
        switch icon {
        case .symbol(let name):
            Image(systemName: name).font(.body).foregroundStyle(Theme.fgMuted)
        case .logo(let name):
            Image(name).resizable().scaledToFit()
        case .provider(let provider):
            if provider == "github" {
                Image("logo-github").resizable().renderingMode(.template).scaledToFit().foregroundStyle(Theme.fg).padding(1)
            } else {
                Image(systemName: "arrow.triangle.branch").font(.body).foregroundStyle(Theme.fgMuted)
            }
        case .service(let template, let icon):
            ServiceIcon(kind: "database", template: template, icon: icon, sourceType: nil, repo: nil, image: nil, size: 22)
        }
    }
}

extension HomePaletteRow where Trailing == EmptyView {
    init(icon: HomeRowIcon, more: Bool = false, busy: Bool = false, @ViewBuilder label: () -> Label, action: @escaping () -> Void) {
        self.icon = icon
        self.more = more
        self.busy = busy
        self.label = label()
        self.trailing = EmptyView()
        self.action = action
    }
}

/// How the palettes match what is typed (lib/paletteFilter.ts): every word typed must appear in
/// the item's text.
enum HomePalette {
    static func matches(_ value: String, _ search: String) -> Bool {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace)
        let hay = value.lowercased()
        return words.allSatisfy { hay.contains($0) }
    }
}

/// Repositories and images as text (lib/github.ts and the palette's patterns).
enum HomeRepoText {
    private static func match(_ pattern: String, _ text: String, ignoreCase: Bool = false) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: ignoreCase ? [.caseInsensitive] : []),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "" }
    }

    /// GitHub's address of a repository: its owner/name.
    static func githubURL(_ q: String) -> String? {
        match(#"^(?:https?://)?(?:www\.)?github\.com/([\w.-]+/[\w.-]+?)(?:\.git)?/?$"#, q, ignoreCase: true)?[1]
    }

    /// Another Git server's repository address: https:// (or http:// on a private network), host and a path.
    static func isOtherURL(_ q: String) -> Bool {
        match(#"^https?://(?!(?:www\.)?github\.com/)[^/\s?#]+/[^\s?#]+/[^\s?#]+$"#, q, ignoreCase: true) != nil
    }

    static func isOwnerName(_ q: String) -> Bool { match(#"^[\w.-]+/[\w.-]+$"#, q) != nil }

    static func isImage(_ q: String) -> Bool {
        match(#"^(?:[a-z0-9.-]+(?::\d+)?/)?[a-z0-9._/-]+(?::[\w.-]+)?(?:@sha256:[0-9a-f]{64})?$"#, q) != nil
    }

    static func trimmed(_ q: String) -> String {
        var r = q
        while r.hasSuffix("/") { r.removeLast() }
        return r
    }

    /// A repository as the API takes it: owner/name for GitHub, any other server's by its address.
    static func name(_ repo: String) -> String {
        var r = trimmed(repo.trimmingCharacters(in: .whitespaces))
        if let range = r.range(of: #"^https://(www\.)?github\.com/"#, options: [.regularExpression, .caseInsensitive]) {
            r.removeSubrange(range)
            if r.hasSuffix(".git") { r.removeLast(4) }
        }
        return r
    }

    static func isRef(_ repo: String) -> Bool {
        let r = name(repo)
        return match(#"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})/[A-Za-z0-9._-]{1,100}$"#, r) != nil
            || match(#"^https?://[^/\s?#]+/[^\s?#]+/[^\s?#]+$"#, r) != nil
    }

    /// How a repository reads: owner/name on GitHub, host/path elsewhere.
    static func label(_ repo: String) -> String {
        var r = name(repo)
        if let range = r.range(of: #"^https?://"#, options: .regularExpression) { r.removeSubrange(range) }
        if r.hasSuffix(".git") { r.removeLast(4) }
        return r
    }

    static func same(_ a: String, _ b: String) -> Bool { name(a).lowercased() == name(b).lowercased() }

    /// The provider an address points at, when it says so: GitHub, GitLab, Gitea, Forgejo, or plain Git.
    static func provider(_ repo: String) -> String {
        let r = name(repo)
        if match(#"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})/[A-Za-z0-9._-]{1,100}$"#, r) != nil { return "github" }
        let host = match(#"^https?://([^/:?#]+)"#, r, ignoreCase: true)?[1].lowercased() ?? ""
        if host == "codeberg.org" { return "forgejo" }
        let parts = host.split(whereSeparator: { $0 == "." || $0 == "-" }).map(String.init)
        for p in ["gitlab", "forgejo", "gitea"] where parts.contains(p) { return p }
        return "git"
    }
}

extension Color {
    /// A colour from "#rrggbb", as the catalog gives a template's mark.
    init?(homeHex text: String) {
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
