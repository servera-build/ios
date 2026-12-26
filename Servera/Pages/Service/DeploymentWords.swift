import Foundation

// What a deployment says about itself: what was deployed and by whom, how far it is, why it failed and
// where that is mended. The list and the page say it with these words, the dashboard with the same
// (web/src/features/service/deployment.ts).

/// The parts of a text a pattern catches, as JavaScript's `exec` gives them; nil where it does not match.
private func parts(_ pattern: String, of text: String, ignoresCase: Bool = false) -> [String?]? {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: ignoresCase ? .caseInsensitive : []),
          let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    else { return nil }
    return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
}

private func has(_ pattern: String, _ text: String, ignoresCase: Bool = false) -> Bool { parts(pattern, of: text, ignoresCase: ignoresCase) != nil }

private func upper(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

/// The server's own words as a sentence.
private func sentence(_ text: String?) -> String? {
    let text = upper((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    guard let last = text.last else { return nil }
    return ".!?…".contains(last) ? text : text + "."
}

func listed(_ names: [String]) -> String {
    names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
}

// MARK: - What and who

extension Deployment {
    /// An image as people name it: "postgres:16", "acme/api:2.14.0", without the registry and the digest.
    static func imageName(_ reference: String) -> String {
        let halves = reference.split(separator: "@", maxSplits: 1).map(String.init)
        var path = (halves.first ?? reference).split(separator: "/").map(String.init)
        if path.count > 1, has(#"[.:]|^localhost$"#, path[0]) { path.removeFirst() }
        let short = path.joined(separator: "/")
        guard halves.count > 1, !has(#":[^/]*$"#, short) else { return short }
        return "\(short)@\(halves[1].replacing("sha256:", with: "").prefix(12))"
    }

    /// Where an image comes from: "ghcr.io", or Docker Hub when it names no registry.
    static func registry(_ reference: String) -> String {
        guard let host = parts(#"^([^/]*[.:][^/]*|localhost)/"#, of: reference)?[1], !["docker.io", "index.docker.io"].contains(host) else { return "Docker Hub" }
        return host
    }

    private var commit: String? { source?.commit.flatMap { $0.isEmpty ? nil : $0 } }
    private func set(_ path: String) -> String? { config?[path].string.flatMap { $0.isEmpty ? nil : $0 } }
    var sourceType: String { config?["source.type"].string ?? (commit != nil ? "repo" : "") }

    /// The image it runs, in full, when it was not built.
    var pulled: String? {
        guard commit == nil, sourceType == "image" || sourceType.isEmpty else { return nil }
        return [source?.image, set("source.image"), image].compactMap { $0 }.first { !$0.isEmpty }
    }

    /// What a deployment of the same code changed: "Port 9999", "GREETING added, Replicas 3", "Port 9999 and 3 more".
    private static func words(_ changes: DeploymentChanges) -> String {
        let all = changes.settings.map { setting in
            let name = ChangeWords.label(setting.path)
            guard let value = ChangeWords.value(setting.path, setting.to)?.inOneLine else {
                // "Replicas 1", where what it falls back to is a figure.
                let unset = ChangeWords.unset(setting.path)
                return unset.first?.isNumber == true ? "\(name) \(unset)" : "\(name) removed"
            }
            // A longer one is not read in a title.
            if value.count > 32 { return "\(name) changed" }
            if case .number = setting.to { return "\(name) \(value)" }
            return "\(name): \(value)"
        } + (changes.variables ?? []).map { "\($0.key) \($0.change == "removed" ? "deleted" : $0.change)" }
        return all.count > 2 ? "\(all[0]) and \(all.count - 1) more" : all.joined(separator: ", ")
    }

    /// What tells it from the one before it: the note of the changes it brought, else its commit or its
    /// image where that is another one, else what else it changed. One that changed nothing, or of which
    /// nobody knows, is told by how it came about. One that puts an older one back is called after that
    /// one, which is looked for among `known`, or after its time when it was sent without words of its own.
    /// `person` is who asked for it, where that is somebody else.
    func title(_ person: String?, among known: [Deployment] = []) -> String {
        guard source?.putBack != nil else { return ownTitle(person) }
        let of = putBack(among: known)
        // "Put back: server.js changed" would say the opposite of what it did.
        if let of, of.namedByServera { return "Put back: \(Format.dayTime(of.createdAt))" }
        return "Put back: \((of ?? self).ownTitle(nil))"
    }

    /// Files sent without a word are called after what they changed: "server.js changed", "3 files changed", "Uploaded".
    private var namedByServera: Bool {
        guard let source, source.upload?.isEmpty == false else { return false }
        return has(#"^Uploaded\b|^\d+ files changed$|^(\S+|.+\.\w+) (changed|added|deleted)$"#, source.message ?? "")
    }

    private func ownTitle(_ person: String?) -> String {
        if let changeMessage, !changeMessage.isEmpty { return changeMessage }
        if let changes, !changes.code, trigger != "push", !changes.settings.contains(where: { $0.path == "source.image" }) {
            let words = Self.words(changes)
            return words.isEmpty ? act(person) : words
        }
        // Every version of a function was called "Function code" once.
        if let subject = source?.message?.split(separator: "\n").first.map({ $0.trimmingCharacters(in: .whitespaces) }), !subject.isEmpty, subject != "Function code" { return subject }
        if let commit { return "Commit \(commit.prefix(7))" }
        if let pulled { return Self.imageName(pulled) }
        return sourceType == "code" && changes?.code == true ? "Code changed" : act(person)
    }

    /// The deployment this one puts back, however often it was put back already, as far as it is known.
    private func putBack(among known: [Deployment]) -> Deployment? {
        var of: Deployment?, next = source?.putBack, seen: Set<UUID> = [id]
        while let id = next, seen.insert(id).inserted, let found = known.first(where: { $0.id == id }) { of = found; next = found.source?.putBack }
        return of
    }

    /// What tells one that brought nothing new: "Redeploy by Ada Lovelace". It is the same from the start to the end.
    private func act(_ person: String?) -> String {
        guard let act = ["redeploy": "Redeploy", "manual": "Deployment", "cli": "Deployment"][trigger ?? ""] else { return who(person) }
        return person.map { "\(act) by \($0)" } ?? act
    }

    /// These say more without a person than their verb alone does.
    private var ofItself: Bool { ["config", "move", "move-rollback", "image-update"].contains(trigger ?? "") }

    /// Who it was, where that says more than its title and its time: somebody else, or Servera itself.
    func byWhom(_ person: String?) -> String? {
        let who = who(person)
        return who.contains(" by ") || ofItself ? who : nil
    }

    /// "Pushed by Ada Lovelace", or what started it when nobody did. `person` is who asked for it, where
    /// that is somebody else.
    func who(_ person: String?) -> String {
        let verbs = ["manual": "Deployed", "cli": "Deployed", "push": "Pushed", "create": "Created", "import": "Imported", "redeploy": "Redeployed",
                     "rollback": "Put back", "undelete": "Put back", "config": "Changed", "move": "Moved", "move-rollback": "Moved back", "image-update": "Updated"]
        let trigger = trigger ?? "", verb = verbs[trigger]
        if let verb, let name = trigger == "push" ? source?.authorName : person, !name.isEmpty { return "\(verb) by \(name)" }
        return ofItself ? upper(triggerName(trigger)) : verb ?? upper(triggerName(trigger))
    }

    // MARK: Where it came from

    private var repo: String? { [source?.repo, set("source.repo")].compactMap { $0 }.first { !$0.isEmpty } }
    var branch: String? { [source?.branch, set("source.branch")].compactMap { $0 }.first { !$0.isEmpty } }

    /// "acme/storefront" where the repository is GitHub's.
    private var github: String? {
        guard let repo, has(#"github\.com|^[\w.-]+/[\w.-]+$"#, repo) else { return nil }
        return repo.replacing("https://github.com/", with: "").replacing(#/\.git$/#, with: "")
    }

    /// Which kind of server the repository is on, where its address says so.
    private var provider: String? {
        if github != nil { return "github" }
        guard let host = repo.flatMap({ URL(string: $0)?.host()?.lowercased() }) else { return nil }
        if host == "codeberg.org" { return "forgejo" }
        let names = host.split { $0 == "." || $0 == "-" }.map(String.init)
        return ["gitlab", "forgejo", "gitea"].first { names.contains($0) }
    }

    var commitURL: URL? {
        guard let commit, let repo else { return nil }
        let base = repo.replacing(#/\.git$/#, with: "")
        return switch provider {
        case "github": URL(string: "https://github.com/\(github ?? "")/commit/\(commit)")
        case "gitlab": URL(string: "\(base)/-/commit/\(commit)")
        case "gitea", "forgejo": URL(string: "\(base)/commit/\(commit)")
        default: nil
        }
    }

    /// Whose commit it is and where, where the line says who deployed it.
    var commitHint: String {
        let place = (github ?? repo ?? "").replacing(#/^https?:\/\//#, with: "")
        guard trigger != "push", let author = source?.authorName, !author.isEmpty else { return place }
        return "\(place), by \(author)"
    }

    /// Where a commit's checks are, on servers whose address says which kind they are.
    var checksURL: URL? {
        guard let commitURL else { return nil }
        return provider == "github" ? commitURL.appending(path: "checks") : provider == "gitlab" ? commitURL.appending(path: "pipelines") : commitURL
    }
}

// MARK: - How it is

extension Deployment {
    private var detail: String { statusDetail ?? "" }

    private var endedByHand: Bool { status == .removed && detail == "stopped by user" }
    /// Stopped by a person, and nothing took its place since: it is still the service's own.
    func isStopped(_ item: CanvasService) -> Bool { endedByHand && item.deployment?.id == id }
    /// Whether it served once: only such a one can be put back.
    var wasLive: Bool { liveAt != nil || (status == .removed && startedAt != nil) }

    /// "Live", "Building", "Failed"; "Stopped" while the service is stopped with it.
    func word(in item: CanvasService) -> Word {
        isStopped(item) ? Words.service("stopped") : Words.deployment(phase)
    }

    /// An image is not built, nor what sends a request; what was sent from a computer is, whatever the service has as its source.
    private var isFetched: Bool { ["image", "http"].contains(sourceType) && (source?.upload ?? "").isEmpty }

    var phase: String {
        guard status == .building else { return status.rawValue }
        // It has no place on a build server yet, so nothing is built.
        if detail.hasPrefix("Waiting for ") { return "queued" }
        return pulled != nil && (source?.upload ?? "").isEmpty || isFetched && commit == nil ? "deploying" : status.rawValue
    }

    /// What its clock counts from: the build's start, or the wait before it.
    var runningSince: Date { buildStartedAt ?? createdAt }

    /// What else its word leaves open: "for a newer one", "live for 20 hr", or when it crashed.
    var aside: String? {
        switch status {
        case .crashed: return Format.ago(updatedAt ?? finishedAt)
        case .cancelled: return has("superseded", detail, ignoresCase: true) ? "for a newer one" : nil
        case .skipped: return has("newer commit", detail, ignoresCase: true) ? "for a newer commit" : nil
        case .removed:
            if detail.hasPrefix("moving to ") { return "to move to \(detail.dropFirst(10))" }
            if !detail.isEmpty, !endedByHand, !detail.hasPrefix("replaced by a newer") { return detail }
            guard let liveAt, let end = updatedAt ?? finishedAt else { return nil }
            return "live for \(Format.duration(end.timeIntervalSince(liveAt)))"
        default: return nil
        }
    }

    /// The port nothing listens on, while it waits for one.
    var silentPort: String? {
        parts(#"^(?:port (\d+) is not accepting|health check .*:(\d+): connect: connection refused)"#, of: detail)?.dropFirst().compactMap(\.self).first
    }

    /// What it waits for or has found so far: the names of its checks alone, since its word says that it waits;
    /// "Waiting for Postgres"; "Port 9999 does not answer"; "Copying the data to hel1-b: 72 MB of 118 MB".
    var waitsFor: String? {
        guard inProgress, !detail.isEmpty else { return nil }
        if status == .waiting, detail.hasPrefix("Waiting for ") {
            let names = String(detail.dropFirst(12))
            return ["CI", "Checks"].contains(names) ? nil : upper(listed(names.components(separatedBy: ", ")))
        }
        if let port = silentPort { return "Port \(port) does not answer" }
        if let check = parts(#"^health check (\S+?):? (?:returned (\d+)|.*)"#, of: detail), let path = check[1] {
            return check[2].map { "\(path) answers \($0)" } ?? "\(path) does not answer"
        }
        // Its steps say so already, and when it is checked that is over.
        return detail == "starting containers" ? nil : upper(detail)
    }

    /// How much of the data has moved, 0 to 1.
    var moved: Double? {
        let units: [String: Double] = ["bytes": 1, "B": 1, "KB": 1024, "MB": 1_048_576, "GB": 1_073_741_824, "TB": 1_099_511_627_776]
        guard let m = parts(#"([\d.]+) (bytes|[KMGT]?B) of ([\d.]+) (bytes|[KMGT]?B)"#, of: detail),
              let done = m[1].flatMap(Double.init), let total = m[3].flatMap(Double.init), let a = units[m[2] ?? ""], let b = units[m[4] ?? ""], total > 0
        else { return nil }
        return min(1, done * a / (total * b))
    }
}

// MARK: - Why it failed

/// Why a deployment did not make it, or stopped.
struct DeployProblem: Equatable {
    /// Where it is mended.
    enum Fix: Equatable {
        case place(String, ServicePlace, section: String? = nil, target: String? = nil)
        case pane(String, SettingsPane)
        case servers
        case latest
        /// The port it listens on: a press sets it and deploys.
        case port(Int)
        /// Not on a build server: a press turns that off and deploys.
        case ownServer
        case checks

        var label: String {
            switch self {
            case .place(let label, _, _, _), .pane(let label, _): label
            case .servers: "Servers"
            case .latest: "Deploy Latest Commit"
            case .port(let port): "Use Port \(port)"
            case .ownServer: "Build on Its Own Server"
            case .checks: "View Checks"
            }
        }
    }

    /// What happened, as a heading: "It ran out of memory".
    let title: String
    /// What else is known, a sentence.
    var detail: String?
    /// The app's own words that say why.
    var line: String?
    var fix: Fix?
    /// Nothing broke: it was not put live, and visitors have the version before (ADR 0105).
    var held = false

    var tone: Tone { held ? .warning : .danger }

    /// What happened and what else is known, in one line.
    var summary: String { detail.map { "\(title). \($0)" } ?? title }
}

extension Deployment {
    /// Why it did not make it in one line, for a row: what the app said itself, else what is known. One that
    /// kept running and was never ready did not say why: its last line may be "Listening on :80". Of one that
    /// was held back, that it is not live comes first.
    var reason: String? {
        guard let problem else { return nil }
        if let line = problem.line, !problem.held, !has("not healthy before timeout: (?!health command)", detail) { return line }
        return problem.summary
    }

    var problem: DeployProblem? {
        if let held = Words.held(detail) {
            return DeployProblem(title: "Held back", detail: sentence(held), line: Self.telling(check?.pages?.first { $0.broken == true }?.lines ?? []), held: true)
        }
        let checks = status == .skipped && has("^(CI |Servera cannot read)", detail)
        guard status == .failed || status == .crashed || checks else { return nil }
        for (pattern, say) in Self.rules {
            if let m = parts(pattern, of: detail) { return inItsPlace(say(m)) }
        }
        if let m = parts(#"^(\S+\.(?:json|toml|ya?ml)): ([\s\S]+)$"#, of: detail) { return DeployProblem(title: "\(m[1] ?? "") has a mistake", detail: sentence(m[2])) }
        return DeployProblem(title: status == .crashed ? "It stopped by itself" : "The deployment failed", detail: sentence(detail.replacing(#/^deployment failed: /#, with: "")))
    }

    /// The line that names an error, among what the app printed while a page was opened.
    static func telling(_ lines: [String]) -> String? {
        (lines.first { has(#"^(?:Uncaught )?[\w$.:]*(?:Error|Exception): ."#, $0) } ?? lines.first { has("error|exception|panic|fatal", $0, ignoresCase: true) })?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether it was held back and can still go live as it is: nothing newer is live or on its way.
    func canGoAnyway(_ all: [Deployment]) -> Bool {
        Words.held(detail) != nil && !all.contains { $0.createdAt > createdAt && ([.active, .crashed].contains($0.status) || $0.inProgress && $0.status != .waiting) }
    }

    /// The secrets a person can say are meant to be public, when they are all it was held back for. Three of
    /// them at once are a mistake, not a choice, and the source code is no variable.
    var meantPublic: [String] {
        let names = Self.names((check?.leaks ?? []).filter { $0.before != true })
        return names.count > 2 || names.contains(".git") || check?.pages?.contains { $0.broken == true } == true ? [] : names
    }

    /// The secrets everybody can read of the version that serves, but for those meant to be public.
    func shownSecrets(_ meant: [String]) -> [DeploymentCheck.Leak] {
        status == .active ? (check?.leaks ?? []).filter { !meant.contains($0.name) } : []
    }

    /// Whose they are, each once.
    static func names(_ leaks: [DeploymentCheck.Leak]) -> [String] {
        leaks.map(\.name).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// A function is mended in its code, and an image has no build. One that ends at once has an image that does, or a command.
    private func inItsPlace(_ problem: DeployProblem) -> DeployProblem {
        if problem.fix == Self.command {
            var problem = problem
            if sourceType == "code" { problem.fix = .place("Edit Code", .code) }
            else if let config, !StartCommand.text(config).isEmpty { problem.fix = Self.start }
            else if sourceType == "image" { problem.detail = "Nothing in this image keeps running." }
            return problem
        }
        // The image a request is sent with is Servera's own choice, not the service's.
        if sourceType == "http", problem.fix == Self.from {
            var problem = problem
            problem.fix = nil
            return problem
        }
        // A serverless function has no restart policy: it runs while requests come.
        if sourceType == "code", problem.fix == Self.restart, config?["deploy.scale"].isNull == false {
            var problem = problem
            problem.fix = nil
            return problem
        }
        guard case .place(_, _, let section, let target) = problem.fix, sourceType != "repo" else { return problem }
        // Files deployed from a computer have this one of the build's settings too.
        guard target == "build.buildServer" ? !sourceType.isEmpty : section == "build" else { return problem }
        var problem = problem
        problem.fix = sourceType == "code" ? .place("Edit Code", .code) : nil
        return problem
    }

    /// What the app printed last often names what it misses: a variable, or the program it was told to start.
    private static func fix(of line: String?) -> DeployProblem.Fix? {
        guard let line else { return nil }
        if has(#"environment variable|\benv(ironment)? var|\bKeyError\b"#, line, ignoresCase: true) { return variables }
        if has(#"\b[A-Z][A-Z0-9]*_[A-Z0-9_]+\b"#, line), has("missing|required|not set|undefined|must be|empty|invalid", line, ignoresCase: true) { return variables }
        if has("ECONNREFUSED|ENOTFOUND|connection refused|no such host|authentication failed|access denied for user", line, ignoresCase: true) { return variables }
        if has("cannot find module|no such file|command not found|executable file not found|no module named|modulenotfound", line, ignoresCase: true) { return start }
        return nil
    }

    private static func settings(_ label: String, _ section: String, _ target: String? = nil) -> DeployProblem.Fix { .place(label, .settings, section: section, target: target) }
    private static let build = settings("Build Settings", "build"), from = settings("Source Settings", "source"), port = settings("Change Port", "networking")
    private static let start = settings("Change Start Command", "deploy", "deploy.startCommand"), command = settings("Set Start Command", "deploy", "deploy.startCommand"), prepare = settings("Change Pre-Deploy Command", "deploy", "deploy.preDeployCommand")
    private static let restart = settings("Change Restart Policy", "deploy", "deploy.restartPolicy")
    private static let memory = settings("Raise Memory", "scale"), check = settings("Change Health Check", "deploy", "deploy.healthcheckPath")
    private static let variables = DeployProblem.Fix.place("Edit Variables", .variables), access = DeployProblem.Fix.pane("Give Access", .sources), registries = DeployProblem.Fix.pane("Sources", .sources)

    private static func exit(_ code: String?) -> String { "Exit code \(code ?? "?")." }

    /// A registry that lets nobody without an account pull this often.
    private static func full(_ registry: String) -> DeployProblem {
        DeployProblem(title: "\(registry) lets no more be pulled for now", detail: "Wait a while, or give it an account.", fix: registries)
    }

    private typealias Rule = (String, @Sendable ([String?]) -> DeployProblem)

    /// The sentences a deployment ends with (the server's internal/server/deployer.go and internal/agent), and what each means to a person.
    private static let rules: [Rule] = [
        (#"^the server's disk is full"#, { _ in DeployProblem(title: "The server's disk is full", detail: "Make room on it, then deploy again.", fix: .servers) }),
        (#"^the disk of (\S+) is full"#, { DeployProblem(title: "The disk of \($0[1] ?? "") is full", detail: "Make room on it, then deploy again.", fix: .servers) }),
        (#"^the disk of the build server (\S+) is full"#, { DeployProblem(title: "The disk of \($0[1] ?? "") is full", detail: "Choose a larger kind on the page of its extension, then deploy again.") }),
        (#"^(.+?) adds no build server: ([\s\S]*)$"#, { DeployProblem(title: "\($0[1] ?? "") adds no build server", detail: sentence($0[2]), fix: .ownServer) }),
        (#"^(.+) did not add a build server within"#, { DeployProblem(title: "\($0[1] ?? "") did not add a build server", fix: .ownServer) }),
        (#"^the build server of (.+) did not connect within"#, { DeployProblem(title: "The build server of \($0[1] ?? "") did not connect", fix: .ownServer) }),
        (#"^there is no build server"#, { _ in DeployProblem(title: "There is no build server", fix: .ownServer) }),
        (#"^no build server is online"#, { _ in DeployProblem(title: "No build server is online", detail: "Deploy again when one is back.", fix: settings("Build Settings", "source", "build.buildServer")) }),
        (#"^no build server has the processor of (\S+) \((\w+)\)"#, { DeployProblem(title: "No build server fits \($0[1] ?? "")", detail: "\($0[1] ?? "") is \($0[2] ?? "").", fix: .ownServer) }),
        (#"^\S+ needs an update before it can build"#, { _ in DeployProblem(title: "The build server needs an update first", fix: .pane("Updates", .updates)) }),
        (#"^(\S+) does not reach (\S+): ([\s\S]*)$"#, { DeployProblem(title: "\($0[1] ?? "") does not reach \($0[2] ?? "")", detail: sentence($0[3])) }),
        (#"^copy the image from (\S+): ([\s\S]*)$"#, { DeployProblem(title: "The image could not be copied from \($0[1] ?? "")", detail: sentence($0[2])) }),
        (#"^(\S+): (?:the server is offline|the agent restarted|agent disconnected)"#, { DeployProblem(title: "\($0[1] ?? "") does not answer") }),
        (#"^build failed: .*process "(?:/bin/(?:ba)?sh (?:-o pipefail )?-c )?([\s\S]+?)" did not complete successfully: exit code: (\d+)"#, { m in
            let run = m[1] ?? "", code = m[2] ?? ""
            return DeployProblem(title: "The build failed", detail: code == "137" ? "“\(run)” was killed, usually for lack of memory." : "“\(run)” ended with exit code \(code).", fix: build)
        }),
        (#"^build failed: (?:failed to solve: )?([\s\S]*)$"#, { DeployProblem(title: "The build failed", detail: sentence($0[1]), fix: build) }),
        (#"^railpack could not determine"#, { _ in DeployProblem(title: "Servera cannot tell how to build this app", detail: "Add a Dockerfile to it, or set its build and start commands.", fix: build) }),
        (#"^railpack: ([\s\S]*)$"#, { DeployProblem(title: "The build could not be planned", detail: sentence($0[1]), fix: build) }),
        (#"^root directory "(.+)" does not exist"#, { DeployProblem(title: "There is no folder \($0[1] ?? "") in the repository", fix: from) }),
        (#"^dockerfile "(.+)" not found"#, { DeployProblem(title: "There is no \($0[1] ?? "") in the repository", fix: build) }),
        (#"^the directory to serve, "(.+)", does not exist"#, { DeployProblem(title: "There is no folder \($0[1] ?? "") to serve", fix: build) }),
        (#"^cannot access (\S+?): "#, { m in
            let repo = (m[1] ?? "").replacing(#/^https?:\/\/(github\.com\/)?/#, with: "").replacing(#/\.git$/#, with: "")
            return DeployProblem(title: "The repository cannot be read", detail: "\(repo) is private or does not exist.", fix: access)
        }),
        (#"^branch, tag or commit "(.+)" not found"#, { DeployProblem(title: "There is no branch, tag or commit \($0[1] ?? "")", fix: from) }),
        (#"^(.+) is now at (\S+), not the commit (\S+?) this deployment builds"#, { DeployProblem(title: "\($0[1] ?? "") has moved on", detail: "Its newest commit is \($0[2] ?? "").", fix: .latest) }),
        (#"^cannot build \S+: ([\s\S]*)$"#, { DeployProblem(title: "The repository cannot be built", detail: sentence($0[1]), fix: access) }),
        (#"^pull image: (\S+) is private or does not exist"#, { DeployProblem(title: "The image cannot be pulled", detail: "\($0[1] ?? "") is private or does not exist.", fix: from) }),
        (#"^pull image: the registry refused the saved credentials(?: for (\S+?))?[:.,]?(?:\s|$)"#, { DeployProblem(title: "\($0[1].map(Deployment.registry) ?? "The registry") refused the saved password", fix: registries) }),
        (#"^pull image: (\S+) has no build for this server's processor"#, { DeployProblem(title: "The image does not run on this server's processor", detail: "\($0[1] ?? "") has no build for it.", fix: from) }),
        (#"^pull image: (?:there is no image|pull) (\S+?):? [\s\S]*(?:: not found|manifest unknown)"#, { DeployProblem(title: "There is no \(Deployment.imageName($0[1] ?? ""))", fix: from) }),
        (#"(?i)^pull image: pull (\S+): [\s\S]*(?:toomanyrequests|too many requests|rate limit)"#, { full(Deployment.registry($0[1] ?? "")) }),
        (#"^pull image: (.+?) limits how often images can be pulled"#, { full($0[1] ?? "") }),
        (#"^pull image: (?:pull \S+: )?(?:Error response from daemon: )?([\s\S]*)$"#, { DeployProblem(title: "The image cannot be pulled", detail: sentence($0[1])) }),
        (#"(?i)^pre-deploy command [\s\S]*exec:? "?(?:/bin/)?sh"?(?: failed)?: .*(?:no such file|not found)"#, { _ in
            DeployProblem(title: "This image has no shell, so it cannot run a pre-deploy command", fix: prepare)
        }),
        (#"^pre-deploy command exited with code (\d+)(?:; it last printed: ([\s\S]+))?"#, { m in
            DeployProblem(title: "The pre-deploy command failed", detail: m[2] == nil ? exit(m[1]) : nil, line: m[2], fix: fix(of: m[2]) ?? prepare)
        }),
        (#"^resolve variables: ([\s\S]*)$"#, { DeployProblem(title: "A variable cannot be resolved", detail: sentence($0[1]), fix: variables) }),
        (#"^(the start command uses [\s\S]*)$"#, { DeployProblem(title: "The start command cannot run", detail: sentence($0[1]), fix: variables) }),
        // What the server says of a cron job's request (internal/server/cronrequest.go).
        (#"^(the (?:request|header \S+) [\s\S]*)$"#, { DeployProblem(title: "The request cannot be sent", detail: sentence($0[1]), fix: variables) }),
        (#"^the service has no source"#, { _ in DeployProblem(title: "There is nothing to deploy yet", detail: "Connect a repository or an image.", fix: from) }),
        (#"^the function has no files yet"#, { _ in DeployProblem(title: "The function has no code yet", fix: .place("Write It", .code)) }),
        (#"^preparing the function failed \(exit code (\d+)\)(?:; it last printed: ([\s\S]+))?"#, { m in
            DeployProblem(title: "The function could not be prepared", detail: m[2] == nil ? exit(m[1]) : nil, line: m[2], fix: .place("Edit Code", .code))
        }),
        (#"^this server's agent is older than ([^:]+)"#, { _ in DeployProblem(title: "Its server needs an update first", fix: .pane("Updates", .updates)) }),
        (#"^the previous deployment did not stop within 2 minutes"#, { _ in DeployProblem(title: "The previous deployment did not stop", detail: "Its volume can only be used by one at a time.") }),
        (#"^server offline: the (?:server|node) holding this service's volume is offline"#, { _ in DeployProblem(title: "The server its volume is on does not answer", fix: .servers) }),
        (#"^server offline: ([\s\S]*)$"#, { DeployProblem(title: "No server could take it", detail: sentence($0[1]), fix: .servers) }),
        (#"^(?:deployment failed: )?(?:container was killed: )?out of memory"#, { _ in DeployProblem(title: "It ran out of memory", fix: memory) }),
        (#"(?i)^deployment failed: [\s\S]*exec:? "?(?:/bin/)?sh"?(?: failed)?: .*(?:no such file|not found)"#, { _ in
            DeployProblem(title: "This image has no shell, so it cannot run a start command", fix: start)
        }),
        (#"^deployment failed: container exited with code 0\b"#, { _ in DeployProblem(title: "It finished at once", detail: "Nothing in it keeps running.", fix: command) }),
        (#"^deployment failed: container exited with code (\d+)(?:; it last printed: ([\s\S]+))?"#, { m in
            DeployProblem(title: "It stopped while starting", detail: m[2] == nil ? exit(m[1]) : nil, line: m[2], fix: fix(of: m[2]) ?? (m[1] == "127" ? start : nil))
        }),
        (#"^(?:deployment failed: )?the container could not start: ([\s\S]*)$"#, { DeployProblem(title: "The container could not start", detail: sentence($0[1])) }),
        (#"^deployment failed: the container crashed (\d+) times while starting(?:; (?:it last printed: ([\s\S]+)|check the deploy logs))?"#, { m in
            DeployProblem(title: "It keeps stopping while it starts", detail: m[2] == nil ? "\(m[1] ?? "Several") times in a row." : nil, line: m[2], fix: fix(of: m[2]))
        }),
        (#"^deployment failed: not healthy before timeout: health check (\S+) returned (\d+)(?:; it last printed: ([\s\S]+))?"#, {
            DeployProblem(title: "It never passed its health check", detail: "\($0[1] ?? "") answered \($0[2] ?? "").", line: $0[3], fix: check)
        }),
        (#"^deployment failed: not healthy before timeout: health check \S+ Get [^;]*?:(\d+): connect: connection refused(?:; it last printed: ([\s\S]+))?"#, {
            DeployProblem(title: "Nothing answers on port \($0[1] ?? "")", line: $0[2], fix: port)
        }),
        (#"^deployment failed: not healthy before timeout: health check (\S+?):? ([\s\S]*?)(?:; it last printed: ([\s\S]+))?$"#, { m in
            let why = m[2] ?? "", refused = has("refused", why)
            return DeployProblem(title: "Nothing answered at \(m[1] ?? "")",
                                 detail: refused ? "Nothing listens on its port." : has("timeout|deadline", why, ignoresCase: true) ? "It took too long." : sentence(why), line: m[3], fix: refused ? port : check)
        }),
        (#"^deployment failed: not healthy before timeout: port (\d+) is not accepting[^;]*(?:; it listens on ([\d, ]+))?(?:; it last printed: ([\s\S]+))?"#, { m in
            let there = m[2]?.trimmingCharacters(in: .whitespaces), first = there.flatMap { Int($0.prefix { $0.isNumber }) }
            return DeployProblem(title: "Nothing answers on port \(m[1] ?? "")", detail: there.map { "It listens on \($0)." }, line: m[3], fix: first.map { .port($0) } ?? port)
        }),
        (#"^deployment failed: not healthy before timeout: health command exited with code (\d+)(?:: ([\s\S]+))?"#, { m in
            DeployProblem(title: "It never passed its health check", detail: m[2] == nil ? exit(m[1]) : nil, line: m[2], fix: check)
        }),
        (#"^deployment failed: not healthy before timeout: ([\s\S]*?)(?:; it last printed: ([\s\S]+))?$"#, { DeployProblem(title: "It was not ready in time", detail: sentence($0[1]), line: $0[2], fix: check) }),
        (#"^deployment did not become healthy in time"#, { _ in DeployProblem(title: "It was not ready in time", fix: check) }),
        (#"^exited with code 0\b"#, { _ in DeployProblem(title: "It stopped by itself", detail: "It ended without an error, so it was not started again.", fix: restart) }),
        (#"^exited with code (\d+)"#, { DeployProblem(title: "It stopped by itself", detail: exit($0[1])) }),
        (#"^not responding to its health check"#, { _ in DeployProblem(title: "It stopped answering its health check") }),
        (#"^CI failed(?:: ([\s\S]+))?$"#, { m in
            let names = m[1].map { listed($0.replacing(#/ \([\w ]+\)/#, with: "").components(separatedBy: ", ")) }
            return DeployProblem(title: "Its checks failed", detail: names.map { "\(upper($0)) did not pass." }, fix: .checks)
        }),
        (#"^CI did not finish within (.+)$"#, { DeployProblem(title: "Its checks did not finish", detail: "They had \($0[1] ?? "")." , fix: .checks) }),
        (#"^Servera cannot read this commit's checks:? ?([\s\S]*)$"#, { DeployProblem(title: "Its checks cannot be read", detail: sentence($0[1]), fix: access) }),
    ]
}

extension [Deployment] {
    /// The failure that is still one: the newest, as long as nothing has been live since. An older one is
    /// past, however it ended. They are newest first.
    var brokenNow: Deployment? {
        first { $0.status == .active || $0.status == .removed || $0.problem != nil }.flatMap { $0.problem == nil ? nil : $0 }
    }
}

// MARK: - How far it is

struct DeployStep: Identifiable, Equatable {
    enum Kind: String { case move, build, prepare, start, check, live }
    enum State { case done, now, later, failed, held, stopped }
    let id: Kind
    let label: String
    var state: State
    /// How long it took, once it is over.
    var took: TimeInterval?
    /// Its first line in the log.
    var seq: Int?
}

extension Deployment {
    /// The steps and how long each took. The server records when it was built, started and live; what
    /// lies between (the command before it starts, the check) is where the log says it began. While it
    /// is under way the steps to come are there too; once it is over, only those it took.
    func steps(_ lines: [DeploymentLogLine]) -> [DeployStep] {
        func first(_ from: Date?, _ test: (DeploymentLogLine) -> Bool) -> DeploymentLogLine? { from.flatMap { from in lines.first { $0.ts >= from && test($0) } } }
        let over = inProgress ? nil : liveAt ?? finishedAt ?? updatedAt

        // The build ends at the deploy's first words; the lines a deployment ends with are not among them.
        let next = first(buildStartedAt) { $0.stream == "deploy" && !$0.line.hasPrefix("✖") && !$0.line.hasPrefix("Cancelled") && !$0.line.hasPrefix("Superseded") }
        let prepare = first(buildStartedAt) { $0.line.hasPrefix("Running pre-deploy command") }
        let check = first(startedAt) { $0.line.hasPrefix("Checking ") }
        let start = prepare == nil ? next : first(prepare?.ts) { $0.stream == "deploy" && $0.line.hasPrefix("Starting ") }
        let built = next?.ts ?? (startedAt != nil || liveAt != nil ? buildFinishedAt : nil)

        struct Part { let id: DeployStep.Kind, label: String, from: Date?, to: Date?, seq: Int? }
        var all: [Part] = []
        if trigger == "move", status == .moving { all.append(Part(id: .move, label: "Move", from: createdAt, to: nil, seq: lines.first?.seq)) }
        all.append(Part(id: .build, label: isFetched ? "Pull" : "Build", from: buildStartedAt, to: built, seq: buildStartedAt == nil ? nil : lines.first?.seq))
        if set("deploy.preDeployCommand") != nil || source?.release != nil || prepare != nil, over == nil || prepare != nil {
            all.append(Part(id: .prepare, label: "Pre-Deploy", from: prepare?.ts, to: start?.ts ?? startedAt, seq: prepare?.seq))
        }
        if set("deploy.cronSchedule") == nil {
            all.append(Part(id: .start, label: "Start", from: prepare == nil ? built : start?.ts ?? startedAt, to: check?.ts ?? liveAt, seq: start?.seq))
            all.append(Part(id: .check, label: "Check", from: check?.ts, to: liveAt, seq: check?.seq))
        }
        // The step it is in, or where it ended: the last one that began.
        let last = all.last { $0.from != nil }?.id
        if !inProgress {
            let end: DeployStep.State = Words.held(detail) != nil ? .held : status == .failed ? .failed : status == .cancelled ? .stopped : .done
            return all.compactMap { part in
                guard let from = part.from else { return nil }
                return DeployStep(id: part.id, label: part.label, state: part.id == last && liveAt == nil ? end : .done,
                                  took: max(0, (part.to ?? over ?? from).timeIntervalSince(from)), seq: part.seq)
            }
        }
        return all.map { part in
            guard let from = part.from else { return DeployStep(id: part.id, label: part.label, state: .later, seq: part.seq) }
            if part.id == last { return DeployStep(id: part.id, label: part.label, state: .now, seq: part.seq) }
            return DeployStep(id: part.id, label: part.label, state: .done, took: max(0, (part.to ?? from).timeIntervalSince(from)), seq: part.seq)
        } + [DeployStep(id: .live, label: "Live", state: .later)]
    }

    /// How far around its ring is, 0 to 1; nil while there is no end in sight. One that ended before it
    /// was live stopped where it was.
    func reach(_ steps: [DeployStep]) -> Double? {
        if inProgress { return status == .moving ? moved : nil }
        if problem == nil, status == .active || wasLive { return 1 }
        return switch steps.last?.id {
        case .check: 0.8
        case .start: 0.6
        case .prepare: 0.5
        case .build: 0.35
        default: 0.12
        }
    }
}

// MARK: - Its settings

/// A setting a deployment ran with, and what it is today where that is something else.
struct DeploySetting: Identifiable, Equatable {
    let name: String
    let value: String
    var now: String?
    /// The language it is written in, where it is code.
    var lang: Syntax.Lang?
    var id: String { name }
}

extension Deployment {
    /// The settings it ran with that were not left to Servera, or are not today.
    func settings(_ now: JSONValue?) -> [DeploySetting] {
        let then = Self.named(config ?? .null), today = Self.named(now ?? config ?? .null)
        return zip(then, today).compactMap { then, today in
            let name = ChangeWords.label(then.path), lang = then.value.isEmpty ? nil : ChangeWords.lang(then.path)
            if then.value == today.value { return then.value.isEmpty ? nil : DeploySetting(name: name, value: ChangeWords.brief(then.path, then.value), lang: lang) }
            let unset = ChangeWords.unset(then.path)
            // Whether they differ is asked of the whole text, and then what is shown of a long one is where they do.
            let (was, now) = (ChangeWords.brief(then.path, then.value, beside: today.value), ChangeWords.brief(then.path, today.value, beside: then.value))
            return DeploySetting(name: name, value: was.isEmpty ? unset : was, now: now.isEmpty ? unset.prefix(1).lowercased() + unset.dropFirst() : now, lang: lang)
        }
    }

    private static func named(_ c: JSONValue) -> [(path: String, value: String)] {
        func text(_ path: String) -> String { c[path].string ?? c[path].int.map(String.init) ?? "" }
        func count(_ path: String, over least: Int = 0, _ unit: String = "") -> String { c[path].int.flatMap { $0 > least ? "\($0)\(unit)" : nil } ?? "" }
        let type = text("source.type")
        return [
            ("source.image", type == "image" ? text("source.image") : ""),
            ("source.request.url", text("source.request.url")),
            ("source.request.method", text("source.request.method")),
            ("source.request.headers", (c["source.request.headers"].array ?? []).compactMap(\.string).joined(separator: ", ")),
            ("source.request.body", text("source.request.body")),
            ("source.request.retries", count("source.request.retries")),
            ("source.request.timeoutSeconds", count("source.request.timeoutSeconds", " s")),
            ("source.branch", type == "repo" ? text("source.branch") : ""),
            ("source.rootDir", text("source.rootDir")),
            ("source.watchPaths", (c["source.watchPaths"].array ?? []).compactMap(\.string).joined(separator: ", ")),
            ("source.runtime", [text("source.runtime"), text("source.runtimeVersion")].filter { !$0.isEmpty }.joined(separator: " ")),
            ("build.builder", ["railpack": "Railpack", "dockerfile": "Dockerfile", "static": "Static files"][text("build.builder")] ?? ""),
            ("build.dockerfilePath", text("build.dockerfilePath")),
            ("build.staticDir", text("build.staticDir")),
            ("build.buildCommand", text("build.buildCommand")),
            ("build.buildServer", c["build.buildServer"].bool == true ? "On" : ""),
            ("deploy.preDeployCommand", text("deploy.preDeployCommand")),
            ("deploy.startCommand", StartCommand.text(c)),
            ("networking.port", count("networking.port")),
            ("deploy.healthcheckPath", text("deploy.healthcheckPath")),
            ("deploy.healthcheckCommand", text("deploy.healthcheckCommand")),
            ("deploy.healthcheckTimeout", count("deploy.healthcheckTimeout", " s")),
            ("deploy.cronSchedule", text("deploy.cronSchedule")),
            ("deploy.replicas", count("deploy.replicas", over: 1)),
            ("deploy.resources.cpus", c["deploy.resources.cpus"].double.flatMap { $0 > 0 ? Format.cores($0) : nil } ?? ""),
            ("deploy.resources.memoryMB", c["deploy.resources.memoryMB"].double.flatMap { $0 > 0 ? Format.megabytes($0) : nil } ?? ""),
            ("deploy.restartPolicy", ["always": "Always", "never": "Never"][text("deploy.restartPolicy")] ?? ""),
            ("deploy.maxRestarts", count("deploy.maxRestarts")),
            ("deploy.user", text("deploy.user")),
            ("deploy.workingDir", text("deploy.workingDir")),
        ]
    }
}

extension Format {
    /// A clock that runs while something is under way: "0:42", "12:05", "1:02:05".
    static func stopwatch(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds)), h = s / 3600, m = s % 3600 / 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s % 60) : String(format: "%d:%02d", m, s % 60)
    }
}
