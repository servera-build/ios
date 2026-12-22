import SwiftUI
import UniformTypeIdentifiers

/// A folder on its way online (docs/guides/drop-a-folder.md in the main repository): read, packed,
/// planned by the server, deployed. A window has one, whatever page it is dropped on.
@MainActor
@Observable
final class FolderWork {
    enum Stage {
        /// `done` is how far it is, from 0 to 1.
        case working(says: String, done: Double)
        case planned(PlannedFolder, PackedFolder)
        /// With a packed folder it can be sent again; without, another folder is what helps.
        case failed(String, PackedFolder?)
    }

    private(set) var stage: Stage = .working(says: "Reading it", done: 0)
    private(set) var name = ""
    private(set) var place = FolderPlace()
    /// Its dialog is open.
    var shows = false { didSet { if oldValue, !shows { closed() } } }

    private let model: InstallationModel
    private let route: Route
    private let toasts: Toasts
    /// Counts the folders: what still arrives of an earlier one has nothing to say.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    init(model: InstallationModel, route: Route, toasts: Toasts) { (self.model, self.route, self.toasts) = (model, route, toasts) }

    private var client: APIClient { model.installation.client() }

    // MARK: Reading

    nonisolated static func isArchive(_ url: URL) -> Bool { ending(of: url) != nil }
    private nonisolated static func ending(of url: URL) -> String? {
        let name = url.lastPathComponent.lowercased()
        return [".zip", ".tar.gz", ".tgz"].first(where: name.hasSuffix)
    }
    /// What runs although it is one file.
    nonisolated static func isPage(_ url: URL) -> Bool { ["html", "htm"].contains(url.pathExtension.lowercased()) }
    nonisolated static func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }

    /// Several things that were dropped together are a folder without a name.
    func open(_ urls: [URL], for place: FolderPlace) {
        guard let first = urls.first else { return }
        let access = urls.map(FolderAccess.init), one = urls.count == 1
        let folder = one && Self.isFolder(first), archive = one && !folder ? Self.ending(of: first) : nil, page = one && Self.isPage(first)
        let file = first.lastPathComponent
        name = folder ? file : archive.map { String(file.dropLast($0.count)) } ?? (one && !page ? file : "website")
        self.place = place
        begin("Reading it")
        shows = true
        let now = turn, name = name
        task = Task {
            do {
                if one, !folder, archive == nil, !page { throw FolderProblem("\(file) alone does not run. \(FolderProblem.give) the folder it belongs to, or a .zip of that.") }
                let packed: PackedFolder
                if archive != nil { packed = try PackedFolder.archive(first, name: name, access: access[0]) } else {
                    packed = try await Self.away { try PackedFolder.pack(urls, name: name) { step in Task { @MainActor in self.tell(step, now) } } }
                }
                _ = access
                if packed.bytes > PackedFolder.most {
                    throw FolderProblem("Packed, it is \(Format.bytes(Double(packed.bytes))), and \(Format.bytes(Double(PackedFolder.most))) is the most that can be sent. Name what the app does not need in a .gitignore.")
                }
                await send(packed, now)
            } catch { fail(error, nil, now) }
        }
    }

    /// Off the main thread, and stopped with what waits for it.
    private static func away<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let job = Task.detached(priority: .userInitiated) { try work() }
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }

    private func begin(_ says: String, done: Double = 0) {
        task?.cancel()
        turn += 1
        stage = .working(says: says, done: done)
    }

    private func tell(_ step: PackedFolder.Step, _ then: Int) {
        switch step {
        case .read(let files): say("Reading \(Format.plural(files, "file"))", 0.05, then)
        case .pack(let done, let total): say("Packing \(Format.bytes(Double(total)))", 0.05 + 0.3 * Double(done) / Double(max(1, total)), then)
        }
    }

    /// It only ever goes on: what is told late is not said.
    private func say(_ says: String, _ done: Double, _ then: Int) {
        guard then == turn, case .working(_, let before) = stage, done >= before else { return }
        withAnimation(.surface) { stage = .working(says: says, done: done) }
    }

    private func fail(_ error: Error, _ packed: PackedFolder?, _ then: Int) {
        guard then == turn, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        withAnimation(.panel) { stage = .failed(Self.sentence(error), packed) }
    }

    /// What went wrong, in the dashboard's words (web/src/lib/api.ts) where the server has none of its own.
    nonisolated static func sentence(_ error: Error) -> String {
        let silent = (error as? APIError).map { ($0.message ?? "").isEmpty } ?? false
        if error is URLError || silent && [0, 502, 503, 504].contains((error as? APIError)?.status) { return "Cannot reach Servera. Try again in a moment." }
        if silent || error is DecodingError { return "Servera could not do this. Its log says why: docker logs servera-server" }
        return error.localizedDescription.replacing(/(\p{L})'(?=\p{L})/) { "\($0.1)’" }
    }

    // MARK: Planning

    private func send(_ packed: PackedFolder, _ then: Int) async {
        let size = Format.bytes(Double(packed.bytes))
        say("Sending \(size)", 0.35, then)
        do {
            let planned = try await plan(packed) { sent in self.say(sent < 1 ? "Sending \(size)" : "Working out how it runs", 0.35 + sent * 0.6, then) }
            guard then == turn else { return }
            withAnimation(.panel) { stage = .planned(planned, packed) }
        } catch { fail(error, (error as? APIError)?.status == 422 ? nil : packed, then) }
    }

    private func plan(_ packed: PackedFolder, sent: @escaping @MainActor (Double) -> Void) async throws -> PlannedFolder {
        try await client.plan(packed, for: place) { value in Task { @MainActor in sent(value) } }
    }

    /// Sends the folder again that did not arrive.
    func again() {
        guard case .failed(_, let packed?) = stage else { return }
        begin("Sending \(Format.bytes(Double(packed.bytes)))", done: 0.35)
        let now = turn
        task = Task { await send(packed, now) }
    }

    // MARK: Deploying

    /// Makes it, deploys it and opens it; it fails with what the server says when nothing was made. Who
    /// went on to something else meanwhile is told, and stays there.
    func deploy(_ answers: FolderAnswers) async throws {
        guard case .planned(let planned, let packed) = stage else { return }
        let (now, there, to, name) = (turn, route.place, place, name)
        let waits = { self.shows && self.turn == now && self.route.place == there }
        let made: AppliedFolder
        do {
            do { made = try await client.apply(planned.id, answers, to: to) } catch let error as APIError where error.status == 404 {
                // It lay there for more than an hour, or the server was set up anew: it is sent again.
                made = try await client.apply(client.plan(packed, for: to) { _ in }.id, answers, to: to)
            }
        } catch {
            if waits() { throw error is CancellationError ? error : FolderProblem(Self.sentence(error)) }
            toasts.fail("\(name) was not deployed: \(Self.sentence(error))")
            return
        }
        // The map has the new services before it is shown, so a page of one opens at once.
        let project = model.open(made.project.id)
        if project.environmentID != made.environment.id { project.wanted = made.environment.id }
        async let projects: Void = model.load()
        async let map: Void = project.load()
        _ = await (projects, map)
        let apps = made.services.filter { $0.kind != "database" }, one = apps.count == 1 ? apps[0].id : nil
        let environment = project.opening?.id == made.environment.id ? nil : made.environment.id
        let go = { [route] in
            route.arrive(at: HomeCreated(projectID: made.project.id, environmentID: environment, serviceID: one), on: one == nil ? .overview : .deployments,
                         deployment: one.flatMap { app in made.deployments.first { $0.serviceId == app }?.id })
        }
        if waits() {
            shows = false
            go()
        } else {
            toasts.show("\(to.project == nil ? made.project.name : name) \(made.updated ? "is deploying" : "created")", action: "Open", perform: go)
        }
    }

    /// The packed folder goes once its dialog is out of sight.
    private func closed() {
        task?.cancel()
        let then = turn
        Task {
            try? await Task.sleep(for: .seconds(1))
            if then == turn, !shows { begin("Reading it") }
        }
    }
}

/// A folder that is to be put online, and where. Without a place, where the window is.
struct FolderAsk: Equatable {
    let id = UUID()
    var urls: [URL]
    var place: FolderPlace?
}

extension UTType {
    /// What the system's file chooser offers for a folder.
    static let folders: [UTType] = [.folder, .zip, .gzip] + ["tgz", "tar.gz"].compactMap { UTType(filenameExtension: $0) }
}

/// Takes what is dropped or chosen anywhere in the window, and shows what it becomes.
struct FolderHost: ViewModifier {
    @Environment(Route.self) private var route
    @Environment(InstallationModel.self) private var model
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @State private var work: FolderWork?
    #if os(macOS)
    /// For an installation that does not plan folders.
    @State private var older: FolderAsk?
    #endif

    func body(content: Content) -> some View {
        content
            .onChange(of: route.folder, initial: true) {
                guard let ask = route.folder else { return }
                route.folder = nil
                Task { await take(ask) }
            }
            .dialog(isPresented: Binding { work?.shows == true } set: { work?.shows = $0 }) { if let work { FolderDialog(work: work) } }
            #if os(macOS)
            .modifier(MacOlderDrop(ask: $older))
            #endif
    }

    private func take(_ ask: FolderAsk) async {
        let place = ask.place ?? here
        if model.plansFolders == nil { await model.askFolders() }
        #if os(macOS)
        if model.plansFolders == false { older = FolderAsk(urls: ask.urls, place: place); return }
        #endif
        route.adding = nil
        let work = work ?? FolderWork(model: model, route: route, toasts: toasts)
        self.work = work
        work.open(ask.urls, for: place)
    }

    private var here: FolderPlace {
        guard route.place.page == nil, let id = route.place.project, let environment = model.open(id).environmentID else { return FolderPlace(workspace: session.workspace?.id) }
        return FolderPlace(project: id, environment: environment)
    }
}
