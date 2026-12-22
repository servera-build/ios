import SwiftUI

/// A Compose file on its way in: the text, what was typed and decided for it, and what the server makes
/// of all that. Nothing is created until `run`.
@MainActor
@Observable
final class ComposeImport {
    let client: APIClient
    /// The project the services join; without one the import makes a project.
    let into: UUID?

    private(set) var content = ""
    var typed: [String: String] = [:]
    var choices: [String: ComposeChoice] = [:] { didSet { hurried = true } }
    /// The new project's name, once somebody typed one.
    var name = ""
    /// The import was pressed with values missing.
    var asked = false

    /// The last plan that could be read: it stays while the file is being changed.
    private(set) var preview: ComposePreview?
    private(set) var problem: ComposeRemark?
    private(set) var remarks: [ComposeRemark] = []
    private(set) var reading = false
    /// While its services are made they have their names in the project already: a plan read now would
    /// name them anew.
    private var importing = false
    /// There is a file: until then it is all the page asks for.
    private(set) var begun: Bool

    /// Where the file came from, for the project's name.
    private var origin: String?
    private var answered: ComposeRequest?
    /// What came in whole, and a choice, are read at once; typing is waited for.
    private var hurried = true
    /// Import, once it is pressed.
    let pressed = ImportRun()
    /// The project made for this import: a second try goes into the same one.
    private var made: (id: UUID, environment: UUID, name: String)?

    /// Set aside while its person looks something up in Settings, where the page is left; the next import
    /// goes on with it.
    static var aside: ComposeImport?

    init(client: APIClient, into: UUID?, content: String = "") {
        self.client = client
        self.into = into
        self.content = content
        begun = !content.isBlank
    }

    var isEmpty: Bool { content.isBlank }
    var services: [ComposeService] { preview?.plan.services ?? [] }
    var projectName: String { preview.map { $0.plan.projectName(content: $0.content, from: origin) } ?? "" }
    var missesImage: Bool { services.contains { $0.missingImage != nil } }

    var variables: [ComposePlan.Variable] {
        let known = preview?.plan.variables ?? []
        return known + (problem?.needs ?? []).filter { n in !known.contains { $0.name == n } }.map { ComposePlan.Variable(name: $0) }
    }

    /// A planned service with the person's choice, which shows before the plan that follows it.
    func service(_ name: String) -> ComposeService? {
        guard var service = services.first(where: { $0.name == name }) else { return nil }
        if let choice = choices[name] {
            service.managed = choice.managed ?? service.managed
            service.public = choice.public ?? service.public
        }
        return service
    }

    // MARK: The file

    func type(_ text: String, whole: Bool) {
        if text.isBlank || isEmpty { origin = nil }
        hurried = whole
        content = text
    }

    /// Another file in its place.
    func replace(_ text: String, from: String? = nil) {
        hurried = true
        preview = nil
        problem = nil
        remarks = []
        origin = from
        choices = [:]
        asked = false
        content = text
    }

    /// A file as it was chosen or dropped, or why it is none.
    static func read(_ url: URL) throws -> String {
        struct Refused: LocalizedError { let errorDescription: String? }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        guard ["yml", "yaml"].contains(url.pathExtension.lowercased()) else { throw Refused(errorDescription: "\(name) is not a Compose file: choose a .yml or .yaml file") }
        let data = try Data(contentsOf: url)
        guard data.count <= 256 * 1024 else { throw Refused(errorDescription: "\(name) is larger than 256 KiB") }
        guard let text = String(data: data, encoding: .utf8) else { throw Refused(errorDescription: "\(name) could not be read") }
        return text
    }

    // MARK: Reading

    var request: ComposeRequest { ComposeRequest(content: content, values: ComposeValues.typedOnly(typed), choices: choices, projectId: into) }

    /// Reads the file as it is now, unless that is what was read last. `again` asks anyway: a private
    /// image may have its registry by now.
    func read(again: Bool = false) async {
        let now = request
        if isEmpty { (preview, problem, remarks, answered, reading) = (nil, nil, [], nil, false); begun = false; return }
        if now == answered, !again { return }
        if !hurried { try? await Task.sleep(for: .milliseconds(450)) }
        guard !Task.isCancelled else { return }
        hurried = false
        reading = true
        begun = true
        // A link is replaced by the file it leads to.
        let link = ComposeValues.link(in: content)
        do {
            let answer: ComposePreview = try await client.post("/compose/preview", body: link.map { ComposeRequest(url: $0, projectId: into) } ?? now)
            guard now.content == content, !Task.isCancelled else { return }
            if importing { reading = false; return }
            if link != nil { replace(answer.content, from: link) }
            take(answer, for: request)
        } catch {
            guard now == request, !Task.isCancelled else { return }
            if importing { reading = false; return }
            fail(error, for: now)
        }
        reading = false
    }

    private func take(_ answer: ComposePreview, for request: ComposeRequest) {
        preview = answer
        problem = nil
        remarks = ComposeProblem(content).leftOut(answer.plan)
        answered = request
    }

    private func fail(_ error: Error, for request: ComposeRequest) {
        let away = ImportFailure.isAway(error), gone = ImportFailure.isGone(error)
        problem = away || gone ? ComposeRemark(text: ImportFailure.says(error)) : ComposeProblem(content).read(error.localizedDescription)
        problem?.again = !gone && (away || ComposeValues.link(in: content) != nil || (error as? APIError).map { !(400..<500).contains($0.status) } ?? true)
        remarks = []
        answered = request
    }

    // MARK: Importing

    var unanswered: [ComposePlan.Variable] { ComposeValues.unanswered(variables, typed) }

    /// Makes the project if it is a new one, and the services in it. Nil when the file as it is now cannot
    /// be read or leaves something open: then that is said before anything exists.
    func run(workspace: UUID?) async throws -> HomeCreated? {
        importing = true
        do {
            let made = try await create(workspace: workspace)
            // With a project made the page is left, and what it shows stays as it was until then.
            if made == nil { importing = false }
            return made
        } catch {
            importing = false
            // One made here is made anew by the next try; of a given one, reading the file again says so.
            let gone = ImportFailure.isGone(error)
            if gone { made = nil }
            await read(again: gone && into != nil)
            if gone, into != nil { return nil }
            throw error
        }
    }

    private func create(workspace: UUID?) async throws -> HomeCreated? {
        let now = request
        let fresh: ComposePreview
        if now == answered, problem == nil, let preview { fresh = preview } else {
            do { fresh = try await client.post("/compose/preview", body: now) } catch { fail(error, for: now); return nil }
            take(fresh, for: now)
        }
        guard unanswered.isEmpty else { return nil }
        let wanted = name.isBlank ? projectName : name.trimmingCharacters(in: .whitespaces)
        if into == nil {
            if let project = made {
                if project.name != wanted {
                    try await client.patch("/projects/\(project.id.uuidString)", body: ["name": wanted])
                    made?.name = wanted
                }
            } else {
                struct New: Encodable, Sendable { let name: String; let workspaceId: UUID? }
                let new: HomeCreatedProject = try await client.post("/projects", body: New(name: wanted, workspaceId: workspace))
                made = (new.project.id, new.environment.id, wanted)
            }
        }
        guard let project = into ?? made?.id else { return nil }
        struct Service: Decodable, Sendable {}
        var body = now
        body.projectId = nil
        body.values = ComposeValues.answers(fresh.plan.variables, typed)
        let _: [Service] = try await client.post("/projects/\(project.uuidString)/compose", body: body)
        return HomeCreated(projectID: project, environmentID: made?.environment)
    }

    /// A file to try the page with: an app, its database, and a password both share.
    static let example = """
    services:
      wordpress:
        image: wordpress:6
        ports: ["80:80"]
        environment:
          WORDPRESS_DB_HOST: db
          WORDPRESS_DB_USER: wordpress
          WORDPRESS_DB_PASSWORD: ${DB_PASSWORD}
          WORDPRESS_DB_NAME: wordpress
        volumes:
          - wordpress:/var/www/html
        depends_on: [db]

      db:
        image: mariadb:11.4
        environment:
          MARIADB_DATABASE: wordpress
          MARIADB_USER: wordpress
          MARIADB_PASSWORD: ${DB_PASSWORD}
          MARIADB_RANDOM_ROOT_PASSWORD: "1"
        volumes:
          - db:/var/lib/mysql

    volumes:
      wordpress:
      db:

    """
}
