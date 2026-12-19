import SwiftUI

// NewProjectPage.tsx on the Mac: one palette over the Servera mark rising as a field of dots. Deploy
// a repository, a database, a ready-made template or an image, or start empty; paste a repository
// or an image and it is offered at once; words with spaces offer a prompt for an AI agent. The
// palette's own pages (a repository, a database, a template, an image) replace its list in place.

/// One row of a palette: its mark, its words, what it holds on the right, and what it does.
struct MacPaletteItem: Identifiable {
    let id: String
    var group: String?
    var icon: AnyView
    var label: AnyView
    var trailing: AnyView?
    var more = false
    var busy = false
    var tall = false
    /// The box the icon sits in: 20 on New Project, 24 or 28 in the ⌘K palettes.
    var iconBox: CGFloat = 20
    let action: () -> Void
}

/// The palette's list: 40-point rows, the one under the pointer or the arrows on surface-2.
struct MacPaletteList: View {
    let items: [MacPaletteItem]
    @Binding var selected: Int
    var empty: String = "Nothing matches."
    /// Still reading the choices: a spinner and `empty` (then what is being read) in place of
    /// "nothing matches", which would say the list is empty when it is only on its way.
    var loading = false
    var maxHeight: CGFloat = 460
    /// 40 on New Project; the ⌘K palettes' rows are min-h-11.
    var rowHeight: CGFloat = 40

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if items.isEmpty {
                        HStack(spacing: 8) {
                            if loading { DSSpinner(size: 14) }
                            Text(empty).ds(DS.Text.body)
                        }
                        .foregroundStyle(DS.fgMuted).frame(maxWidth: .infinity).padding(.vertical, rowHeight > 40 ? 32 : 24)
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if let group = item.group, index == 0 || items[index - 1].group != group {
                            Text(group).ds(DS.Text.micro, .semibold).foregroundStyle(DS.fgSubtle)
                                .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 6)
                        }
                        row(item, on: index == selected)
                            .id(item.id)
                            .onHover { if $0 { selected = index } }
                            .onTapGesture { item.action() }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
            // cmdk's list shows no scroller; the arrows and the wheel move it.
            .scrollIndicators(.never)
            .onChange(of: selected) { if items.indices.contains(selected) { proxy.scrollTo(items[selected].id) } }
        }
    }

    private func row(_ item: MacPaletteItem, on: Bool) -> some View {
        HStack(alignment: item.tall ? .top : .center, spacing: 12) {
            item.icon.frame(width: item.iconBox, height: item.iconBox).padding(.top, item.tall ? 2 : 0)
            item.label
                .ds(DS.Text.lead, leading: .none)
                .foregroundStyle(on ? DS.fg : DS.fgMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
            if item.busy { DSSpinner(size: 16).foregroundStyle(DS.fgMuted) } else if let trailing = item.trailing { trailing }
            if item.more { DSIcon(.chevronRight, size: 16).foregroundStyle(DS.fgSubtle) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, item.tall ? 10 : 0)
        .padding(.vertical, rowHeight > 40 ? 6 : 0)
        .frame(minHeight: rowHeight)
        .background(on ? DS.surface2 : .clear, in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The palette's search line: a back arrow on its pages, the icon, the field (lead type).
struct MacPaletteInput: View {
    let placeholder: String
    @Binding var text: String
    var icon: DSIcons = .search
    var mono = false
    var back: (() -> Void)?
    var onMove: (Int) -> Void = { _ in }
    var onSubmit: () -> Void = {}
    var onEscape: () -> Void = {}
    /// 48 with lead type on New Project; 56 with title type and an Esc key in the ⌘K palettes.
    var large = false
    /// The field's identifier, for the UI tests.
    var identifier = "palette-input"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let back {
                DSIconButton(.arrowLeft, label: "Back", size: .sm, iconSize: 16, action: back).frame(width: 28, height: 28)
            }
            DSIcon(icon, size: 16).foregroundStyle(DS.fgSubtle)
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(DS.fgSubtle))
                .textFieldStyle(.plain)
                .focused($focused)
                .accessibilityIdentifier(identifier)
                .ds(large ? DS.Text.title : DS.Text.lead, design: mono ? .mono : .sans, leading: .none)
                .foregroundStyle(DS.fg)
                .onSubmit(onSubmit)
                .onKeyPress(.downArrow) { onMove(1); return .handled }
                .onKeyPress(.upArrow) { onMove(-1); return .handled }
                .onKeyPress(.escape) { onEscape(); return .handled }
                .onKeyPress(.leftArrow, phases: .down) { press in
                    guard text.isEmpty, let back else { return .ignored }
                    back()
                    return .handled
                }
            if large { DSKbd("Esc") }
        }
        .padding(.horizontal, 14)
        .frame(height: large ? 56 : 48)
        .dsHairline(.bottom)
        .task {
            // Asked once more after the field has joined the window: in onAppear alone the home
            // window's sidebar can keep the keyboard, and typing and Esc then go nowhere.
            focused = true
            try? await Task.sleep(for: .milliseconds(120))
            focused = true
        }
    }
}

/// New Project as the window's page (NewProjectPage.tsx): no sidebar, Back and the title in the
/// window's bar; the palette over the mark.
struct MacNewProjectScreen: View {
    let installation: Installation
    let workspaceID: UUID?
    var start: HomeNewRoute?
    let onCreated: (HomeCreated) -> Void
    let onCancel: () -> Void
    let onCompose: () -> Void
    let onRailway: () -> Void

    var body: some View {
        MacNewProjectPage(installation: installation, workspaceID: workspaceID, start: start, onCreated: onCreated,
                          onCancel: onCancel, onCompose: onCompose, onRailway: onRailway)
            .macPageBar(title: "New Project", back: onCancel)
    }
}

extension View {
    /// A page of the whole window: Back and its title where the sidebar's toggle and the window's
    /// title were, the bar on the page's own ground.
    func macPageBar(title: String, back: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 12) {
                    DSButton("Back", variant: .ghost, size: .sm, icon: .arrowLeft, action: back)
                        .keyboardShortcut("[", modifiers: .command)
                    Text(title).ds(DS.Text.subtitle, .semibold).foregroundStyle(DS.fg).fixedSize()
                }
                .padding(.leading, 4)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .navigationTitle(title)
        .toolbar(removing: .title)
        .macToolbarGround()
    }
}

struct MacNewProjectPage: View {
    let installation: Installation
    let workspaceID: UUID?
    var start: HomeNewRoute?
    let onCreated: (HomeCreated) -> Void
    let onCancel: () -> Void
    /// Opens the Compose import as the window's own page (no sidebar); without, it opens here.
    var onCompose: (() -> Void)?
    /// Opens the Railway import as the window's own page; without, it opens here in a sheet.
    var onRailway: (() -> Void)?
    @State private var model: HomeNewProjectModel?
    @State private var view: Page = .root
    @State private var query = ""
    @State private var selected = 0
    @State private var stacks: [HomeStack] = []
    @State private var templates: [HomeTemplate]?
    @State private var stacksLoaded = false
    @State private var repos: Loadable<[HomeGitRepo]> = .loading
    @State private var category: String?
    @State private var copied = false
    @State private var importing: HomeNewRoute?

    enum Page: Equatable { case root, repo, database, template, image }

    var body: some View {
        if importing == .compose, let model {
            // A page of its own, as the dashboard's /import/compose is.
            MacComposeImportPage(model: model, back: { importing = nil })
                .navigationTitle("New Project")
                .toast(Binding(get: { model.toast }, set: { model.toast = $0 }))
        } else {
            picker
        }
    }

    private var picker: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                DS.bg
                MacMarkBackdrop()
                VStack(spacing: 0) {
                    if let model { card(model) }
                }
                .frame(width: 460)
                .background {
                    ZStack { DS.bg; DS.material }
                        .clipShape(.rect(cornerRadius: DS.Radius.panel, style: .continuous))
                }
                .clipShape(.rect(cornerRadius: DS.Radius.panel, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous).strokeBorder(DS.borderStrong, lineWidth: 1))
                .dsShadow(Self.lift, radius: DS.Radius.panel)
                .padding(.top, proxy.size.height * 0.18)
            }
        }
        .sheet(item: Binding(get: { importing == .compose ? nil : importing }, set: { importing = $0 })) { route in
            if let model {
                Group {
                    HomeRailwayImport(model: model)
                }
                .frame(minWidth: 620, minHeight: 560)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { importing = nil } } }
            }
        }
        .onAppear {
            guard model == nil else { return }
            model = HomeNewProjectModel(installation: installation, workspaceID: workspaceID, onCreated: onCreated)
            switch start {
            case .repo(let q): open(.repo, q)
            case .database: open(.database)
            case .template: open(.template)
            case .image(let q): open(.image, q)
            case .compose: if let onCompose { onCompose() } else { importing = start }
            case .railway: if let onRailway { onRailway() } else { importing = start }
            case nil: break
            }
        }
        .task {
            // The templates (Template) and the databases (Database) are read as the page opens,
            // so either list is there by the time it is chosen.
            async let stackList: [HomeStack]? = try? installation.client().get("/stacks")
            async let templateList: [HomeTemplate]? = try? installation.client().get("/templates")
            if let list = await stackList { stacks = list }
            stacksLoaded = true
            templates = await templateList ?? []
        }
        .toast(Binding(get: { model?.toast }, set: { model?.toast = $0 }))
    }

    /// 0 0 0 1px border-strong, 0 24px 64px -20px rgb(0 0 0 / .5).
    private static let lift: DynamicShadow = {
        let layer = [ShadowLayer(x: 0, y: 24, blur: 64, spread: -20, color: RGBA(0, 0, 0, 0.5))]
        return DynamicShadow(light: layer, dark: layer)
    }()

    private func open(_ page: Page, _ q: String = "") {
        view = page
        query = q
        selected = 0
    }

    @ViewBuilder
    private func card(_ model: HomeNewProjectModel) -> some View {
        let items = items(model)
        let back: (() -> Void)? = view == .root ? nil : { open(.root) }
        switch view {
        case .image:
            imagePage(model, back: back!)
        default:
            MacPaletteInput(placeholder: placeholder, text: $query, icon: view == .root ? .sparkles : .search, back: back,
                            onMove: { by in if !items.isEmpty { selected = (selected + by + items.count) % items.count } },
                            onSubmit: { if items.indices.contains(selected) { items[selected].action() } },
                            onEscape: { if let back { back() } else { onCancel() } }, identifier: "new-project-field")
                .onChange(of: query) { selected = 0; copied = false }
            if view == .template, categories.count > 1 {
                HStack {
                    Menu {
                        Picker("Category", selection: $category) {
                            Text("All categories  \(stacks.count)").tag(String?.none)
                            Divider()
                            ForEach(categories, id: \.self) { c in
                                Text("\(c)  \(stacks.filter { $0.category == c }.count)").tag(Optional(c))
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(category ?? "All categories").ds(DS.Text.caption, .medium, leading: .none)
                            DSIcon(.chevronDown, size: 14)
                        }
                        .foregroundStyle(DS.fgMuted)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(DS.surface2, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
                    }
                    .menuStyle(.button).toggleStyle(.automatic).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.top, 8)
            }
            MacPaletteList(items: items, selected: $selected, empty: emptyText, loading: loadingList,
                           maxHeight: view == .template ? 500 : 460)
            if view == .repo { repoFooter(model) }
        }
    }

    private var placeholder: String {
        switch view {
        case .root: "Describe your project, or paste a repository or image"
        case .repo: "Search repositories, or paste an address"
        case .database: "Choose a database"
        case .template: stacks.isEmpty ? "Search templates" : "Search \(stacks.count) templates"
        case .image: "nginx:alpine"
        }
    }

    /// The list of this page is still on its way.
    private var loadingList: Bool {
        switch view {
        case .repo: if case .loading = repos { true } else { false }
        case .database: templates == nil
        case .template: stacks.isEmpty && !stacksLoaded
        default: false
        }
    }

    private var emptyText: String {
        if loadingList {
            switch view {
            case .repo: return "Reading your repositories…"
            case .database: return "Reading the databases…"
            case .template: return "Reading the templates…"
            default: break
            }
        }
        return switch view {
        case .database: "No database matches."
        case .template: "No template matches."
        case .repo: repos.value?.isEmpty == true ? "Your Git accounts have no repositories yet." : "No repository matches. Paste its address."
        default: "Nothing matches."
        }
    }

    private var categories: [String] {
        Array(Set(stacks.map(\.category))).sorted { $0.localizedCompare($1) == .orderedAscending }
    }

    // MARK: Items

    private func items(_ model: HomeNewProjectModel) -> [MacPaletteItem] {
        switch view {
        case .root: rootItems(model)
        case .repo: repoItems(model)
        case .database: databaseItems(model)
        case .template: templateItems(model)
        case .image: []
        }
    }

    private func icon(_ icon: DSIcons) -> AnyView { AnyView(DSIcon(icon, size: 16).foregroundStyle(DS.fgMuted)) }
    private func logo(_ name: String) -> AnyView { AnyView(Image(name).resizable().scaledToFit().frame(width: 20, height: 20)) }
    private func provider(_ p: String) -> AnyView {
        p == "github"
            ? AnyView(Image("logo-github").resizable().renderingMode(.template).scaledToFit().foregroundStyle(DS.fg).frame(width: 16, height: 16))
            : icon(.gitBranch)
    }

    private func rootItems(_ model: HomeNewProjectModel) -> [MacPaletteItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let url = HomeRepoText.githubURL(q) ?? (HomeRepoText.isOtherURL(q) ? HomeRepoText.trimmed(q) : nil)
        let ownerName = url == nil && HomeRepoText.isOwnerName(q) ? q : nil
        let image = url == nil && q.count > 1 && !q.contains(" ") && HomeRepoText.isImage(q) && (q.contains(":") || q.contains("/")) ? q : nil
        let prose = q.contains(" ") && url == nil
        let filter = url == nil && image == nil
        let templateWords = stacks.map { "\($0.name) \($0.key)" }.joined(separator: " ")
        var list: [MacPaletteItem] = []
        if let repo = url ?? ownerName {
            let p = HomeRepoText.provider(repo)
            list.append(MacPaletteItem(id: "deploy-repo", icon: provider(p),
                                       label: AnyView(Text("Deploy \(Text(HomeRepoText.label(repo)).fontWeight(.medium))\(p == "github" ? " from GitHub" : "")")),
                                       busy: model.busy == "repo:\(repo)") { model.deployRepo(repo) })
        }
        if let image {
            list.append(MacPaletteItem(id: "deploy-image", icon: logo("logo-docker"),
                                       label: AnyView(Text("Deploy the \(Text(image).fontWeight(.medium)) image")),
                                       busy: model.busy == "image:\(image)") { model.deployImage(image) })
        }
        let choices: [(String, String, String, AnyView, Bool, String?, () -> Void)] = [
            ("repo", "git repository repo github gitlab gitea forgejo source code", "Git Repository", AnyView(DSGitReposMark(size: 20)), true, nil,
             { open(.repo, (url ?? ownerName) == nil ? q : "") }),
            ("database", "database postgres postgresql mysql mariadb redis valkey mongodb", "Database", icon(.database), true, nil, { open(.database) }),
            ("template", "template stack app \(templateWords)", "Template", icon(.layers), true, nil, { open(.template) }),
            ("image", "docker image container registry", "Docker Image", logo("logo-docker"), true, nil, { open(.image, image ?? "") }),
            ("bucket", "bucket storage s3 files object", "Bucket", icon(.archive), false, "bucket", { model.bucket() }),
            ("compose", "docker compose yaml yml file import stack", "Docker Compose", icon(.fileCodeCorner), true, nil, { if let onCompose { onCompose() } else { importing = .compose } }),
            ("railway", "import railway move migrate", "Import from Railway", icon(.download), false, nil, { if let onRailway { onRailway() } else { importing = .railway } }),
            ("empty", "empty project blank", "Empty Project", icon(.squareDashed), false, "empty", { model.empty() }),
        ]
        for c in choices where !filter || HomePalette.matches(c.1, q) {
            list.append(MacPaletteItem(id: c.0, icon: c.3, label: AnyView(Text(c.2)), more: c.4,
                                       busy: c.5.map { model.busy == $0 } ?? false, action: c.6))
        }
        if prose {
            list.append(MacPaletteItem(id: "agent", group: "Or let your AI agent build it", icon: icon(.bot),
                                       label: AnyView(Text("\(copied ? "Copied the prompt" : "Copy a prompt for your agent") \(Text("“\(q)”").foregroundStyle(DS.fgSubtle))"))) {
                dsCopy(HomeNewProjectText.agentPrompt(origin: homeOrigin(model.installation), description: q))
                copied = true
            })
        }
        return list
    }

    private func repoItems(_ model: HomeNewProjectModel) -> [MacPaletteItem] {
        let list = (repos.value ?? []).sorted { ($0.pushedAt ?? .distantPast) > ($1.pushedAt ?? .distantPast) }
        let typed = HomeRepoText.name(query)
        let custom = HomeRepoText.isRef(typed) && !list.contains { HomeRepoText.same($0.source, typed) }
        let busy = model.busy?.hasPrefix("repo:") == true ? String(model.busy!.dropFirst(5)) : nil
        var items: [MacPaletteItem] = []
        if custom {
            items.append(MacPaletteItem(id: "custom", icon: provider(HomeRepoText.provider(typed)),
                                        label: AnyView(Text("Deploy \(Text(HomeRepoText.label(typed)).fontWeight(.medium))")),
                                        busy: busy.map { HomeRepoText.same($0, typed) } ?? false) { model.deployRepo(typed) })
        }
        for repo in list where HomePalette.matches("\(repo.fullName) \(repo.connection ?? "") \(repo.source)", query) {
            items.append(MacPaletteItem(id: repo.id, icon: provider(repo.provider ?? "github"), label: AnyView(Text(repo.fullName).lineLimit(1)),
                                        trailing: AnyView(HStack(spacing: 6) {
                                            if repo.private { DSIcon(.lock, size: 12) }
                                            if let at = repo.pushedAt { Text(DSFormat.relative(at)).ds(DS.Text.micro, leading: .none) }
                                        }.foregroundStyle(DS.fgSubtle)),
                                        busy: busy.map { HomeRepoText.same($0, repo.source) } ?? false) {
                model.deployRepo(repo.source, branch: repo.defaultBranch)
            })
        }
        return items
    }

    private func databaseItems(_ model: HomeNewProjectModel) -> [MacPaletteItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let rows = (templates ?? []).flatMap { t -> [(id: String, t: HomeTemplate, v: String?)] in
            let earlier = q.isEmpty ? [] : (t.versions ?? []).dropFirst().map { (id: "\(t.key)-\($0)", t: t, v: Optional($0)) }
            return [(id: t.key, t: t, v: nil)] + earlier
        }.filter { HomePalette.matches("\($0.t.name) \($0.t.key) \($0.v ?? $0.t.versions?.first ?? "")", q) }
        return rows.map { row in
            MacPaletteItem(id: row.id,
                           icon: AnyView(ServiceIcon(kind: "database", template: row.t.key, icon: row.t.icon, sourceType: nil, repo: nil, image: nil, size: 20)),
                           label: AnyView(Text(row.t.name)),
                           trailing: (row.v ?? row.t.versions?.first).map { AnyView(Text($0).ds(DS.Text.micro, leading: .none).foregroundStyle(DS.fgSubtle)) },
                           busy: model.busy == "db:\(row.t.key):\(row.v ?? "")") {
                model.deployDatabase(row.t.key, name: row.t.name, version: row.v)
            }
        }
    }

    private func templateItems(_ model: HomeNewProjectModel) -> [MacPaletteItem] {
        let shown = categories.filter { category == nil || $0 == category }
        var items: [MacPaletteItem] = []
        for c in shown {
            let matching = stacks.filter { $0.category == c && HomePalette.matches("\($0.name) \($0.key) \($0.category) \($0.description)", query) }
                .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
            for st in matching {
                items.append(MacPaletteItem(id: st.key, group: category == nil ? c : nil,
                                            icon: AnyView(TemplateMark(icon: st.icon, size: 24)),
                                            label: AnyView(VStack(alignment: .leading, spacing: 2) {
                                                Text(st.name).ds(DS.Text.lead, .medium).foregroundStyle(DS.fg)
                                                Text(st.description).ds(DS.Text.caption, leading: .snug).foregroundStyle(DS.fgMuted)
                                                    .fixedSize(horizontal: false, vertical: true)
                                                HStack(spacing: 12) {
                                                    Text(st.services.map(\.name).joined(separator: " + "))
                                                    Text(st.license)
                                                }
                                                .ds(DS.Text.micro).foregroundStyle(DS.fgSubtle).padding(.top, 4)
                                            }),
                                            busy: model.busy == "stack:\(st.key)", tall: true) { model.deployStack(st) })
            }
        }
        return items
    }

    // MARK: Pages that are not lists

    private func repoFooter(_ model: HomeNewProjectModel) -> some View {
        HStack {
            if repos.value == nil, case .failed = repos {
                MacQuietLink(title: "Connect a Git provider in Settings") { MacSettingsState.shared.open(.pane(.github)) }
            } else {
                MacQuietLink(title: "Git servers") { MacSettingsState.shared.open(.pane(.github)) }
            }
            Spacer()
            MacQuietLink(title: "Refresh") { Task { await loadRepos(model) } }
        }
        .padding(.horizontal, 14).frame(height: 36)
        .dsHairline(.top)
        .task { await loadRepos(model) }
    }

    private func loadRepos(_ model: HomeNewProjectModel) async {
        var q: [String: String] = [:]
        if let id = model.workspaceID { q["workspace"] = id.uuidString }
        do {
            repos = .loaded(try await model.client.get("/git/repos", query: q))
        } catch {
            if repos.value == nil { repos = .failed(homeMessage(error)) }
        }
    }

    private static let examples = ["nginx:alpine", "ghcr.io/owner/app:latest", "quay.io/owner/app:tag", "registry.gitlab.com/owner/app:tag", "traefik/whoami"]

    private func imagePage(_ model: HomeNewProjectModel, back: @escaping () -> Void) -> some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let valid = !q.isEmpty && HomeRepoText.isImage(q)
        return VStack(spacing: 0) {
            MacPaletteInput(placeholder: "nginx:alpine", text: $query, icon: .package, mono: true, back: back,
                            onSubmit: { if valid, model.busy == nil { model.deployImage(q) } }, onEscape: back)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if model.busy == "image:\(q)" {
                        DSSpinner(size: 14)
                        Text("Deploying…")
                    } else if !q.isEmpty && !valid {
                        Text("Not an image reference")
                    } else if valid {
                        Text("Press Enter to deploy \(Text(q).font(.system(size: DS.Text.caption, design: .monospaced)).foregroundStyle(DS.fg))")
                    } else {
                        Text("Enter an image from Docker Hub or any public registry")
                    }
                    Spacer(minLength: 4)
                    DSInfoTip("The image is pulled on the server and pinned by digest; private registries are not supported yet.")
                }
                .ds(DS.Text.caption)
                .foregroundStyle(!q.isEmpty && !valid ? DS.warning : DS.fgMuted)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(!q.isEmpty && !valid ? DS.warningSoft : DS.surface2.opacity(0.6),
                            in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Examples").ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted).padding(.bottom, 4)
                    ForEach(Self.examples, id: \.self) { ex in
                        Button { query = ex } label: {
                            Text(ex).ds(DS.Text.caption, design: .mono).foregroundStyle(DS.fgMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.surface2.opacity(0.4), in: .rect(cornerRadius: DS.Radius.control, style: .continuous))
            }
            .padding(8)
        }
    }
}

extension HomeNewRoute: Identifiable {
    public var id: String {
        switch self {
        case .repo(let q): "repo:\(q)"
        case .database: "database"
        case .template: "template"
        case .image(let q): "image:\(q)"
        case .compose: "compose"
        case .railway: "railway"
        }
    }
}
