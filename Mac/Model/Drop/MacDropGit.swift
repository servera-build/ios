import Foundation

/// The repository a dropped folder is a clone of, read from its .git without running git (the app
/// is sandboxed): where origin is, the branch checked out, and whether this Mac's branch is where
/// origin's was last fetched (ADR 0083).
struct DropGit: Sendable, Equatable {
    /// The host and the repository's path on it: "github.com", "owner/repo".
    let host: String
    let path: String
    let branch: String?
    /// This Mac's branch points somewhere other than origin's as last fetched: commits not pushed,
    /// or not pulled.
    let diverged: Bool

    var name: String { path }

    /// Whether a repository the installation can reach (its web address) is this one.
    func matches(_ address: String) -> Bool {
        guard let parsed = Self.parse(address) else { return false }
        return parsed.host.lowercased() == host.lowercased() && parsed.path.lowercased() == path.lowercased()
    }

    /// Reads the folder's .git (a folder on disk, or the entries of a zip).
    static func read(folder: URL?, tree: any DropTree) -> DropGit? {
        func file(_ path: String) -> String? {
            if let folder, let data = try? Data(contentsOf: folder.appending(path: ".git/" + path)) {
                return String(data: data, encoding: .utf8)
            }
            guard tree.entries.contains(where: { $0.path == ".git/" + path }), let data = try? tree.data(".git/" + path) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        guard let config = file("config"), let url = originURL(config), let remote = parse(url) else { return nil }
        let head = file("HEAD")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = head.flatMap { $0.hasPrefix("ref: refs/heads/") ? String($0.dropFirst("ref: refs/heads/".count)) : nil }
        var diverged = false
        if let branch {
            let packed = file("packed-refs") ?? ""
            func ref(_ name: String) -> String? {
                if let direct = file(name)?.trimmingCharacters(in: .whitespacesAndNewlines), !direct.isEmpty { return direct }
                return packed.split(whereSeparator: \.isNewline).first { $0.hasSuffix(" " + name) }.map { String($0.prefix(40)) }
            }
            if let local = ref("refs/heads/\(branch)"), let origin = ref("refs/remotes/origin/\(branch)") {
                diverged = local != origin
            } else {
                // Never pushed: origin has no such branch.
                diverged = ref("refs/heads/\(branch)") != nil
            }
        }
        return DropGit(host: remote.host, path: remote.path, branch: branch, diverged: diverged)
    }

    /// origin's url in a git config.
    static func originURL(_ config: String) -> String? {
        var inOrigin = false
        for raw in config.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inOrigin = line.replacingOccurrences(of: " ", with: "") == "[remote\"origin\"]"
                continue
            }
            guard inOrigin, line.hasPrefix("url") else { continue }
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { return parts[1].trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    /// A remote or web address as host and path: https://host/owner/repo(.git),
    /// git@host:owner/repo(.git), ssh://git@host[:port]/owner/repo(.git).
    static func parse(_ address: String) -> (host: String, path: String)? {
        var a = address.trimmingCharacters(in: .whitespaces)
        if a.hasSuffix("/") { a.removeLast() }
        if a.hasSuffix(".git") { a.removeLast(4) }
        if a.contains("://") {
            guard let url = URL(string: a), let host = url.host else { return nil }
            let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return path.contains("/") ? (host, path) : nil
        }
        // scp-like: user@host:owner/repo
        guard let at = a.firstIndex(of: "@"), let colon = a[at...].firstIndex(of: ":") else { return nil }
        let host = String(a[a.index(after: at)..<colon])
        let path = String(a[a.index(after: colon)...]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.contains("/") ? (host, path) : nil
    }
}

/// A repository the installation can build from (GET /git/repos).
struct DropRepo: Decodable, Sendable, Equatable {
    let fullName: String
    let defaultBranch: String?
    let htmlUrl: String?
    let cloneUrl: String?
    let provider: String?

    /// What a service's source.repo is set to: the clone address, or owner/name on GitHub.
    var source: String { (cloneUrl?.isEmpty == false ? cloneUrl : nil) ?? fullName }
}
