import SwiftUI

/// Source: a function's runtime and how it runs, or the repository or image a service deploys,
/// with its branch, deploys on push, CI, root directory, watch paths and image updates.
struct SvcSourceSettings: View {
    let context: ServiceContext
    @Binding var draft: JSONValue

    var body: some View {
        if draft["source.type"].string == "code" {
            SvcFunctionSource(draft: $draft)
        } else {
            SvcRepoOrImageSource(context: context, draft: $draft)
        }
    }
}

/// A function's source (ADR 0067): its runtime, and whether it answers requests or keeps running.
private struct SvcFunctionSource: View {
    @Binding var draft: JSONValue
    @State private var runtimes: [SvcRuntime] = []
    @Environment(Session.self) private var session: Session?

    private func version(_ v: String?) -> String { (v ?? "").replacing(#/-\d+$/#, with: "") }

    var body: some View {
        let runtime = runtimes.first { $0.key == draft["source.runtime"].string }
        let cron = !(draft["deploy.cronSchedule"].string ?? "").isEmpty
        let mode = draft["source.mode"].string.flatMap { $0.isEmpty ? nil : $0 } ?? "http"
        let repo = draft["source.repo"].string ?? ""
        let rootDir = draft["source.rootDir"].string ?? ""
        let branch = draft["source.branch"].string ?? ""
        SvcSetting("Runtime",
                   detail: repo.isEmpty ? "The function's files are in its Code tab."
                       : "Its files are \(repo)\(rootDir.isEmpty ? "" : "/\(rootDir)") on \(branch.isEmpty ? "the default branch" : branch): a push deploys them.",
                   keywords: "function runtime bun node python version") {
            HStack(spacing: 12) {
                Image(systemName: "curlybraces").font(.ui.title3).foregroundStyle(Theme.fg)
                Text("\(runtime?.name ?? draft["source.runtime"].string ?? "") \(version(draft["source.runtimeVersion"].string))")
                    .font(.ui.body.weight(.medium))
                    .foregroundStyle(Theme.fg)
                Spacer(minLength: 8)
                if let runtime, let current = draft["source.runtimeVersion"].string, !current.isEmpty, runtime.version != current {
                    SmallButton(title: "Use \(version(runtime.version))") { draft["source.runtimeVersion"] = .string(runtime.version) }
                }
            }
            .svcCard(padding: 14)
        }
        .task {
            if let list: [SvcRuntime] = try? await session?.client.get("/functions/runtimes") { runtimes = list }
        }
        SvcSetting("Runs", detail: cron ? "Once per tick of its cron schedule." : nil, keywords: "function mode http worker requests always") {
            if !cron {
                Picker("Runs", selection: Binding(get: { mode }, set: { draft["source.mode"] = .string($0) })) {
                    Text("On requests").tag("http")
                    Text("Always, as a worker").tag("worker")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
        if !cron, mode == "http" { SvcServerless(draft: $draft) }
    }
}

/// A serverless function's scale (ADR 0067): on, its instances follow its requests and none runs
/// while nobody calls it; off, it runs like any service.
private struct SvcServerless: View {
    @Binding var draft: JSONValue

    private static let fields: [(key: String, label: String, placeholder: String)] = [
        ("minInstances", "Always running", "0"), ("maxInstances", "At most", "3"), ("concurrency", "Requests per instance", "50"),
        ("pauseAfterSeconds", "Pause after (s)", "60"), ("stopAfterSeconds", "Stop after (s)", "900"), ("timeoutSeconds", "Request timeout (s)", "60"),
    ]

    var body: some View {
        let on = !draft["deploy.scale"].isNull
        SvcToggleSetting(title: "Scale to zero",
                         detail: on ? "Instances start with its requests and stop when nobody calls it." : "It runs all the time, like any service.",
                         keywords: "serverless scale instances concurrency idle pause stop timeout cold start",
                         isOn: Binding(get: { on }, set: { draft["deploy.scale"] = $0 ? .object(["minInstances": .number(0)]) : .null })) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(Self.fields, id: \.key) { field in
                    SvcLabeledField(label: field.label, text: scaleField(field.key), placeholder: field.placeholder,
                                    keyboard: field.key == "pauseAfterSeconds" ? .numbersAndPunctuation : .numberPad)
                }
            }
        }
    }

    private func scaleField(_ key: String) -> Binding<String> {
        Binding(get: { draft["deploy.scale.\(key)"].int.map(String.init) ?? "" },
                set: { draft["deploy.scale.\(key)"] = Int($0).map { .number(Double($0)) } ?? .null })
    }
}

/// A repository or image source: what it is, a way to change or disconnect it, and for a
/// repository its branch, deploys on push, CI, root directory and watch paths.
private struct SvcRepoOrImageSource: View {
    let context: ServiceContext
    @Binding var draft: JSONValue
    @State private var editing = false
    /// What the source was when Change was pressed: Cancel puts it back.
    @State private var before: JSONValue?
    @State private var disconnecting = false
    @State private var pickingRepo = false
    #if os(macOS)
    /// The repository's folders, read once Root directory or Watch paths is focused.
    @State private var tree: MacRepoTree?
    @State private var wantTree = false
    #endif

    private var type: String { draft["source.type"].string ?? "" }
    private var isRepo: Bool { type == "repo" }
    private var repo: String { SvcRepo.name(draft["source.repo"].string) }
    private var image: String { draft["source.image"].string ?? "" }

    var body: some View {
        SvcSetting(isRepo ? "Repository" : type == "image" ? "Image" : "Source",
                   detail: type.isEmpty ? "Where the code or image comes from." : nil, keywords: "source repo github image docker") {
            if editing || type.isEmpty {
                editor
            } else {
                card
                if type == "image", !image.isEmpty { SvcImageRegistry(image: image) }
                if type == "image" { SvcImageUpdate(context: context, isDatabase: false) }
            }
        }
        .onAppear { if type.isEmpty { editing = true } }
        .confirmationDialog(isRepo ? "Disconnect \(repo)?" : "Disconnect the image?", isPresented: $disconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                draft["source.type"] = .null
                draft["source.repo"] = .null
                draft["source.branch"] = .null
                draft["source.image"] = .null
                draft["source.autoDeploy"] = .bool(false)
                before = nil
                editing = true
            }
        } message: {
            Text("The running deployment keeps running. Nothing new can be deployed until another source is connected.")
        }
        .sheet(isPresented: $pickingRepo) {
            SvcRepoPicker(value: repo) { picked, branch in
                draft["source.type"] = .string("repo")
                draft["source.repo"] = .string(picked)
                // A new repository builds its own default branch until another is picked.
                draft["source.branch"] = .text(branch ?? "")
            }
        }
        if !editing, type == "image" { SvcAutoUpdateSetting(isDatabase: false, draft: $draft) }
        if isRepo, !editing {
            #if os(macOS)
            SvcBranchSetting(repo: repo, draft: $draft)
                .macRepoTree(repo: repo, branch: draft["source.branch"].string ?? "", want: wantTree, into: $tree)
            #else
            SvcBranchSetting(repo: repo, draft: $draft)
            #endif
            SvcOptionalSetting(title: "Root directory", detail: "For monorepos: build from this folder.", keywords: "monorepo folder path",
                               addLabel: "Root Directory", hasValue: !(draft["source.rootDir"].string ?? "").isEmpty,
                               onClear: { draft["source.rootDir"] = .null }) {
                #if os(macOS)
                MacPathField(placeholder: "/apps/api", text: $draft.text("source.rootDir"),
                             suggestions: tree?.folderSuggestions(rootDir: rootDir), note: tree?.note) { wantTree = true }
                #else
                SvcTextField(placeholder: "/apps/api", text: $draft.text("source.rootDir"), mono: true)
                #endif
            }
            SvcOptionalSetting(title: "Watch paths", detail: watchDetail,
                               keywords: "gitignore glob patterns trigger", addLabel: "Watch Paths",
                               hasValue: !(draft["source.watchPaths"].array ?? []).isEmpty,
                               onClear: { draft["source.watchPaths"] = .null }) {
                #if os(macOS)
                MacPatternList(values: watchPaths, placeholder: "Add a pattern, e.g. /apps/api/**",
                               suggestions: tree?.watchSuggestions(rootDir: rootDir), note: tree?.note,
                               autofocus: svcStrings(draft["source.watchPaths"]).isEmpty) { wantTree = true }
                #else
                SvcTagList(values: watchPaths, placeholder: "Add a pattern, e.g. /apps/api/**")
                #endif
            }
        }
    }

    private var rootDir: String { draft["source.rootDir"].string ?? "" }

    private var watchPaths: Binding<[String]> {
        Binding(get: { svcStrings(draft["source.watchPaths"]) },
                set: { draft["source.watchPaths"] = $0.isEmpty ? .null : .array($0.map { .string($0) }) })
    }

    /// With a root directory, what deploys without a pattern (SettingsTab.tsx's rootScope): the Mac.
    private var watchDetail: String {
        #if os(macOS)
        var root = rootDir.trimmingCharacters(in: .whitespaces)
        if root.hasPrefix("./") { root.removeFirst(2) }
        root = root.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !root.isEmpty, root != "." {
            return "Deploy only when files matching these patterns change. Without any, pushes that change /\(root) deploy."
        }
        #endif
        return "Deploy only when files matching these patterns change."
    }

    private var card: some View {
        #if os(macOS)
        macCard
        #else
        iosCard
        #endif
    }

    #if os(macOS)
    /// The source as the dashboard shows it: the provider's mark, the repository as a link, then
    /// a pencil to change it and an outlined Disconnect.
    private var macCard: some View {
        HStack(spacing: 14) {
            ServiceIcon(kind: "app", template: nil, icon: nil, sourceType: type, repo: repo, image: image, size: 28)
            if isRepo, !repo.isEmpty, let url = SvcRepo.url(repo) {
                Link(destination: url) {
                    Text(SvcRepo.label(repo)).ds(DS.Text.subtitle, .medium).foregroundStyle(DS.fg)
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(isRepo ? "No repository" : image.isEmpty ? "No image" : image)
                    .ds(DS.Text.lead, design: .mono).foregroundStyle(DS.fg)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            DSIconButton(.pencil, label: isRepo ? "Change repository" : "Change image") {
                before = draft["source"]
                editing = true
            }
            DSButton("Disconnect", variant: .outline, size: .sm) { disconnecting = true }
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.surface2.opacity(0.6), in: .rect(cornerRadius: DS.Radius.card, style: .continuous))
    }
    #endif

    private var iosCard: some View {
        HStack(spacing: 12) {
            ServiceIcon(kind: "app", template: nil, icon: nil, sourceType: type, repo: repo, image: image, size: 26)
            if isRepo, !repo.isEmpty, let url = SvcRepo.url(repo) {
                Link(SvcRepo.label(repo), destination: url)
                    .font(.ui.body.weight(.medium))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text(isRepo ? "No repository" : image.isEmpty ? "No image" : image)
                    .font(.ui.subheadline.monospaced())
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            Menu {
                Button(isRepo ? "Change Repository" : "Change Image", systemImage: "pencil") {
                    before = draft["source"]
                    editing = true
                }
                Button("Disconnect…", systemImage: "xmark.circle", role: .destructive) { disconnecting = true }
            } label: {
                Image(systemName: "ellipsis").font(.ui.footnote.weight(.semibold)).foregroundStyle(Theme.fgMuted)
                    .frame(width: 34, height: 34).contentShape(.rect)
            }
            .accessibilityLabel(isRepo ? "Repository actions" : "Image actions")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .svcCard(padding: 0)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Source type", selection: Binding(get: { type }, set: { draft["source.type"] = .text($0) })) {
                Text("Git Repository").tag("repo")
                Text("Docker Image").tag("image")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if type == "image" {
                SvcTextField(placeholder: "ghcr.io/owner/app:latest", text: $draft.text("source.image"), mono: true)
                    .accessibilityLabel("Image")
            } else {
                Button { pickingRepo = true } label: {
                    HStack(spacing: 10) {
                        ServiceIcon(kind: "app", template: nil, icon: nil, sourceType: "repo", repo: repo, image: nil, size: 20)
                            .opacity(repo.isEmpty ? 0.5 : 1)
                        Text(repo.isEmpty ? "Choose a repository" : SvcRepo.label(repo))
                            .foregroundStyle(repo.isEmpty ? Theme.fgSubtle : Theme.fg)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Theme.field, in: .rect(cornerRadius: Theme.control))
                    .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Repository")
            }
            HStack(spacing: 8) {
                if !type.isEmpty, type == "image" ? !image.isEmpty : !repo.isEmpty {
                    SmallButton(title: "Done", primary: true) { editing = false }
                }
                if let before, !(before["type"].string ?? "").isEmpty {
                    SmallButton(title: "Cancel") {
                        draft["source"] = before
                        self.before = nil
                        editing = false
                    }
                }
            }
        }
        .svcCard()
    }
}

/// The branch a repository deploys, and whether a push deploys it (waiting for CI or not).
private struct SvcBranchSetting: View {
    let repo: String
    @Binding var draft: JSONValue
    @Environment(Session.self) private var session: Session?
    @State private var branches: SvcBranches?
    @State private var failure: String?

    var body: some View {
        let auto = draft["source.autoDeploy"] == .bool(true)
        let ci = draft["source.waitForCI"] == .bool(true)
        let branch = draft["source.branch"].string ?? ""
        SvcSetting("Branch", detail: "Deployments build this branch.", keywords: "git branch auto deploy automatic github push wait for ci checks actions") {
            #if os(macOS)
            macBlock(branch: branch, auto: auto, ci: ci)
            #else
            CardList {
                picker(branch)
                HStack(spacing: 12) {
                    Image(systemName: "bolt").foregroundStyle(auto ? Theme.fg : Theme.fgSubtle).frame(width: 22)
                    Text(auto ? "Deploys when \(branch.isEmpty ? "the branch" : branch) is pushed" : "Deploys only when you deploy it")
                        .font(.ui.subheadline)
                        .foregroundStyle(auto ? Theme.fg : Theme.fgMuted)
                    Spacer(minLength: 6)
                    SmallButton(title: auto ? "Disable" : "Enable") { draft["source.autoDeploy"] = .bool(!auto) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                // GitHub's checks, GitLab's pipeline jobs, Gitea's and Forgejo's statuses (ADR 0045).
                if auto {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.shield").foregroundStyle(ci ? Theme.fg : Theme.fgSubtle).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ci ? "Waits for CI to pass" : "Deploys without waiting for CI")
                                .font(.ui.subheadline)
                                .foregroundStyle(ci ? Theme.fg : Theme.fgMuted)
                            if ci { Text("A push whose checks fail is skipped.").font(.ui.caption).foregroundStyle(Theme.fgMuted) }
                        }
                        Spacer(minLength: 6)
                        SmallButton(title: ci ? "Stop Waiting" : "Wait for CI") { draft["source.waitForCI"] = .bool(!ci) }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
            #endif
        }
        .task(id: repo) { await load() }
    }

    #if os(macOS)
    /// The branch, then what a push does, on one card (SettingsTab.tsx): the picker on the card,
    /// the rows under it a shade darker, each with an outlined button.
    private func macBlock(branch: String, auto: Bool, ci: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                DSIcon(.gitBranch, size: 18).foregroundStyle(DS.fgMuted)
                picker(branch)
            }
            .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 4)
            macRow(icon: .zap, on: auto,
                   title: auto ? "Deploys when \(branch.isEmpty ? "the branch" : branch) is pushed" : "Deploys only when you deploy it",
                   button: auto ? "Disable" : "Enable") { draft["source.autoDeploy"] = .bool(!auto) }
            // GitHub's checks, GitLab's pipeline jobs, Gitea's and Forgejo's statuses (ADR 0045).
            if auto {
                macRow(icon: .shieldCheck, on: ci, title: ci ? "Waits for CI to pass" : "Deploys without waiting for CI",
                       detail: ci ? "A push whose checks fail is skipped." : nil,
                       button: ci ? "Stop Waiting" : "Wait for CI") { draft["source.waitForCI"] = .bool(!ci) }
            }
        }
        .background(DS.surface2.opacity(0.6))
        .clipShape(.rect(cornerRadius: DS.Radius.card, style: .continuous))
    }

    private func macRow(icon: DSIcons, on: Bool, title: String, detail: String? = nil, button: String,
                        action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            DSIcon(icon, size: 18).foregroundStyle(on ? DS.fg : DS.fgSubtle)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).ds(DS.Text.lead).foregroundStyle(on ? DS.fg : DS.fgMuted)
                if let detail { Text(detail).ds(DS.Text.caption).foregroundStyle(DS.fgMuted) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            DSButton(button, variant: .outline, size: .sm, action: action)
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 10)
        .background(DS.fg.opacity(0.02))
        .overlay(alignment: .top) { Rectangle().fill(DS.border).frame(height: 1) }
    }
    #endif

    @ViewBuilder
    private func picker(_ branch: String) -> some View {
        let def = branches?.defaultBranch
        let shown = branch.isEmpty ? (def ?? "") : branch
        let list = branches?.branches ?? []
        let sorted = def.map { d in [d] + list.filter { $0 != d } } ?? list
        HStack(spacing: 12) {
            #if !os(macOS)
            Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.fgMuted).frame(width: 22)
            #endif
            if !SvcRepo.isRef(repo) || failure != nil || branches == nil {
                VStack(alignment: .leading, spacing: 3) {
                    if branches == nil, failure == nil, SvcRepo.isRef(repo) {
                        SkeletonBlock().frame(width: 100, height: 12)
                    } else {
                        Text(branch.isEmpty ? (SvcRepo.isRef(repo) ? "Default branch" : "Choose a repository first") : branch)
                            .font(.ui.body.monospaced())
                            .foregroundStyle(branch.isEmpty ? Theme.fgSubtle : Theme.fg)
                    }
                    if let failure { Text("Its branches could not be read: \(failure)").font(.ui.caption).foregroundStyle(Theme.fgMuted) }
                }
                Spacer()
            } else {
                #if os(macOS)
                // Searchable, as the web's BranchPicker ("Find a branch").
                MacBranchPicker(branches: sorted, defaultBranch: def, selection: shown) { draft["source.branch"] = .text($0) }
                #else
                Menu {
                    Picker("Branch", selection: Binding(get: { shown }, set: { draft["source.branch"] = .text($0) })) {
                        ForEach(sorted, id: \.self) { b in
                            Text(b == def ? "\(b) (default)" : b).tag(b)
                        }
                    }
                } label: {
                    HStack {
                        Text(shown.isEmpty ? "Choose a branch" : shown)
                            .font(.ui.body.monospaced())
                            .foregroundStyle(shown.isEmpty ? Theme.fgSubtle : Theme.fg)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                    }
                    .contentShape(.rect)
                }
                .accessibilityLabel("Branch")
                #endif
            }
        }
        #if os(macOS)
        .frame(minHeight: 40)
        #else
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        #endif
    }

    private func load() async {
        guard SvcRepo.isRef(repo), let session, let workspace = session.workspace?.id else { return }
        do {
            branches = try await session.client.get("/git/branches", query: ["repo": repo, "workspace": workspace.uuidString])
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// The repositories of the Git accounts the workspace may use, newest first; what is typed, when it
/// names a repository the list lacks, is offered first as it is.
struct SvcRepoPicker: View {
    let value: String
    let pick: (String, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Session.self) private var session: Session?
    @State private var query = ""
    @State private var repos: Loadable<[SvcGitRepo]> = .loading

    var body: some View {
        NavigationStack {
            List {
                let typed = SvcRepo.name(query)
                let list = (repos.value ?? []).sorted { ($0.pushedAt ?? .distantPast) > ($1.pushedAt ?? .distantPast) }
                let shown = query.isEmpty ? list : list.filter { $0.fullName.localizedCaseInsensitiveContains(query) || $0.source.localizedCaseInsensitiveContains(query) }
                if SvcRepo.isRef(typed), !list.contains(where: { SvcRepo.name($0.source).lowercased() == typed.lowercased() }) {
                    Button { choose(typed, nil) } label: {
                        Label { Text("Use \(SvcRepo.label(typed))") } icon: {
                            ServiceIcon(kind: "app", template: nil, icon: nil, sourceType: "repo", repo: typed, image: nil, size: 18)
                        }
                    }
                    .listRowBackground(Theme.surface2.opacity(0.5))
                }
                switch repos {
                case .loading:
                    ForEach(0..<5, id: \.self) { _ in SkeletonBlock().frame(width: 180, height: 12).listRowBackground(Theme.surface2.opacity(0.5)) }
                case .failed:
                    Text("Connect GitHub, GitLab, Gitea or Forgejo to list your repositories, or paste a public one's address.")
                        .font(.ui.footnote)
                        .foregroundStyle(Theme.fgMuted)
                        .listRowBackground(Theme.surface2.opacity(0.5))
                case .loaded:
                    if shown.isEmpty {
                        Text(list.isEmpty ? "Your Git accounts have no repositories yet." : "No repository matches. Paste its address.")
                            .font(.ui.footnote)
                            .foregroundStyle(Theme.fgMuted)
                            .listRowBackground(Theme.surface2.opacity(0.5))
                    }
                    ForEach(shown) { repo in
                        Button { choose(repo.source, repo.defaultBranch) } label: {
                            HStack(spacing: 10) {
                                ServiceIcon(kind: "app", template: nil, icon: nil, sourceType: "repo", repo: repo.source, image: nil, size: 18)
                                Text(repo.fullName).foregroundStyle(Theme.fg).lineLimit(1)
                                Spacer(minLength: 6)
                                if repo.private == true { Image(systemName: "lock").font(.ui.caption).foregroundStyle(Theme.fgSubtle) }
                                if let pushed = repo.pushedAt { Text(relativeTime(pushed)).font(.ui.caption).foregroundStyle(Theme.fgSubtle) }
                                if SvcRepo.name(repo.source).lowercased() == SvcRepo.name(value).lowercased() {
                                    Image(systemName: "checkmark").font(.ui.footnote.weight(.semibold)).foregroundStyle(Theme.fg)
                                }
                            }
                        }
                        .listRowBackground(Theme.surface2.opacity(0.5))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search, or paste a repository's address")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Repository")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .refreshable { await load() }
            .task { await load() }
        }
        .presentationDetents([.large])
    }

    private func choose(_ repo: String, _ branch: String?) {
        pick(repo, branch)
        dismiss()
    }

    private func load() async {
        guard let session, let workspace = session.workspace?.id else { repos = .failed(""); return }
        do {
            repos = .loaded(try await session.client.get("/git/repos", query: ["workspace": workspace.uuidString]))
        } catch {
            repos = .failed(error.localizedDescription)
        }
    }
}

/// Under an image source: the registry credentials it is pulled with, when the workspace has some
/// for it (ADR 0050). A public image says nothing.
struct SvcImageRegistry: View {
    let image: String
    @Environment(Session.self) private var session: Session?
    #if os(macOS)
    @Environment(AppRouter.self) private var router: AppRouter?
    #endif
    @State private var credential: SvcRegistries.Credential?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0)
            if let credential {
                #if os(macOS)
                // "· Registries" opens the workspace's registries (ImageRegistry.tsx).
                HStack(spacing: 5) {
                    Label {
                        Text("Pulled as \(credential.username) with the credentials for \(Text(credential.registry).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg))")
                            .lineLimit(1)
                    } icon: {
                        Image(systemName: "lock")
                    }
                    Text("·")
                    Button("Registries") { router?.openSettings(.registries) }
                        .buttonStyle(.plain)
                        .underline()
                        .foregroundStyle(Theme.fg)
                        .fixedSize()
                }
                .font(.ui.caption)
                .foregroundStyle(Theme.fgMuted)
                #else
                Label {
                    Text("Pulled as \(credential.username) with the credentials for \(Text(credential.registry).font(.ui.caption.monospaced()).foregroundStyle(Theme.fg))")
                } icon: {
                    Image(systemName: "lock")
                }
                .font(.ui.caption)
                .foregroundStyle(Theme.fgMuted)
                #endif
            }
        }
        .task(id: image) {
            guard let session, let workspace = session.workspace, workspace.role != "viewer", !image.isEmpty else { return }
            if let data: SvcRegistries = try? await session.client.get("/workspaces/\(workspace.id.uuidString)/registries") {
                credential = svcCredential(data.registries ?? [], for: image)
            }
        }
    }
}

/// The exact image a service runs (ADR 0029), and a newer one when its tag moved: Update deploys
/// it. A database restarts on it after its checks, so it asks first.
struct SvcImageUpdate: View {
    let context: ServiceContext
    let isDatabase: Bool
    @State private var update: SvcImageUpdateInfo?
    @State private var running: String?
    /// The image the active deployment runs, without its digest: the name when no update names it.
    @State private var runningImage: String?
    @State private var loaded = false
    @State private var confirming = false
    @State private var busy = false
    @Environment(\.svcToast) private var toast
    @State private var window: (start: Int, end: Int, days: [Int])?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0)
            if loaded, running != nil || update != nil {
                if isDatabase {
                    SvcSetting("Image", detail: "The exact image the database runs, and newer images of its tag.",
                               keywords: "image update digest patch security") {
                        CardList {
                            HStack(spacing: 12) {
                                Image(systemName: "shippingbox").foregroundStyle(Theme.fgMuted)
                                VStack(alignment: .leading, spacing: 3) {
                                    if !imageName.isEmpty {
                                        Text(imageName).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg).lineLimit(1)
                                    }
                                    if let about { Text(about).font(.ui.caption).foregroundStyle(Theme.fgMuted) }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)
                            if update != nil { strip }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        if let about { Text(about).font(.ui.caption).foregroundStyle(Theme.fgMuted) }
                        if update != nil { strip.clipShape(.rect(cornerRadius: Theme.card)) }
                    }
                }
            }
        }
        .task(id: context.item.deployment?.id) { await load() }
        .confirmationDialog("Update \(context.service.name) to the newest \(update?.image ?? "")?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Update") { Task { await apply() } }
        } message: {
            Text("The database restarts on the new image (\(change)), usually in a few seconds. It is checked first, and a release that cannot open the data is refused with the database left running. Patch releases carry security and bug fixes; their release notes say what changed.")
        }
    }

    private var imageName: String { update?.image ?? runningImage ?? "" }

    private var change: String {
        guard let update else { return "" }
        if let c = update.currentVersion, let l = update.latestVersion, !c.isEmpty, !l.isEmpty, c != l { return "\(c) → \(l)" }
        if let l = update.latestVersion, !l.isEmpty { return l }
        return svcShortDigest(update.latestDigest)
    }

    private var about: AttributedString? {
        guard let running else { return nil }
        var out = AttributedString("Runs ")
        var digest = AttributedString(svcShortDigest(running))
        digest.font = Font.ui.caption.monospaced()
        out += digest
        if let v = update?.currentVersion, !v.isEmpty, update?.currentDigest == running { out += AttributedString(" (\(v))") }
        out += AttributedString(", the same image on every server and restart.")
        return out
    }

    private var strip: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up.circle").foregroundStyle(Theme.change)
            VStack(alignment: .leading, spacing: 2) {
                Text("A newer image: \(change)").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.change)
                if let update {
                    Text(detail(update)).font(.ui.caption).foregroundStyle(Theme.fgMuted)
                }
            }
            Spacer(minLength: 6)
            SmallButton(title: "Update", busy: busy && !isDatabase) {
                if isDatabase { confirming = true } else { Task { await apply() } }
            }
        }
        .padding(14)
        // Under the image, the card's last row: square, only the card's corners round it.
        .background(Rectangle().fill(Theme.change.opacity(0.1)))
    }

    private func detail(_ update: SvcImageUpdateInfo) -> String {
        var text = "found \(relativeTime(update.foundAt))"
        if let window {
            let next = svcNextWindow(start: window.start, end: window.end, days: window.days)
            text += " · applied by itself \(next == "now" ? "within minutes" : "from \(next)")"
        }
        return text
    }

    private func load() async {
        let id = context.service.id
        if let list: [SvcImageUpdateInfo] = try? await context.client.get("/projects/\(context.projectID.uuidString)/image-updates", query: context.query) {
            update = list.first { $0.serviceId == id }
        }
        if let d = context.item.deployment, d.status == .active {
            let detail: SvcDeploymentDigest? = try? await context.client.get("/deployments/\(d.id.uuidString)")
            running = detail?.deployment.source?.digest ?? update?.currentDigest
            runningImage = detail?.deployment.source?.image.map { String($0.split(separator: "@").first ?? "") }
        } else {
            running = nil
            runningImage = nil
        }
        if let config: JSONValue = try? await context.client.get("/services/\(id.uuidString)/config", query: context.query),
           let start = config["source.autoUpdate.startHour"].int, let end = config["source.autoUpdate.endHour"].int {
            window = (start, end, (config["source.autoUpdate.days"].array ?? []).compactMap(\.int))
        } else {
            window = nil
        }
        loaded = true
    }

    private func apply() async {
        busy = true
        defer { busy = false }
        if await svcRun(toast, success: "Deploying the newest image of \(update?.image ?? "the service")", {
            try await context.client.post("/services/\(context.service.id.uuidString)/image-update", query: context.query)
        }) {
            await load()
            await context.reload()
        }
    }
}

/// Update automatically (ADR 0053): a newer image of the tag is applied by itself inside a window,
/// once. Times are UTC, as servers keep them, with the device's own time beside them.
struct SvcAutoUpdateSetting: View {
    let isDatabase: Bool
    @Binding var draft: JSONValue

    var body: some View {
        let on = !draft["source.autoUpdate"].isNull
        let start = draft["source.autoUpdate.startHour"].int ?? 2
        let end = draft["source.autoUpdate.endHour"].int ?? 5
        let days = (draft["source.autoUpdate.days"].array ?? []).compactMap(\.int)
        SvcToggleSetting(title: "Update automatically",
                         detail: isDatabase ? "Take a newer image of the tag by itself, in this window. It is checked against the data first, as with Update."
                             : "Take a newer image of the tag by itself, in this window.",
                         keywords: "image update automatic maintenance window patch security",
                         isOn: Binding(get: { on }, set: {
                             draft["source.autoUpdate"] = $0 ? .object(["startHour": .number(2), "endHour": .number(5)]) : .null
                         })) {
            HStack(spacing: 6) {
                ForEach(svcDays, id: \.0) { day, letter, name in
                    let picked = days.isEmpty || days.contains(day)
                    Button { toggle(day, days) } label: {
                        Text(letter)
                            .font(.ui.footnote.weight(.medium))
                            .foregroundStyle(picked ? Theme.accentFg : Theme.fgMuted)
                            .frame(width: 34, height: 34)
                            .background(picked ? Theme.accent : Theme.fg.opacity(0.06), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(picked ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                Text("From").foregroundStyle(Theme.fgMuted)
                hourPicker("Window starts", Binding(get: { start }, set: { draft["source.autoUpdate.startHour"] = .number(Double($0)) }))
                Text("to").foregroundStyle(Theme.fgMuted)
                hourPicker("Window ends", Binding(get: { end }, set: { draft["source.autoUpdate.endHour"] = .number(Double($0)) }))
                Text("UTC").foregroundStyle(Theme.fgMuted)
            }
            .font(.ui.subheadline)
            Text(note(start: start, end: end)).font(.ui.caption).foregroundStyle(Theme.fgMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hourPicker(_ label: String, _ value: Binding<Int>) -> some View {
        Picker(label, selection: value) {
            ForEach(0..<24, id: \.self) { Text(svcHour($0)).tag($0) }
        }
        .pickerStyle(.menu)
        .tint(Theme.fg)
        .labelsHidden()
    }

    private func note(start: Int, end: Int) -> String {
        var parts: [String] = []
        if start == end { parts.append("Any time of the day.") } else if start > end { parts.append("Runs past midnight.") }
        if let hint = svcLocalHint(start: start, end: end) { parts.append("\(hint).") }
        parts.append("The update is tried once per new image; a failed one is not retried, and the service keeps its current image.")
        return parts.joined(separator: " ")
    }

    /// Every day picked is the same as none: it is said the short way.
    private func toggle(_ day: Int, _ days: [Int]) {
        var next = days
        if next.contains(day) { next.removeAll { $0 == day } } else { next.append(day) }
        next.sort()
        draft["source.autoUpdate.days"] = next.count == 7 ? .null : .array(next.map { .number(Double($0)) })
    }
}
