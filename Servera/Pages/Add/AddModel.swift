import SwiftUI

/// Add: one field that takes anything, and under it the few ways to start. Each choice asks one more
/// question in the same place, until there is enough to make the thing, deploy it and open it.
@MainActor
@Observable
final class AddModel {
    /// A step, what was typed in it, and the row it was left by.
    struct Frame {
        let step: AddStep
        var text = ""
        /// A Compose file that was pasted or chosen: a field of one line cannot hold it.
        var file: String?
        var left: String?
        /// Which way it came into view: steps on the same question are told apart by it.
        let id = UUID()
    }

    enum Way { case closer, farther }

    /// The project it adds to; none at home, where each choice starts a project.
    let project: ProjectModel?
    let shelf: AddShelf
    let installation: Installation
    /// Which it goes by without: a project opened while it still asks who the person is.
    @ObservationIgnored let session: Session
    @ObservationIgnored let model: InstallationModel
    @ObservationIgnored let route: Route
    @ObservationIgnored let toasts: Toasts
    /// What it stands in closes, once something was made.
    @ObservationIgnored var done: () -> Void
    @ObservationIgnored var openURL: (URL) -> Void = { _ in }

    private(set) var trail = [Frame(step: .start)]
    private(set) var way: Way?
    private(set) var picked: String?
    private(set) var busy: String?
    private(set) var failed: (id: String, text: String)?
    private(set) var copied = false
    /// The first moments, when what is typed waits for the repositories instead of changing under the finger.
    private(set) var patient = true
    private(set) var compose: (file: AddComposeFile, reading: AddReading<AddComposePreview>)?
    /// How the URL in the field is called. Most are only requested, and nobody is asked.
    var method = "GET"
    /// Asks for a file.
    var choosingFile = false
    var choosingFolder = false
    /// Asks what an empty project is called. Once it is closed nobody waits any more for one that is being made.
    var naming = false { didSet { if oldValue, !naming { turn() } } }
    /// The saved template whose missing values are asked for, and the one that would be deleted.
    var asking: SavedTemplate? { didSet { if oldValue != nil, asking == nil { turn() } } }
    var deleting: SavedTemplate?
    /// Counts the times the field should take the keyboard, and the times the list should show the row in view.
    var focuses = 0
    private(set) var follows = 0

    /// Changes with every step and letter: what was asked before has nothing to say any more.
    @ObservationIgnored private var moment = 0
    /// Return came before the answer did.
    @ObservationIgnored private var early = false
    /// Someone is away on GitHub.
    @ObservationIgnored private var away = false
    @ObservationIgnored private var composing: Task<Void, Never>?
    @ObservationIgnored private var kept: (key: String, found: [AddFound])?

    init(project: ProjectModel?, session: Session, model: InstallationModel, route: Route, toasts: Toasts, done: @escaping () -> Void) {
        self.project = project
        self.session = session
        self.model = model
        self.route = route
        self.toasts = toasts
        self.done = done
        installation = model.installation
        shelf = .of(model.installation)
    }

    // MARK: What it knows

    var client: APIClient { installation.client() }
    var home: Bool { project == nil }
    var admin: Bool { session.isAdmin }
    var workspace: Session.Workspace? {
        guard let project else { return session.workspace }
        let id = model.project(project.id)?.workspaceId
        return session.workspaces.first { $0.id == id } ?? session.workspace
    }
    var frame: Frame { trail[trail.count - 1] }
    var said: String { frame.file ?? frame.text }
    var repos: AddReading<[AddRepo]> { shelf.repos[workspace?.id] ?? AddReading() }
    /// Everything that can be named has answered, or said why not.
    var ready: Bool {
        // What the workspace saved comes first in the list, so whose it is has to be known.
        if workspace == nil, session.user == nil, patient { return false }
        return shelf.ready(workspace?.id)
    }
    var problem: String? { shelf.problem(workspace?.id) }
    /// Whether the person may delete what the workspace saved.
    var keepsTemplates: Bool { ["owner", "admin"].contains(workspace?.role) }
    var isFirst: Bool { trail.count == 1 }
    /// Nothing is in the field.
    var isEmpty: Bool { frame.text.isEmpty && frame.file == nil }

    /// What a text may mean, worked out once for each text and each thing read.
    func find(_ text: String) -> [AddFound] {
        let key = "\(shelf.revision) \(workspace?.id.uuidString ?? "") \(text)"
        if let kept, kept.key == key { return kept.found }
        let found = AddFind.find(text, in: shelf.catalogue(workspace?.id), home: home)
        kept = (key, found)
        return found
    }

    /// Reads what there is to add, and gives up waiting for the repositories before anything is offered.
    func run() async {
        async let all: Void = readAll()
        async let repos: Void = shelf.readRepos(workspace?.id)
        async let github: Void = admin ? shelf.readGitHub() : ()
        async let patience: Void = losePatience()
        _ = await (all, repos, github, patience)
    }

    func readAll() async {
        async let all: Void = shelf.readAll()
        async let saved: Void = shelf.readSaved(workspace?.id)
        _ = await (all, saved)
    }

    private func losePatience() async {
        try? await Task.sleep(for: .seconds(2.5))
        patient = false
    }

    // MARK: Steps

    /// Opens on one of the choices, as if it had been chosen.
    func begin(_ choice: String?) {
        let step: AddStep? = switch choice.flatMap(AddChoice.init) {
        case .git: .git(.app)
        case .database: .database
        case .template: .template
        case .image: .image
        case .function: .language(schedule: false)
        case .cron: .cron
        case .compose: .compose
        case .prompt: .prompt
        default: nil
        }
        if let step { trail.append(Frame(step: step)) }
    }

    private func turn() {
        moment += 1
        early = false
        failed = nil
        busy = nil
        follows += 1
    }

    /// Takes note of where one is, and tells later whether one is still there.
    func still() -> () -> Bool {
        let then = moment
        return { [weak self] in self?.moment == then }
    }

    func go(_ step: AddStep) {
        let left = current(view)?.id
        turn()
        way = .closer
        picked = nil
        trail[trail.count - 1].left = left
        withAnimation(.surface) { trail.append(Frame(step: step)) }
        // A repository made a moment ago is in the list without a button to read it again.
        if step.isGit { Task { await shelf.readRepos(workspace?.id) } }
        if !Self.touches || step.isWritten { focuses += 1 }
    }

    /// One step back, then what was typed; false when there is nothing left to go back from.
    @discardableResult
    func back() -> Bool {
        if trail.count > 1 {
            turn()
            way = .farther
            withAnimation(.surface) { _ = trail.removeLast() }
            picked = frame.left
        } else if !isEmpty {
            turn()
            picked = nil
            trail = [Frame(step: .start)]
        } else { return false }
        if !Self.touches { focuses += 1 }
        return true
    }

    /// Goes back to the repositories, once an account was connected.
    private func settle() {
        turn()
        way = .farther
        picked = nil
        let git = trail.firstIndex { if case .git = $0.step { true } else { false } }
        withAnimation(.surface) {
            trail = git.map { Array(trail[..<$0]) + [Frame(step: trail[$0].step)] } ?? [Frame(step: .start), Frame(step: .git(.app))]
        }
    }

    func write(_ text: String, file: String? = nil) {
        guard text != frame.text || file != frame.file else { return }
        turn()
        picked = nil
        trail[trail.count - 1].text = text
        trail[trail.count - 1].file = file
        readCompose()
    }

    /// Several lines: a Compose file is kept as it is, of anything else a command or all of it becomes one line.
    func paste(_ text: String, into before: String, _ after: String) {
        if case .compose(_, _, nil) = AddUnderstand.read(text).first { return write("", file: text) }
        write(before + (AddRun.line(in: text) ?? text.split(whereSeparator: \.isNewline).map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " ")) + after)
    }

    // MARK: The row in view

    /// The row Return chooses: the one pointed at, or the first.
    func current(_ view: AddView) -> AddItem? { view.items.first { $0.id == picked } ?? view.items.first }

    func point(at id: String) { if picked != id { picked = id } }

    enum Move { case up, down, first, last, pageUp, pageDown }

    func move(_ move: Move) {
        let items = view.items
        guard !items.isEmpty else { return }
        let at = items.firstIndex { $0.id == picked } ?? 0
        let to = switch move {
        case .down: (at + 1) % items.count
        case .up: (at - 1 + items.count) % items.count
        case .first: 0
        case .last: items.count - 1
        case .pageDown: min(items.count - 1, at + 9)
        case .pageUp: max(0, at - 9)
        }
        picked = items[to].id
        follows += 1
    }

    /// Return: the row in view, or the first one once it is there.
    func enter() {
        guard busy == nil else { return }
        let view = view
        if let item = current(view) { choose(item) } else { early = view.waiting }
    }

    /// The answer came after Return did.
    func answerEarly() {
        guard early, let item = view.items.first else { return }
        early = false
        choose(item)
    }

    func choose(_ item: AddItem) {
        guard busy == nil else { return }
        failed = nil
        picked = item.id
        switch item.act {
        case .now(let act): act()
        case .open(let url): openURL(url)
        case .work(let work):
            busy = item.id
            let here = still()
            Task {
                do { try await work() } catch {
                    if here(), !(error is CancellationError) { failed = (item.id, error.localizedDescription) }
                }
                if here() { busy = nil }
            }
        }
    }

    // MARK: What rows do

    /// What is done with a repository once it is known which app of it is meant.
    func begin(_ code: AddRepoRef, _ use: AddUse) async throws {
        switch use {
        case .app: try await makeRepo(code)
        case .cron: go(.when(.repo(code)))
        case .function(let runtime): try await makeFunction(runtime, of: code)
        }
    }

    /// Finds out whether a repository can be read and what is in it, and goes on from there.
    func pick(_ ref: AddRepoRef, known: AddRepo?, _ use: AddUse) async throws {
        // Which folder was meant is said by an address that names one.
        if ref.rootDir != nil { return try await begin(ref, use) }
        let here = still()
        let tree: AddTree
        do { tree = try await shelf.tree(ref, known: known, workspace?.id).value } catch let error as APIError where error.status == 404 {
            if here() { go(.unread(ref, use)) }
            return
        }
        guard here() else { return }
        var code = ref
        if case .function(let runtime) = use {
            let folders = (tree.folders ?? []).filter { $0.path.isEmpty || Self.has(runtime, $0.extensions ?? []) }.map(\.path)
            if folders.count > 1 { return go(.folder(ref, folders, runtime)) }
            return try await begin(code, use)
        }
        let apps = tree.apps ?? []
        if apps.count > 1 { return go(.apps(ref, apps, use)) }
        code.rootDir = apps.first.flatMap { $0.isEmpty ? nil : $0 }
        try await begin(code, use)
    }

    func peek(_ ref: AddRepoRef, known: AddRepo?) { if ref.rootDir == nil { _ = shelf.tree(ref, known: known, workspace?.id) } }

    /// Where the files of a function in each language end.
    private static func has(_ runtime: AddRuntime, _ extensions: [String]) -> Bool {
        let ends = ["bun": ["ts", "js", "tsx"], "node": ["ts", "js"], "deno": ["ts", "js", "tsx"], "python": ["py"], "go": ["go"], "php": ["php"]][runtime.key] ?? []
        return extensions.contains(where: ends.contains)
    }

    func copyPrompt(_ wish: String) {
        Clipboard.copy(AddPrompt.text(wish, origin: homeOrigin(installation), project: project?.project?.name))
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(4))
            copied = false
        }
    }

    func leave(for pane: SettingsPane) {
        done()
        route.open(settings: pane)
    }

    func railway() {
        done()
        route.show(.importRailway)
    }

    // MARK: GitHub and the other servers

    /// Where GitHub is asked for its repositories: in the browser, and back here by itself.
    func installGitHub() async throws {
        struct Link: Decodable, Sendable { let url: String }
        let link: Link = try await client.call("POST", "/github/install", body: ["returnTo": "new"].merging(workspace.map { ["workspace": $0.id.uuidString] } ?? [:]) { $1 })
        guard let url = URL(string: link.url) else { return }
        away = true
        openURL(url)
    }

    /// GitHub makes the app from a form only a browser can send: the dashboard has it.
    func connectGitHub() {
        guard let url = URL(string: homeOrigin(installation) + "/settings/sources") else { return }
        away = true
        openURL(url)
    }

    /// Back in the app: what was connected in the meantime is in the list.
    func returned() async {
        guard frame.step.isGit || away else { return }
        let before = repos.data?.count ?? 0
        async let github: Void = admin ? shelf.readGitHub() : ()
        async let repos: Void = shelf.readRepos(workspace?.id, fresh: true)
        _ = await (github, repos)
        if away, (self.repos.data?.count ?? 0) > before {
            away = false
            if frame.step == .connect { settle() }
        }
    }

    func connect(_ kind: AddGitServer, address: String, token: String) async throws {
        struct Body: Encodable, Sendable { let kind: String; let baseUrl: String; let token: String; let workspaces: [UUID] }
        try await client.send("POST", "/git/connections", body: Body(kind: kind == .gitlab ? "gitlab" : "gitea", baseUrl: address, token: token, workspaces: workspace.map { [$0.id] } ?? []))
        await shelf.readRepos(workspace?.id, fresh: true)
        settle()
    }

    func readRepos() async { await shelf.readRepos(workspace?.id, fresh: true) }

    // MARK: Compose

    /// The Compose file that was typed, pasted or chosen, as the server reads it.
    func readCompose(again: Bool = false) {
        guard [.start, .image, .compose].contains(frame.step), case .compose(let content, let url, let image) = AddUnderstand.read(said).first else { return }
        let file = AddComposeFile(content: content, url: url, projectId: project?.id)
        if !again, compose?.file == file { return }
        composing?.cancel()
        compose = (file, AddReading())
        composing = Task {
            // An address and a command are typed letter by letter.
            if url != nil || image != nil { try? await Task.sleep(for: .milliseconds(250)) }
            if Task.isCancelled { return }
            let reading: AddReading<AddComposePreview>
            do { reading = AddReading(data: try await client.call("POST", "/compose/preview", body: file)) } catch {
                reading = AddReading(error: error.localizedDescription, unanswered: (error as? APIError).map { $0.status == 0 || $0.status >= 500 } ?? true)
            }
            if compose?.file == file { compose = (file, reading) }
        }
    }

    func importCompose(_ file: AddComposeFile) async throws {
        if compose?.file != file || compose?.reading.data == nil { readCompose(again: compose?.reading.error != nil) }
        await composing?.value
        guard let read = compose?.reading, let preview = read.data else { throw APIError(status: 0, message: compose?.reading.error) }
        if preview.plan.needsALook { return openCompose(preview.content) }
        let app = preview.plan.services.first { $0.managed != true && $0.database == nil } ?? preview.plan.services.first
        try await makeCompose(app?.name ?? "compose", preview.content)
    }

    /// The Compose file on a page of its own, where every setting can be changed first.
    func openCompose(_ content: String? = nil) {
        done()
        route.compose = content
        route.show(.importCompose(project: project?.id))
    }

    /// The dialog of a folder stands over the page, not in here.
    func chose(folder url: URL) {
        let ask = FolderAsk(urls: [url], place: project.map { FolderPlace(project: $0.id, environment: $0.environmentID) } ?? FolderPlace(workspace: workspace?.id))
        done()
        route.folder = ask
    }

    func chose(file url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= 256 * 1024, let text = String(data: data, encoding: .utf8) else {
            return toasts.fail("The file could not be read, or is larger than 256 KiB")
        }
        write("", file: text)
    }

    /// Fingers, not keys: the keyboard comes only when the field is touched.
    #if os(iOS)
    static let touches = true
    #else
    static let touches = false
    #endif
}
