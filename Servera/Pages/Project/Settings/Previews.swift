import Foundation

/// GET /projects/{id}/previews: an environment for each open pull request (ADR 0041), on GitHub,
/// GitLab, Gitea and Forgejo (ADR 0045).
struct Previews: Decodable, Sendable {
    /// Which backup a database starts from (ADR 0087).
    struct Seed: Codable, Sendable, Equatable {
        let serviceId: UUID
        let backupId: UUID
    }
    struct Settings: Codable, Sendable, Equatable {
        var enabled: Bool
        var baseEnvironmentId: UUID?
        var limit: Int?
        var sleepMinutes: Int?
        var seeds: [Seed]?
    }
    struct Database: Decodable, Sendable, Identifiable {
        struct Chosen: Decodable, Sendable {
            let backupId: UUID
            let createdAt: Date?
            let sizeBytes: Int64?
            let missing: Bool?
        }
        let id: UUID
        let name: String
        var seed: Chosen?
    }
    struct Started: Decodable, Sendable {
        let serviceName: String
        /// pending, restoring, done or failed.
        let state: String
        let detail: String?
        let backupCreatedAt: Date?
    }
    struct Request: Decodable, Sendable, Identifiable {
        let id: UUID
        let number: Int
        let repo: String?
        let title: String
        let url: String
        let author: String
        let headSha: String
        let headRef: String?
        let baseRef: String?
        let updatedAt: Date?
        /// fork, approval, active, waiting or dismissed.
        let state: String
        let environmentId: UUID?
        let seeds: [Started]?
    }
    struct App: Decodable, Sendable, Identifiable {
        let id: UUID
        let name: String
        let source: String
    }
    struct Reach: Decodable, Sendable {
        let token: Bool
    }
    struct Base: Decodable, Sendable {
        let id: UUID
        let name: String
    }
    var settings: Settings
    let previews: [Request]
    let repos: [String]
    let apps: [App]
    let github: Reach
    let unread: [String]?
    let base: Base?
    let databases: [Database]?
}

/// GET /github: whether a GitHub App is set up, and where it is installed.
struct GitHubReach: Decodable, Sendable {
    struct Installation: Decodable, Sendable { let account: String }
    let configured: Bool
    let staticToken: Bool?
    let installUrl: String?
    let installations: [Installation]?
}

/// A repository as people write it, and where it is read.
enum Repository {
    static func onGitHub(_ repo: String) -> Bool { !repo.contains("://") }

    /// "acme/shop", also for one with a whole address.
    static func label(_ repo: String) -> String {
        guard !onGitHub(repo), let url = URL(string: repo) else { return repo }
        return url.path().split(separator: "/").joined(separator: "/").replacing(/\.git$/, with: "")
    }

    /// Where a pull request is read, as far as its address tells.
    static func view(_ repo: String) -> String {
        if onGitHub(repo) { return "View on GitHub" }
        let host = URL(string: repo)?.host()?.lowercased() ?? ""
        let known = [("gitlab", "GitLab"), ("forgejo", "Forgejo"), ("codeberg", "Forgejo"), ("gitea", "Gitea")].first { host.contains($0.0) }
        return known.map { "View on \($0.1)" } ?? "View Request"
    }
}

/// What previews cannot do without, the first thing first.
enum PreviewsNeed {
    /// Nothing reads the pull requests: of these repositories, or of any.
    case source([String])
    /// No service of the base environment is built from a repository; these could be.
    case repository([Previews.App])

    var line: String {
        switch self {
        case .repository: "No service is built from a repository"
        case .source(let repos): "Servera cannot read \(repos.isEmpty ? "your repositories" : [String].listed(repos.map(Repository.label))) yet"
        }
    }
}

extension [String] {
    /// "a", "a and b", "a, b and c".
    static func listed(_ names: [String]) -> String {
        names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}

extension Previews {
    /// Whether there is an account that reads repositories.
    private func connected(_ reach: GitHubReach?) -> Bool { reach?.configured == true || reach?.staticToken == true || github.token }

    /// Whether GitHub is told of the project's builds.
    func tellsGitHub(_ reach: GitHubReach?) -> Bool { connected(reach) && repos.contains(where: Repository.onGitHub) }

    func need(_ reach: GitHubReach?) -> PreviewsNeed? {
        let unread = unread ?? []
        if !connected(reach) || (!repos.isEmpty && unread.count >= repos.count) { return .source(unread) }
        return repos.isEmpty ? .repository(apps.filter { $0.source != "repo" }) : nil
    }

    /// The accounts of the project's repositories that Servera's GitHub App is not installed on: their
    /// pull requests are looked at every five minutes, and private ones cannot be built.
    func withoutApp(_ reach: GitHubReach?) -> [String] {
        guard let reach, reach.configured else { return [] }
        let installed = Set((reach.installations ?? []).map { $0.account.lowercased() })
        var seen = Set<String>()
        return repos.filter(Repository.onGitHub).compactMap { $0.split(separator: "/").first.map(String.init) }
            .filter { !installed.contains($0.lowercased()) && seen.insert($0).inserted }
    }

    /// How often Servera looks by itself.
    var minutes: Int { repos.contains(where: Repository.onGitHub) && !github.token ? 5 : 1 }

    /// Those that wait for a person first, then what runs, then what does not; the newest first in each.
    var inOrder: [Request] {
        let place = ["fork": 0, "approval": 0, "active": 1, "waiting": 2, "dismissed": 3]
        return previews.sorted { a, b in
            let one = place[a.state] ?? 4, other = place[b.state] ?? 4
            return one != other ? one < other : a.number != b.number ? a.number > b.number : (a.repo ?? "") < (b.repo ?? "")
        }
    }
}

extension Previews.Request {
    /// What it says beside its name; nothing when it is simply there.
    var word: String? {
        switch state {
        case "waiting": "Waiting for a slot"
        case "dismissed": "Preview deleted"
        default: (seeds ?? []).contains { ["pending", "restoring"].contains($0.state) } ? "Restoring data…" : nil
        }
    }

    private var fork: String { author.isEmpty ? "a fork" : "\(author)'s fork" }

    /// Why it waits for somebody's word (ADR 0059).
    var asks: String? { state == "fork" ? "From \(fork)" : state == "approval" ? "New commit from \(fork)" : nil }

    var question: String { state == "approval" ? "Run the New Commit of #\(number)?" : "Run #\(number) From \(author.isEmpty ? "a" : "\(author)'s") Fork?" }

    /// The databases that did not start from the backup chosen for them, and why.
    var problem: String? {
        let failed = (seeds ?? []).filter { $0.state == "failed" }
        guard !failed.isEmpty else { return nil }
        let why = failed.lazy.compactMap(\.detail).first { !$0.isEmpty }
        return "\([String].listed(failed.map(\.serviceName))) started without \(failed.count > 1 ? "their backups" : "its backup").\(why.map { " \(setPlainError($0))" } ?? "")"
    }

    /// What one looks up about it: its branches, whose it is and when it last changed, and the data it
    /// started with.
    var facts: [String] {
        let branches = headRef.flatMap { head in baseRef.map { "\(head) → \($0)" } }
        let last = [author.isEmpty ? nil : author, updatedAt.map { Format.ago($0) }].compactMap(\.self).joined(separator: " · ")
        return [branches, last.isEmpty ? nil : last].compactMap(\.self) + (seeds ?? []).compactMap { s in s.state == "done" ? s.backupCreatedAt.map { "Data in \(s.serviceName): \(Format.dayTime($0))" } : nil }
    }
}

/// The previews of a project as its settings show them. Pull requests come and go by themselves, so
/// they are read again every fifteen seconds.
@MainActor
@Observable
final class PreviewsModel {
    private(set) var previews: Previews?
    private(set) var reach: GitHubReach?
    /// Both were asked for: until then nothing is said to be missing.
    private(set) var known = false
    private(set) var failure: String?
    /// What was just chosen, while the installation is making it so.
    private(set) var turning: Bool?
    private(set) var checking = false
    private(set) var checked = false

    func run(_ project: ProjectModel) async {
        while !Task.isCancelled {
            await load(project)
            try? await Task.sleep(for: .seconds(15))
        }
    }

    func load(_ project: ProjectModel) async {
        // Kept out of view when it cannot be read: the token of the previews' own answer says enough.
        async let github: GitHubReach? = try? project.client.get("/github")
        do {
            let read: Previews = try await project.client.get(path(project))
            let reach = await github
            guard turning == nil else { return }
            if let reach { self.reach = reach }
            previews = read
            known = true
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch { if previews == nil { failure = error.localizedDescription } }
    }

    func turn(_ on: Bool, _ project: ProjectModel) async throws {
        guard var settings = previews?.settings else { return }
        settings.enabled = on
        turning = on
        defer { turning = nil }
        try await set(settings, project)
    }

    func set(_ settings: Previews.Settings, _ project: ProjectModel) async throws {
        previews = try await project.client.call("PUT", path(project), body: settings)
        await project.load()
    }

    func check(_ project: ProjectModel) async throws {
        checking = true
        defer { checking = false }
        previews = try await project.client.call("POST", path(project) + "/sync") as Previews
        await project.load()
        checked = true
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            checked = false
        }
    }

    /// Lets a fork's pull request run at the commit that was shown, never "whatever is newest" (ADR 0059).
    func approve(_ request: Previews.Request, _ project: ProjectModel) async throws {
        previews = try await project.client.call("POST", "\(path(project))/\(request.id.uuidString)/approve", body: ["sha": request.headSha])
        await project.load()
    }

    private func path(_ project: ProjectModel) -> String { "/projects/\(project.id.uuidString)/previews" }
}
