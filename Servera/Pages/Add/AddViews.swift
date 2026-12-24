import Foundation

// What each step shows under the field, worded as the dashboard words it (web/src/features/add/views).
extension AddModel {
    var view: AddView {
        var view = asked
        if view.items.isEmpty, !view.waiting, view.note == nil, !typed.isEmpty { view.note = .init(text: "Nothing here is called “\(typed)”") }
        return view
    }

    private var asked: AddView {
        switch frame.step {
        case .start: start
        case .git(let use): git(use)
        case .apps(let repo, let apps, let use): self.apps(repo, apps, use)
        case .folder(let repo, let folders, let runtime): folder(repo, folders, runtime)
        case .unread(let repo, let use): unread(repo, use)
        case .connect: AddView(ask: "Which account?", items: shelf.github.pending ? [] : accounts, waiting: shelf.github.pending)
        case .server(let kind): server(kind)
        case .token(let kind, let address): token(kind, address)
        case .database: database
        case .template: template
        case .image: image
        case .language(let schedule): language(schedule: schedule)
        case .starter(let runtime): starter(runtime)
        case .cron: cron
        case .url: url
        case .command(let image): command(image)
        case .when(let job): when(job)
        case .compose: composeView
        case .prompt: promptView
        }
    }

    private var typed: String { said.trimmed }

    // MARK: The first question

    private var start: AddView {
        let ask = "Paste a link, or say what you need"
        if typed.isEmpty { return AddView(ask: ask, items: AddChoice.allCases.filter(offers).map { choice($0, logos: true) }) }
        let found = ready ? find(said) : []
        if !ready || (repos.pending && patient && !AddFind.isCertain(said, found.first)) { return AddView(ask: ask, waiting: true) }
        let items = found.prefix(30).flatMap(items)
        if let problem, !AddFind.isCertain(said, found.first) {
            return AddView(ask: ask, items: [again { await self.readAll() }] + items, note: .init(text: problem, bad: true))
        }
        return AddView(ask: ask, items: items)
    }

    private func offers(_ choice: AddChoice) -> Bool {
        switch choice {
        // An older installation plans no folder; a Mac reads one for it (MacOlderDrop).
        #if os(iOS)
        case .folder: model.plansFolders == true
        #endif
        // It calls an address somebody typed: only the installation's administrator does. The dashboard has the page.
        case .dokploy: admin && model.movesDokploy == true
        default: true
        }
    }

    private func choice(_ choice: AddChoice, logos: Bool = false) -> AddItem {
        let act: AddItem.Act = switch choice {
        case .git: .now { self.go(.git(.app)) }
        case .folder: .now { self.choosingFolder = true }
        case .database: .now { self.go(.database) }
        case .template: .now { self.go(.template) }
        case .image: .now { self.go(.image) }
        case .function: .now { self.go(.language(schedule: false)) }
        case .cron: .now { self.go(.cron) }
        case .bucket: .work { try await self.makeBucket() }
        case .compose: .now { self.go(.compose) }
        case .railway: .now { self.railway() }
        case .dokploy: .open(installation.dashboardURL.appending(path: "import/dokploy"))
        case .empty: home ? .now { self.naming = true } : .work { try await self.makeEmpty() }
        case .prompt: .now { self.go(.prompt) }
        }
        return AddItem(id: choice.rawValue, mark: .choice(choice), name: choice.name(home: home), hint: choice == .prompt ? "Claude Code, Cursor, Codex…" : nil, end: logos ? .logos(choice) : nil, act: act)
    }

    private func items(_ found: AddFound) -> [AddItem] {
        switch found {
        case .choice(let choice):
            guard offers(choice) else { return [] }
            var item = self.choice(choice)
            if choice == .cron { item.hint = AddSchedule.read(said).map { $0.utc ? "\($0.name) UTC" : $0.name } }
            return [item]
        case .repo(let ref, let known):
            return [AddItem(id: "repo:\(ref.repo)", mark: .provider(known?.host ?? AddGit.provider(ref.repo)), verb: "Deploy", name: AddGit.label(ref.repo), hint: Self.within(ref),
                            end: known?.pushedAt.map { .text(Format.ago($0)) }, act: .work { try await self.pick(ref, known: known, .app) }, ahead: { self.peek(ref, known: known) })]
        case .image(let image): return [AddItem(id: "image:\(image)", mark: .image(image), verb: "Run", name: image, act: .work { try await self.makeImage(image) })]
        case .compose(let content, let url, let image): return items(AddComposeFile(content: content, url: url, projectId: project?.id), runs: image)
        case .database(let database, let version):
            return [AddItem(id: "database:\(database.key):\(version ?? "")", mark: .database(database), verb: "Create", name: [database.name, version].compactMap { $0 }.joined(separator: " "),
                            act: .work { try await self.makeDatabase(database, version) })]
        case .template(let template):
            var item = self.item(template)
            (item.id, item.verb, item.hint, item.small) = ("template:\(template.key)", "Deploy", item.small, nil)
            return [item]
        case .function(let runtime):
            return [AddItem(id: "function:\(runtime.key)", mark: .choice(.function), verb: "Write a", name: "\(runtime.name) Function", act: .now { self.go(.starter(runtime)) })]
        case .prompt: return [prompt()]
        }
    }

    /// The folder and the branch an address names.
    private static func within(_ ref: AddRepoRef) -> String? {
        let parts = [ref.rootDir, ref.branch].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    // MARK: Repositories

    private func git(_ use: AddUse) -> AddView {
        let list = repos.data ?? []
        let ask = !list.isEmpty || repos.pending ? "Search, or paste a link" : "Paste a repository’s link"
        let linked = links(use)
        if !linked.isEmpty { return AddView(ask: ask, items: linked) }
        if repos.pending { return AddView(ask: ask, waiting: true) }
        if let error = repos.error { return AddView(ask: ask, items: [again { await self.readRepos() }], note: .init(text: error, bad: true)) }

        let ways = typed.isEmpty ? accounts : []
        if list.isEmpty {
            if !typed.isEmpty { return AddView(ask: ask, note: .init(text: "This is no link to a repository")) }
            if admin, shelf.github.pending { return AddView(ask: ask, waiting: true) }
            return AddView(ask: ask, items: ways, note: ways.isEmpty ? .init(text: "No Git account is connected yet. An administrator connects one in Settings.") : nil)
        }
        let found = AddFind.repos(list, said)
        let more = AddItem(id: "connect", mark: .icon(.link2), name: "Connect Another Account…", act: .now { self.go(.connect) })
        return AddView(ask: ask, items: found.map { item($0, use) } + (ways.isEmpty ? [] : [more]), note: found.isEmpty ? .init(text: "None of your repositories is called “\(typed)”") : nil)
    }

    private func again(_ read: @escaping @MainActor () async -> Void) -> AddItem { AddItem(id: "again", name: "Try Again", act: .work(read)) }

    private func item(_ r: AddRepo, _ use: AddUse) -> AddItem {
        let ref = AddRepoRef(repo: r.source)
        let slash = r.fullName.lastIndex(of: "/").map(r.fullName.index(after:)) ?? r.fullName.startIndex
        return AddItem(id: "repo:\(r.source)", mark: .provider(r.host), name: String(r.fullName[slash...]), of: String(r.fullName[..<slash]), end: r.pushedAt.map { .text(Format.ago($0)) },
                       act: .work { try await self.pick(ref, known: r, use) }, ahead: { self.peek(ref, known: r) })
    }

    /// The repositories an address or owner/name can mean: what is typed as "acme/shop" may also be the
    /// beginning of a name.
    private func links(_ use: AddUse) -> [AddItem] {
        let list = repos.data ?? []
        return AddUnderstand.read(said).compactMap { meaning in
            guard case .repo(let ref) = meaning else { return nil }
            let known = AddFind.known(list, ref.repo)
            guard said.contains(":") || known != nil || AddFind.repos(list, said).isEmpty else { return nil }
            return AddItem(id: "repo:\(ref.repo)", mark: .provider(AddGit.provider(ref.repo)), verb: use == .app ? "Deploy" : nil, name: AddGit.label(ref.repo), hint: Self.within(ref),
                           act: .work { try await self.pick(ref, known: known, use) }, ahead: { self.peek(ref, known: known) })
        }
    }

    private func apps(_ repo: AddRepoRef, _ apps: [String], _ use: AddUse) -> AddView {
        let label = AddGit.label(repo.repo)
        let typed = typed.unslashed
        let shown = apps.filter { typed.isEmpty || ($0.isEmpty ? label : $0).localizedCaseInsensitiveContains(typed) }
        func one(_ folder: String) -> AddItem {
            var code = repo
            code.rootDir = folder.isEmpty ? nil : folder
            return AddItem(id: "app:\(folder)", name: folder.isEmpty ? "The Whole Repository" : folder, act: .work { [code] in try await self.begin(code, use) })
        }
        var items = shown.map(one)
        if typed.isEmpty {
            if use == .app { items.insert(AddItem(id: "all", name: "All \(apps.count) Apps", act: .work { try await self.makeApps(repo, apps) }), at: 0) }
            if !apps.contains("") { items.append(one("")) }
        } else if shown.isEmpty { items = [one(typed)] }
        return AddView(ask: "Which app of \(label)?", items: items)
    }

    private func folder(_ repo: AddRepoRef, _ folders: [String], _ runtime: AddRuntime) -> AddView {
        let typed = typed.unslashed
        let shown = folders.filter { typed.isEmpty || $0.localizedCaseInsensitiveContains(typed) }
        return AddView(ask: "Which folder has \(runtime.entry ?? "the code")?", items: (shown.isEmpty && !typed.isEmpty ? [typed] : shown).map { folder in
            var code = repo
            code.rootDir = folder.isEmpty ? nil : folder
            return AddItem(id: "folder:\(folder)", name: folder.isEmpty ? "The Whole Repository" : folder, act: .work { [code] in try await self.makeFunction(runtime, of: code) })
        })
    }

    /// A repository nobody here can read: it is another account's, or it is not there.
    private func unread(_ repo: AddRepoRef, _ use: AddUse) -> AddView {
        if !typed.isEmpty { return git(use) }
        let provider = AddGit.provider(repo.repo)
        var items = [AddItem(id: "anyway", mark: .icon(.link2), name: "Deploy It Anyway", act: .work { try await self.begin(repo, use) })]
        if admin { items.insert(AddItem(id: "connect", mark: .provider(provider), name: provider == .git ? "Connect Its Account…" : "Connect \(provider.name)…", act: .now { self.go(.connect) }), at: 0) }
        return AddView(ask: "Paste another link", items: items, note: .init(text: "\(AddGit.label(repo.repo)) is private, or it does not exist"))
    }

    // MARK: Connecting an account

    /// The ways to a repository that is not public, for who may connect them: accounts are the installation's.
    private var accounts: [AddItem] {
        guard admin else { return [] }
        return github + [
            AddItem(id: "gitlab", mark: .provider(.gitlab), verb: "Connect", name: "GitLab…", act: .now { self.go(.server(.gitlab)) }),
            AddItem(id: "gitea", mark: .provider(.gitea), verb: "Connect", name: "Gitea or Forgejo…", act: .now { self.go(.server(.gitea)) }),
        ]
    }

    private var github: [AddItem] {
        guard let github = shelf.github.data, github.configured == true else {
            return [AddItem(id: "github", mark: .provider(.github), verb: "Connect", name: "GitHub", leaves: true, act: .now { self.connectGitHub() })]
        }
        guard let app = github.app else { return [] }
        let install = AddItem.Act.work { try await self.installGitHub() }
        if (github.installations ?? []).isEmpty { return [AddItem(id: "install", mark: .provider(.github), name: "Choose Repositories on GitHub", leaves: true, act: install)] }
        if let mine = github.workspaces?.first(where: { $0.id == workspace?.id }),
           !(github.installations ?? []).contains(where: { CodeSource.mayUse(mine.accounts ?? [], $0.account.lowercased()) }) {
            return [AddItem(id: "sources", mark: .icon(.settings2), name: "Choose the Accounts of \(workspace?.name ?? "This Workspace")…", act: .now { self.leave(for: .sources) })]
        }
        // GitHub installs a private app only on the account that owns it.
        if app.public != true, let url = app.advancedUrl.flatMap(URL.init) {
            return [AddItem(id: "install", mark: .provider(.github), verb: "Connect", name: "Another GitHub Account", hint: "Make the app public on GitHub first", act: .open(url))]
        }
        return [AddItem(id: "install", mark: .provider(.github), verb: "Connect", name: "Another GitHub Account", leaves: true, act: install)]
    }

    private static let anAddress = AddPattern(#"^https?://[\w.-]+(?::\d+)?(?:/[\w./-]*)?$"#, .caseInsensitive)
    private static let scheme = AddPattern("^https?://", .caseInsensitive)

    private func server(_ kind: AddGitServer) -> AddView {
        var typed = typed
        while typed.hasSuffix("/") { typed.removeLast() }
        let address = Self.scheme.fits(typed) ? typed : "https://\(typed.isEmpty ? (kind == .gitlab ? "gitlab.com" : "codeberg.org") : typed)"
        let fits = Self.anAddress.fits(address) && (address.contains(".") || address.contains("localhost"))
        let provider = typed.isEmpty ? (kind == .gitlab ? .gitlab : .forgejo) : AddGit.provider("\(address)/a/b")
        return AddView(ask: kind == .gitlab ? "The address of your GitLab" : "The address of your Gitea or Forgejo",
                       items: fits ? [AddItem(id: address, mark: .provider(provider), name: address.replacingOccurrences(of: "https://", with: ""), act: .now { self.go(.token(kind, address: address)) })] : [],
                       note: fits ? nil : .init(text: "This is no address"))
    }

    private func token(_ kind: AddGitServer, _ address: String) -> AddView {
        let host = Self.scheme.replacing(in: address, with: "")
        let mark = AddItem.Mark.provider(kind == .gitlab ? .gitlab : AddGit.provider("\(address)/a/b"))
        let page = kind == .gitlab ? "/-/user_settings/personal_access_tokens?name=Servera&scopes=api,read_repository" : "/user/settings/applications"
        var items: [AddItem] = []
        if !typed.isEmpty {
            let token = typed
            items = [AddItem(id: "connect", mark: mark, verb: "Connect", name: host, act: .work { try await self.connect(kind, address: address, token: token) })]
        } else if let url = URL(string: address + page) {
            // GitLab's page opens with what the token must allow filled in; the others' is said.
            items = [AddItem(id: "token", mark: mark, name: "Make One on \(host)", hint: kind == .gitea ? "repository: read and write, user: read" : nil, act: .open(url))]
        }
        return AddView(ask: "An access token of \(host)", items: items,
                       note: address.hasPrefix("http:") ? .init(text: "Without HTTPS the token travels unprotected: only for a server on your own network") : nil, secret: true)
    }

    // MARK: Databases, templates, images

    /// The rows of something the server lists; when it could not be read, or none fits, why.
    private func listed(_ ask: String, _ items: [AddItem], templates: [AddTemplate]? = nil) -> AddView {
        if !items.isEmpty { return AddView(ask: ask, items: items, templates: templates) }
        if !ready { return AddView(ask: ask, waiting: true, templates: templates) }
        if let problem { return AddView(ask: ask, items: [again { await self.readAll() }], note: .init(text: problem, bad: true)) }
        return AddView(ask: ask, note: .init(text: "Nothing here is called “\(typed)”"), templates: templates)
    }

    private static let tag = AddPattern(#":(\d[\d.]*)"#)

    private var database: AddView {
        let named = !typed.isEmpty
        return listed("Which database?", AddFind.databases(shelf.databases.data ?? [], said).map { database, version in
            // Licences that ask something of who runs the database for others.
            let telling = database.license.flatMap { $0.hasPrefix("AGPL") || $0.hasPrefix("SSPL") ? $0 : nil }
            let newest = version ?? Self.tag.first(in: database.image ?? "")?[1]
            return AddItem(id: "database:\(database.key):\(version ?? "")", mark: .database(database), name: named ? [database.name, version].compactMap { $0 }.joined(separator: " ") : database.name,
                           hint: telling, end: named ? nil : newest.map { .text($0) }, act: .work { try await self.makeDatabase(database, version) })
        })
    }

    /// What the most people look for comes first; a new category stands at the end until it is given a place.
    private static let categories = [SavedTemplate.category, "Publishing", "Automation", "Analytics", "Communication", "Productivity", "AI", "Content", "Developer tools", "Monitoring", "Security", "Business", "Marketing", "Design", "Finance", "Media"]

    private var template: AddView {
        let all = shelf.templates(workspace?.id)
        // What the workspace saved stands first: nothing is offered in its place while it is on its way.
        guard ready else { return AddView(ask: "Which app?", waiting: true, templates: all) }
        let named = !typed.isEmpty
        let found = named ? AddFind.templates(all, said) : all.sorted { a, b in
            let (x, y) = (Self.categories.firstIndex(of: a.category) ?? .max, Self.categories.firstIndex(of: b.category) ?? .max)
            if x != y { return x < y }
            if a.category != b.category { return a.category < b.category }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        let items = found.enumerated().map { i, t in
            var item = self.item(t)
            if !named, i == 0 || found[i - 1].category != t.category { item.heading = t.category }
            return item
        }
        // Some of them may have been read, and the workspace's own not. Return still takes what was looked for.
        if let problem, !items.isEmpty {
            let again = again { await self.readAll() }
            return AddView(ask: "Which app?", items: named ? items + [again] : [again] + items, note: .init(text: problem, bad: true), templates: found)
        }
        return listed("Which app?", items, templates: found)
    }

    private func item(_ t: AddTemplate) -> AddItem {
        guard let saved = t.saved else { return AddItem(id: t.key, mark: .template(t.icon), name: t.name, small: AddFind.inShort(t), act: .work { try await self.makeTemplate(t) }) }
        let act: AddItem.Act = saved.asks.isEmpty ? .work { try await self.makeSaved(saved) } : .now { self.asking = saved }
        var item = AddItem(id: t.key, mark: .template(nil), name: t.name, small: saved.about, act: act)
        if keepsTemplates { item.delete = { self.deleting = saved } }
        return item
    }

    private var image: AddView {
        let ask = "An image’s name, such as nginx:1.27"
        func run(_ image: String, _ hint: String? = nil, verb: String? = nil) -> AddItem {
            AddItem(id: "image:\(image)", mark: .image(image), verb: verb, name: image, hint: hint, act: .work { try await self.makeImage(image) })
        }
        // Images that run without a setting: for a first try, and to show what is asked for.
        if typed.isEmpty { return AddView(ask: ask, items: [run("nginx", "Web server"), run("rabbitmq", "Message queue"), run("memcached", "Cache"), run("adminer", "Database browser")]) }
        if case .compose(let content, let url, let image?) = AddUnderstand.read(said).first { return AddView(ask: ask, items: items(AddComposeFile(content: content, url: url, projectId: project?.id), runs: image)) }
        guard let image = AddUnderstand.readImage(said) else { return AddView(ask: ask, note: .init(text: "This is no name of an image")) }
        return AddView(ask: ask, items: [run(image, verb: "Run")])
    }

    // MARK: Functions and schedules

    private static let typescript = ["bun", "node", "deno"]

    private func language(schedule: Bool) -> AddView {
        let sought = typed.lowercased()
        let fitting = (shelf.runtimes.data ?? []).filter { sought.isEmpty || "\($0.name) \(Self.typescript.contains($0.key) ? "typescript javascript" : "")".lowercased().contains(sought) }
        return listed("Which language?", fitting.map { runtime in
            AddItem(id: runtime.key, name: runtime.name, hint: Self.typescript.contains(runtime.key) ? "TypeScript" : nil,
                    end: runtime.version.map { .text($0.components(separatedBy: "-")[0]) }, act: .now { self.go(schedule ? .when(.function(runtime)) : .starter(runtime)) })
        })
    }

    private func starter(_ runtime: AddRuntime) -> AddView {
        let items = [
            AddItem(id: "http", mark: .icon(.globe), name: "HTTP API", act: .work { try await self.makeFunction(runtime, .http) }),
            AddItem(id: "webhook", mark: .icon(.webhook), name: "Webhook Receiver", act: .work { try await self.makeFunction(runtime, .webhook) }),
            AddItem(id: "cron", mark: .icon(.clock), name: "Cron Job…", act: .now { self.go(.when(.function(runtime))) }),
            AddItem(id: "repo", mark: .icon(.gitBranch), name: "From a Repository…", act: .now { self.go(.git(.function(runtime))) }),
        ]
        return AddView(ask: "What should it do?", items: items.filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) })
    }

    private var cron: AddView {
        let list = repos.data ?? [], found = AddFind.repos(list, said)
        var items: [AddItem] = []
        if typed.isEmpty {
            items.append(AddItem(id: "function", mark: .choice(.function), name: "A New Function…", act: .now { self.go(.language(schedule: true)) }))
            items.append(AddItem(id: "url", mark: .icon(.globe), name: "A Request to a URL…", act: .now { self.go(.url) }))
        }
        // Any address of two words could be a repository's; one on a known host is.
        let links = self.links(.cron), call = AddRequest.saysItself(said) ? AddRequest.read(said) : nil, known = AddGit.provider(typed) != .git
        if known { items += links }
        if let call { items.append(request(call)) }
        if !known { items += links }
        // One word is a repository before it is an image.
        if let image = AddUnderstand.readImage(said), AddUnderstand.isImage(image) || (found.isEmpty && !repos.pending) {
            items.append(AddItem(id: "image:\(image)", mark: .image(image), name: image, act: .now { self.go(.command(image)) }))
        }
        let there = Set(items.map(\.id))
        items += found.map { item($0, .cron) }.filter { !there.contains($0.id) }
        if typed.isEmpty, !repos.pending, list.isEmpty { items.append(AddItem(id: "git", mark: .choice(.git), name: "A Git Repository…", act: .now { self.go(.git(.cron)) })) }
        return AddView(ask: "What should run? Repository, image or URL", items: items, waiting: repos.pending, call: call != nil)
    }

    private var url: AddView {
        let url = AddRequest.read(said)
        return AddView(ask: "Which URL?", items: url.map { [request($0)] } ?? [],
                       note: url != nil || typed.isEmpty ? nil : .init(text: "Write a whole address: https://api.example.com/jobs"), call: true)
    }

    private func request(_ url: String) -> AddItem {
        AddItem(id: "request", mark: .icon(.globe), verb: "Call", name: url, act: .now { self.go(.when(.request(url: url, method: self.method))) })
    }

    /// An image that does one thing has it as its own command; most need to be told.
    private func command(_ image: String) -> AddView {
        let command = typed
        return AddView(ask: "Which command?", items: [
            AddItem(id: "command", mark: .image(image), verb: command.isEmpty ? nil : "Run", name: command.isEmpty ? "The Image’s Own Command" : command,
                    act: .now { self.go(.when(.image(image, command: command.isEmpty ? nil : command))) }),
        ])
    }

    /// What is said in words is meant by the person's own clock; what is written for cron is UTC, as the
    /// server runs it. A schedule that was said at the very beginning is offered first.
    private func when(_ job: AddJob) -> AddView {
        let read = AddSchedule.read(typed.isEmpty ? trail[0].text : said)
        let schedules = [read].compactMap { $0 } + (typed.isEmpty ? AddSchedule.presets().filter { $0.cron != read?.cron } : [])
        return AddView(ask: "When? For example, weekdays at 8", items: schedules.map { s in
            AddItem(id: s.cron, name: s.name, hint: s.hint(), act: .work { try await self.makeJob(job, s.cron) })
        }, note: schedules.isEmpty ? .init(text: "Say it as “every 10 minutes”, “mondays at 9” or in cron’s own five fields") : nil)
    }

    // MARK: Compose

    private var composeView: AddView {
        let ask = "Paste the file, or its link"
        if typed.isEmpty {
            return AddView(ask: ask, items: [
                AddItem(id: "choose", mark: .icon(.fileUp), name: "Choose a File…", act: .now { self.choosingFile = true }),
                AddItem(id: "write", mark: .icon(.filePen), name: "Write One…", act: .now { self.openCompose() }),
            ])
        }
        for case .compose(let content, let url, let image) in AddUnderstand.read(said) { return AddView(ask: ask, items: items(AddComposeFile(content: content, url: url, projectId: project?.id), runs: image)) }
        return AddView(ask: ask, note: .init(text: "This is no Compose file, and no link to one"))
    }

    /// What a file makes, or the command that `runs` an image, and the way to look it over first.
    private func items(_ file: AddComposeFile, runs image: String?) -> [AddItem] {
        let mark = image.map(AddItem.Mark.image) ?? .choice(.compose)
        let read = compose?.file == file ? compose?.reading : nil
        if let error = read?.error {
            if read?.unanswered != true, let content = file.content {
                return [AddItem(id: "compose", mark: mark, name: "Correct the Compose File…", problem: error, act: .now { self.openCompose(content) })]
            }
            return [AddItem(id: "compose", mark: mark, name: "Try Again", problem: error, act: .now { self.readCompose(again: true) })]
        }
        let plan = read?.data?.plan
        let looks = plan?.needsALook == true
        let what = image ?? plan.map { "\($0.services.count) \($0.services.count == 1 ? "Service" : "Services")" } ?? "a Compose File"
        let whole = AddItem(id: "compose", mark: mark, verb: image == nil ? "Import" : "Run", name: what + (looks ? "…" : ""), hint: image == nil ? plan?.services.map(\.name).joined(separator: ", ") : nil,
                            act: .work { try await self.importCompose(file) })
        guard let content = read?.data?.content ?? file.content, !looks else { return [whole] }
        return [whole, AddItem(id: "look", mark: .icon(.file), name: "Look It Over First…", act: .now { self.openCompose(content) })]
    }

    // MARK: An agent

    private var promptView: AddView {
        var copy = prompt()
        if typed.isEmpty, !copied { copy.name = "Copy a Prompt for Existing Code" }
        return AddView(ask: "What should your agent build?", items: [copy, AddItem(id: "agents", mark: .icon(.arrowRight), name: "Set Up an Agent", act: .now { self.leave(for: .agents) })], agent: true)
    }

    /// The one row that hands the work over; once it was pressed it says what to do with it.
    private func prompt() -> AddItem {
        let wish = said
        return AddItem(id: "prompt", mark: copied ? .done : .icon(.bot), name: copied ? "Copied" : "Copy a Prompt for Your Agent", hint: copied ? "Paste it into your agent" : nil, act: .now { self.copyPrompt(wish) })
    }
}
