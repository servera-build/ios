import Foundation
import Observation

/// What there is to add, read once for an installation and kept: the next time Add opens it is there.
@MainActor
@Observable
final class AddShelf {
    private(set) var databases = AddReading<[AddDatabase]>()
    private(set) var templates = AddReading<[AddTemplate]>()
    private(set) var runtimes = AddReading<[AddRuntime]>()
    private(set) var github = AddReading<AddGitHub>()
    /// By workspace: each has Git accounts of its own.
    private(set) var repos: [UUID?: AddReading<[AddRepo]>] = [:]
    /// The templates each workspace saved.
    private(set) var saved: [UUID: AddReading<[SavedTemplate]>] = [:]
    /// Whether projects can be saved as templates here; nil until that is known.
    private(set) var savesTemplates: Bool?
    /// Changes with everything read, for what is worked out from it.
    private(set) var revision = 0

    @ObservationIgnored private let installation: Installation
    @ObservationIgnored private var reposRead: [UUID?: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var trees: [String: Task<AddTree, Error>] = [:]
    @ObservationIgnored private static var shelves: [UUID: AddShelf] = [:]

    static func of(_ installation: Installation) -> AddShelf {
        if let found = shelves[installation.id], found.installation.server == installation.server { return found }
        let made = AddShelf(installation)
        shelves[installation.id] = made
        return made
    }

    private init(_ installation: Installation) { self.installation = installation }

    private var client: APIClient { installation.client() }

    /// The databases, templates and languages have answered, or said why not.
    func ready(_ workspace: UUID?) -> Bool {
        !databases.pending && !templates.pending && !runtimes.pending && workspace.map { saved[$0]?.pending == false } ?? true
    }
    func problem(_ workspace: UUID?) -> String? { databases.error ?? templates.error ?? runtimes.error ?? workspace.flatMap { saved[$0]?.error } }

    /// What the workspace saved itself comes first.
    func templates(_ workspace: UUID?) -> [AddTemplate] { (workspace.flatMap { saved[$0]?.data } ?? []).map(\.listed) + (templates.data ?? []) }

    func catalogue(_ workspace: UUID?) -> AddCatalogue {
        AddCatalogue(databases: databases.data ?? [], templates: templates(workspace), repos: repos[workspace]?.data ?? [], runtimes: runtimes.data ?? [])
    }

    private func read<T: Decodable & Sendable>(_ path: String, query: [String: String] = [:], into keep: @MainActor (Result<T, Error>) -> Void) async {
        do {
            keep(.success(try await client.get(path, query: query)))
        } catch {
            // A surface that closed takes its questions with it; the next one asks again.
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            keep(.failure(error))
        }
        revision += 1
    }

    /// What was read once stays when reading it again fails.
    private static func kept<T>(_ was: AddReading<T>, _ now: Result<T, Error>) -> AddReading<T> {
        switch now {
        case .success(let data): AddReading(data: data)
        case .failure(let error): was.data == nil ? AddReading(error: error.localizedDescription) : was
        }
    }

    func readAll() async {
        async let a: Void = read("/templates") { self.databases = Self.kept(self.databases, $0) }
        async let b: Void = read("/stacks") { self.templates = Self.kept(self.templates, $0) }
        async let c: Void = read("/functions/runtimes") { self.runtimes = Self.kept(self.runtimes, $0) }
        _ = await (a, b, c)
    }

    func readSaved(_ workspace: UUID?) async {
        guard let workspace else { return }
        await read("/workspaces/\(workspace.uuidString)/templates") { (now: Result<[SavedTemplate], Error>) in
            // An installation from before projects could be saved as templates.
            if case .failure(let error as APIError) = now, error.status == 404 {
                self.savesTemplates = false
                self.saved[workspace] = AddReading(data: [])
                return
            }
            if case .success = now { self.savesTemplates = true }
            self.saved[workspace] = Self.kept(self.saved[workspace] ?? AddReading(), now)
        }
    }

    /// Whether to offer that a project of this workspace is saved as one. When asking failed too: the dialog says what is wrong.
    func offersTemplates(_ workspace: UUID) -> Bool { savesTemplates ?? (saved[workspace]?.error != nil) }

    func delete(_ template: SavedTemplate, from workspace: UUID) async throws {
        // Somebody else may have deleted it a moment ago.
        do { try await client.delete("/workspaces/\(workspace.uuidString)/templates/\(template.id.uuidString)") } catch let error as APIError where error.status == 404 {}
        saved[workspace]?.data?.removeAll { $0.id == template.id }
        revision += 1
    }

    /// The repositories, unless they were read a moment ago.
    func readRepos(_ workspace: UUID?, fresh: Bool = false) async {
        if !fresh, let at = reposRead[workspace], at.duration(to: .now) < .seconds(10), repos[workspace]?.data != nil { return }
        if repos[workspace]?.error != nil { repos[workspace] = AddReading() }
        reposRead[workspace] = .now
        await read("/git/repos", query: workspace.map { ["workspace": $0.uuidString] } ?? [:]) { self.repos[workspace] = Self.kept(self.repos[workspace] ?? AddReading(), $0) }
    }

    func readGitHub() async { await read("/github") { self.github = Self.kept(self.github, $0) } }

    /// What is in a repository; reading it ahead and then for real asks once.
    func tree(_ ref: AddRepoRef, known: AddRepo?, _ workspace: UUID?) -> Task<AddTree, Error> {
        let branch = ref.branch ?? known?.defaultBranch ?? ""
        let key = "\(ref.repo) \(branch) \(workspace?.uuidString ?? "")"
        if let found = trees[key] { return found }
        let client = client
        let task = Task<AddTree, Error> { try await client.get("/git/tree", query: ["repo": ref.repo, "branch": branch, "workspace": workspace?.uuidString ?? ""]) }
        trees[key] = task
        Task { [weak self] in
            if case .success = await task.result { try? await Task.sleep(for: .seconds(60)) }
            self?.trees[key] = nil
        }
        return task
    }
}
