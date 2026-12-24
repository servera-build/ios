import Foundation

/// What a repository is picked for.
enum AddUse: Hashable, Sendable { case app, cron, function(AddRuntime) }

/// What a schedule is asked for.
enum AddJob: Hashable, Sendable { case repo(AddRepoRef), image(String, command: String?), function(AddRuntime), request(url: String, method: String) }

enum AddGitServer: Hashable, Sendable { case gitlab, gitea }

/// One question, and what was answered before it.
enum AddStep: Hashable, Sendable {
    case start
    case git(AddUse)
    case apps(AddRepoRef, [String], AddUse)
    case folder(AddRepoRef, [String], AddRuntime)
    case unread(AddRepoRef, AddUse)
    case connect
    case server(AddGitServer)
    case token(AddGitServer, address: String)
    case database, template, image
    case language(schedule: Bool)
    case starter(AddRuntime)
    case cron, url
    case command(String)
    case when(AddJob)
    case compose, prompt

    /// It begins with writing: on a phone the keyboard comes with it.
    var isWritten: Bool {
        switch self {
        case .token, .command, .url, .prompt: true
        default: false
        }
    }

    /// It is about repositories, which can change while someone is away on GitHub.
    var isGit: Bool {
        switch self {
        case .git, .cron, .unread, .connect: true
        default: false
        }
    }
}

/// A row: what it is, and what pressing it does.
struct AddItem: Identifiable {
    enum Mark { case icon(Icons), done, choice(AddChoice), provider(AddProvider), database(AddDatabase), template(String?), image(String) }
    enum End { case text(String), code(String), logos(AddChoice) }
    /// What pressing it does: at once here, somewhere else for a while, or a page in the browser.
    enum Act { case now(@MainActor () -> Void), work(@MainActor () async throws -> Void), open(URL) }

    var id: String
    var mark: Mark?
    /// What Return does, said before the name: "Deploy", "Create".
    var verb: String?
    var name: String
    /// Before the name and quieter: whose repository it is.
    var of: String?
    /// After the name and quieter.
    var hint: String?
    /// The hint where nothing stands beside the list.
    var small: String?
    var end: End?
    /// What is wrong with it, on a line of its own.
    var problem: String?
    /// Said above the row, when a new kind begins.
    var heading: String?
    /// It leads out of the app, though it works first.
    var leaves = false
    let act: Act
    /// Reads ahead what pressing it will need.
    var ahead: (@MainActor () -> Void)?
    /// Asks whether it should be deleted, for who may.
    var delete: (@MainActor () -> Void)?
}

/// What a step shows under the field.
struct AddView {
    struct Note { let text: String; var bad = false }

    /// What the field asks for.
    let ask: String
    var items: [AddItem] = []
    /// The answer is on its way: the shapes of rows.
    var waiting = false
    /// Why there is nothing, or what went wrong.
    var note: Note?
    /// What is typed is not shown.
    var secret = false
    /// The templates of the rows: on a wide surface the one in view stands beside the list.
    var templates: [AddTemplate]?
    /// What is typed is a URL to call: how is chosen beside it.
    var call = false
    /// Work for an agent.
    var agent = false
}
