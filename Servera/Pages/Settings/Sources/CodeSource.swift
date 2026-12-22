import Foundation

/// One line of Settings › Sources: an account somewhere, with what it lets Servera read.
struct CodeSource: Identifiable {
    enum Of {
        case app, token
        case installation(SetGitHubStatus.Installation)
        case server(SetGitConnection)
        case registry(SetRegistry)
    }

    let id: String
    let logo: String
    /// The account.
    let name: String
    /// Where it is an account.
    let place: String
    var trouble: (text: String, tone: Tone)?
    /// What it is to the workspaces that may use it: a login, "@token", "gitlab:<id>".
    var account: String?
    let of: Of

    /// GitHub's accounts first, then the other Git servers, then what images come from: one list.
    static func all(_ github: SetGitHubStatus?, _ servers: [SetGitConnection], _ registries: [SetRegistry]) -> [CodeSource] {
        var out: [CodeSource] = []
        let installations = github?.installations ?? []
        if let github, github.configured, let app = github.app, github.error != nil || installations.isEmpty {
            out.append(CodeSource(id: "github", logo: "github", name: app.name, place: "GitHub",
                                  trouble: github.error.map { ($0, .danger) } ?? ("Not installed on an account yet, so it reads no repositories", .warning), of: .app))
        }
        for i in installations {
            let trouble: (String, Tone)? = !i.approved ? ("Installed the app by itself, so it waits for your approval", .warning)
                : i.missingPermissions?.isEmpty == false ? ("The app cannot show deployments on GitHub yet", .warning) : nil
            out.append(CodeSource(id: "github-\(i.id)", logo: "github", name: i.account, place: "GitHub", trouble: trouble, account: i.account.lowercased(), of: .installation(i)))
        }
        if github?.staticToken == true {
            out.append(CodeSource(id: "github-token", logo: "github", name: "SERVERA_GITHUB_TOKEN", place: "GitHub", account: "@token", of: .token))
        }
        for c in servers {
            let trouble: (String, Tone)? = c.hookError.map {
                ("\($0.asSentence)\(".!?…".contains($0.last ?? " ") ? "" : ".") New commits are found within 30 seconds.", .warning)
            }
            out.append(CodeSource(id: "git-\(c.id)", logo: c.flavor ?? c.kind, name: c.account, place: address(c.baseUrl), trouble: trouble,
                                  account: "\(c.kind):\(c.id)", of: .server(c)))
        }
        for r in registries {
            out.append(CodeSource(id: "registry-\(r.id)", logo: logo(registry: r.registry), name: r.username, place: name(registry: r.registry), of: .registry(r)))
        }
        return out
    }

    /// A server's address as people say it; plain HTTP is worth the scheme.
    static func address(_ baseURL: String) -> String {
        baseURL.replacing(/^https:\/\//.ignoresCase(), with: "").replacing(/\/+$/, with: "")
    }

    /// A server's address as it is typed or pasted: "git.acme.dev/" is https://git.acme.dev.
    static func typed(server: String) -> String {
        let base = server.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/\/+$/, with: "")
        guard !base.isEmpty else { return "" }
        guard let scheme = base.prefixMatch(of: /https?:\/\//.ignoresCase()) else { return "https://\(base)" }
        return scheme.output.lowercased() + base[scheme.range.upperBound...]
    }

    /// Where a token for a server is made, and what it must be allowed: with a link once the address is known.
    static func tokenHint(_ kind: String, at base: String) -> String {
        let page = kind == "gitlab" ? "/-/user_settings/personal_access_tokens?name=Servera&scopes=api,read_repository" : "/user/settings/applications"
        let make = base.contains(/^https?:\/\/[^\/\s()]+/) ? "[Create one](\(base)\(page))" : "Create one there"
        return "\(make) \(kind == "gitlab" ? "with the api and read_repository scopes" : "with repository read and write, and user read")."
    }

    static func name(registry: String) -> String { registry == "docker.io" ? "Docker Hub" : registry }

    static func logo(registry: String) -> String {
        switch registry.split(separator: "/").first ?? "" {
        case "ghcr.io": "github"
        case "registry.gitlab.com": "gitlab"
        case "docker.io": "docker"
        default: "registry"
        }
    }

    /// The accounts a workspace may use after one is given or taken away. "*" is every account, those
    /// to come too: taking one away from it names the ones that stay.
    static func accounts(_ accounts: [String], of every: [String], _ account: String, on: Bool) -> [String] {
        if accounts.contains("*") { return on ? accounts : every.filter { $0 != account } }
        return accounts.filter { $0 != account } + (on ? [account] : [])
    }

    static func mayUse(_ accounts: [String], _ account: String) -> Bool { accounts.contains("*") || accounts.contains(account) }
}

extension SetGitHubStatus {
    /// GitHub installs the app on its owner's account only.
    var isPrivate: Bool { configured && app?.public == false }
}
