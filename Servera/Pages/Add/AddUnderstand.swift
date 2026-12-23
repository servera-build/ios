import Foundation

/// What a text can only be, by its shape: a repository's address, an image's name, a Compose file or the
/// command that runs an `image`. What it may mean ("wordpress", "postgres 16") is found among what there is to add (AddFind.swift).
/// The dashboard reads the same way (web/src/features/add/understand.ts).
enum AddMeaning: Hashable, Sendable {
    case repo(AddRepoRef)
    case image(String)
    case compose(content: String?, url: String?, image: String? = nil)
}

/// A repository as an address or owner/name says it, with the branch and folder its page is open on.
struct AddRepoRef: Hashable, Sendable {
    var repo: String
    var branch: String?
    var rootDir: String?
}

enum AddUnderstand {
    /// An image's name with its registry, path, tag and digest.
    private static let image = AddPattern(#"^(?:[a-z0-9][a-z0-9.-]*(?::\d+)?/)?[a-z0-9][a-z0-9._-]*(?:/[a-z0-9][a-z0-9._-]*)*(?::[A-Za-z0-9_][A-Za-z0-9_.-]{0,127})?(?:@sha256:[0-9a-f]{64})?$"#)
    private static let saysMore = AddPattern("[:/@]")
    /// Hosts that serve images and nothing else.
    private static let registry = AddPattern(#"^(?:docker\.io|ghcr\.io|quay\.io|gcr\.io|[\w-]+\.gcr\.io|[\w-]+-docker\.pkg\.dev|registry\.gitlab\.com|public\.ecr\.aws|mcr\.microsoft\.com|lscr\.io|registry\.[\w.-]+)(?::\d+)?$"#)
    /// Hosts, or products in a host's name, that serve repositories.
    private static let gitHost = AddPattern(#"^(?:codeberg\.org|bitbucket\.org|git\..+|(?:.+\.)?(?:gitlab|gitea|forgejo)\..+)(?::\d+)?$"#)
    private static let yamlFile = AddPattern(#"\.ya?ml$"#, .caseInsensitive)
    private static let services = AddPattern(#"^\s*services\s*:"#, .anchorsMatchLines)
    private static let command = AddPattern(#"^(?:\$\s+)?(git\s+clone|gh\s+repo\s+clone|docker\s+pull)\s+(.+)$"#)
    private static let ssh = AddPattern(#"^(?:ssh://)?git@([^:/\s]+)(?::\d+)?[:/](.+)$"#, .caseInsensitive)
    private static let address = AddPattern(#"^(https?:)//([^/\s?#]+)/?([^\s?#]*)"#, .caseInsensitive)
    private static let github = AddPattern(#"^(?:www\.)?github\.com$"#)
    private static let tagged = AddPattern(#":[\w.-]+$"#)

    /// Whether a text is an image's name that says more than one word could: a tag, a digest or a path.
    static func isImage(_ text: String) -> Bool { image.fits(text) && saysMore.fits(text) }

    /// The image a text names where one is asked for: a word is enough.
    static func readImage(_ text: String) -> String? {
        for case .image(let name) in read(text) { return name }
        return image.fits(text.trimmed) ? text.trimmed : nil
    }

    /// Every reading of a text's shape, the likeliest first.
    static func read(_ text: String) -> [AddMeaning] {
        let whole = text.trimmed
        if whole.isEmpty { return [] }
        if services.fits(whole) { return [.compose(content: text, url: nil)] }
        if let run = AddRun.read(whole) { return image.fits(run.image) ? [.compose(content: run.content, url: nil, image: run.image)] : [] }
        if whole.contains(where: \.isNewline) { return [] }

        // A command copied from a README says the same as what it is given.
        let command = command.first(in: whole)
        let given = command?[2]?.split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.hasPrefix("-") }
        if command?[1]?.hasPrefix("docker") == true {
            return given?.first.map { image.fits($0) ? [.image($0)] : [] } ?? []
        }
        let t = given.map { $0.first { $0.contains("/") } ?? "" } ?? whole
        if t.isEmpty || t.contains(where: \.isWhitespace) { return [] }

        if let ssh = ssh.first(in: t), let host = ssh[1], let path = ssh[2] { return repo(at: host.lowercased(), path) }
        if let url = address.first(in: t), let scheme = url[1], let host = url[2] {
            return from(host.lowercased(), url[3] ?? "", address: t, scheme: scheme.lowercased())
        }

        let first = t.firstIndex(of: "/").map { t[..<$0].lowercased() } ?? String(t.dropLast()).lowercased()
        let rest = String(t.dropFirst(first.count + 1))
        if github.fits(first) || first == "hub.docker.com" || (gitHost.fits(first) && !registry.fits(first) && !tagged.fits(t)) {
            return from(first, rest, address: "https://\(t)")
        }
        let asImage: [AddMeaning] = isImage(t) ? [.image(t)] : []
        // owner/name is GitHub's way to write a repository, and Docker Hub's to write an image.
        if AddGit.isGitHub(t), !first.contains(".") { return [.repo(AddRepoRef(repo: t.withoutGit))] + asImage }
        return asImage
    }

    private static func pieces(_ path: String) -> [String] { path.split(separator: "/").map(String.init) }

    private static func from(_ host: String, _ path: String, address: String, scheme: String = "https:") -> [AddMeaning] {
        let parts = pieces(path)
        if yamlFile.fits(path) { return [.compose(content: nil, url: address)] }
        if host == "hub.docker.com" {
            if parts.first == "_", parts.count > 1 { return [.image(parts[1])] }
            return parts.first == "r" && parts.count > 2 ? [.image("\(parts[1])/\(parts[2])")] : []
        }
        if registry.fits(host) {
            // quay.io's page of an image has a word more than its name.
            let name = host == "quay.io" && parts.first == "repository" ? Array(parts.dropFirst()) : parts
            let image = ([host] + name).joined(separator: "/")
            return !parts.isEmpty && isImage(image) ? [.image(image)] : []
        }
        return repo(at: host, parts.joined(separator: "/"), scheme: scheme)
    }

    /// A repository on a host, with the branch and folder its page is open on.
    private static func repo(at host: String, _ path: String, scheme: String = "https:") -> [AddMeaning] {
        let parts = pieces(path)
        guard parts.count >= 2 else { return [] }
        if github.fits(host) {
            let page = parts.count > 3 && parts[2] == "tree" ? Array(parts[3...]) : []
            return [.repo(ref("\(parts[0])/\(parts[1])".withoutGit, page))]
        }
        // GitLab's pages are after "/-/", Gitea's and Forgejo's after "/src/branch/".
        let dash = parts.firstIndex(of: "-").flatMap { $0 > 1 ? $0 : nil }
        let source = parts.count > 3 && parts[2] == "src" && parts[3] == "branch" ? 2 : nil
        let page = if let dash { parts.count > dash + 1 && parts[dash + 1] == "tree" ? Array(parts[(dash + 2)...]) : [] } else if let source { Array(parts[(source + 2)...]) } else { [String]() }
        return [.repo(ref("\(scheme)//\(host)/\(parts[..<(dash ?? source ?? parts.count)].joined(separator: "/").withoutGit)", page))]
    }

    private static func ref(_ repo: String, _ page: [String]) -> AddRepoRef {
        func plain(_ text: String) -> String { text.removingPercentEncoding ?? text }
        return AddRepoRef(repo: repo, branch: page.first.map(plain), rootDir: page.count > 1 ? page.dropFirst().map(plain).joined(separator: "/") : nil)
    }
}

/// A request that a cron job sends (ADR 0118).
enum AddRequest {
    static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE"]
    private static let scheme = AddPattern("^https?://", .caseInsensitive)
    private static let whole = AddPattern(#"^https?://[^\s/]"#, .caseInsensitive)
    private static let named = AddPattern(#"^https?://[^\s/]+[.:][^\s]+$"#, .caseInsensitive)
    private static let other = AddPattern(#"^(?!https?:)[^/?]*://"#, .caseInsensitive)
    private static let inside = AddPattern(#"^[\w.-]+\.internal(?:[:/]|$)"#, .caseInsensitive)

    /// Whether a text begins as an address does, so that nothing has to be guessed.
    static func saysItself(_ text: String) -> Bool { scheme.fits(text.trimmed) }

    /// Whether a text is an address that can be called, as it stands.
    static func isAddress(_ text: String) -> Bool {
        guard whole.fits(text), !text.contains(where: \.isWhitespace), let read = URLComponents(string: text), read.host?.isEmpty == false else { return false }
        return read.port.map((0...65535).contains) ?? true
    }

    /// A whole address, or one whose https:// was left out. The private network has no certificates.
    static func read(_ text: String) -> String? {
        let typed = text.trimmed
        if other.fits(typed) { return nil } // ftp:// and the like
        let url = scheme.fits(typed) ? typed : "\(inside.fits(typed) ? "http" : "https")://\(typed)"
        return named.fits(url) && isAddress(url) ? url : nil
    }
}

/// A repository's names, as the API takes them and as they read (web/src/lib/github.ts).
enum AddGit {
    private static let ownerName = AddPattern(#"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})/[A-Za-z0-9._-]{1,100}$"#)
    private static let onGitHub = AddPattern(#"^https://(?:www\.)?github\.com/"#, .caseInsensitive)
    private static let hostOf = AddPattern(#"^https?://([^/:?#]+)"#, .caseInsensitive)
    private static let scheme = AddPattern(#"^https?://"#, .caseInsensitive)

    static func isGitHub(_ text: String) -> Bool { ownerName.fits(text) }

    /// owner/name on GitHub, any other server's repository by its address (ADR 0044).
    static func name(_ repo: String) -> String {
        var r = repo.trimmed
        while r.hasSuffix("/") { r.removeLast() }
        return onGitHub.fits(r) ? onGitHub.replacing(in: r, with: "").withoutGit : r
    }

    /// How a repository reads: owner/name on GitHub, host/path elsewhere.
    static func label(_ repo: String) -> String { scheme.replacing(in: name(repo), with: "").withoutGit }

    /// The provider an address points at, when it says so: by name, or by the product in its host's.
    static func provider(_ repo: String) -> AddProvider {
        let r = name(repo)
        if isGitHub(r) { return .github }
        let host = hostOf.first(in: r)?[1]?.lowercased() ?? ""
        if host == "codeberg.org" { return .forgejo }
        let words = host.split { $0 == "." || $0 == "-" }
        return [AddProvider.gitlab, .forgejo, .gitea].first { words.contains(Substring($0.rawValue)) } ?? .git
    }
}

enum AddProvider: String, Hashable, Sendable {
    case github, gitlab, gitea, forgejo, git

    var name: String {
        switch self {
        case .github: "GitHub"
        case .gitlab: "GitLab"
        case .gitea: "Gitea"
        case .forgejo: "Forgejo"
        case .git: "Git"
        }
    }
}
