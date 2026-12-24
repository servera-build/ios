import Foundation

/// What is made is named after what it is.
enum AddNames {
    private static let adjectives = ["amber", "brisk", "calm", "clever", "crisp", "gentle", "golden", "lively", "lucky", "mellow", "quiet", "sunny", "swift", "tidy", "vivid", "witty"]
    private static let nouns = ["harbor", "meadow", "orbit", "pine", "river", "summit", "canyon", "comet", "garden", "lantern", "maple", "prairie", "reef", "willow", "voyage", "beacon"]
    private static let plain = AddPattern("^[a-z0-9._-]+$")

    /// A project nobody named: "calm-harbor".
    static func random() -> String { "\(adjectives.randomElement()!)-\(nouns.randomElement()!)" }

    /// The last part of a repository's address, or of the folder its app is in.
    static func code(_ repo: String, in folder: String? = nil) -> String {
        let of = folder.flatMap { $0.isEmpty ? nil : $0 } ?? repo
        return of.unslashed.withoutGit.split(separator: "/").last.map(String.init) ?? of
    }

    /// An image's name without its registry, owner, tag and digest.
    static func image(_ image: String) -> String {
        let name = image.split(separator: "@").first?.split(separator: "/").last?.split(separator: ":").first
        return name.map(String.init) ?? image
    }

    /// The host a request goes to, without the dot that can end it.
    static func host(_ url: String) -> String {
        let host = (URLComponents(string: url)?.encodedHost ?? url).lowercased()
        return host.hasSuffix(".") ? String(host.dropLast()) : host
    }

    /// The most letters the server takes. A host's name can be longer.
    private static let longest = 64
    private static let ends = AddPattern(#"[\s._-]+$"#)

    /// Its first letters, without the dot or the hyphen a cut can leave at the end.
    private static func cut(_ name: String, to room: Int) -> String {
        let letters = name.unicodeScalars
        return letters.count <= room ? name : ends.replacing(in: String(String.UnicodeScalarView(letters.prefix(room))), with: "")
    }

    /// The name, or the first one after it that is free: "api", "api-2"; "MySQL", "MySQL 2".
    static func free(_ name: String, among taken: some Sequence<String>) -> String {
        let used = Set(taken.map { $0.lowercased() })
        let join = plain.fits(name) ? "-" : " "
        var free = cut(name, to: longest)
        var n = 2
        while used.contains(free.lowercased()) {
            let end = "\(join)\(n)"
            free = cut(name, to: longest - end.count) + end
            n += 1
        }
        return free
    }
}

enum AddPrompt {
    /// What an agent needs to put something online by itself: how to reach this installation, and what
    /// to ask before. Without a wish it is for the code the agent already works on.
    static func text(_ wish: String, origin: String, project: String? = nil) -> String {
        let wish = wish.trimmed
        let place = project.map { "open the project \"\($0)\"" } ?? "create a project"
        let (task, work) = wish.isEmpty
            ? ("Set up Servera (\(origin)) for this code and deploy it.", "With the servera tools \(place), add the databases this code uses, set its variables, deploy this directory")
            : ("Build this and deploy it on Servera (\(origin)): \(wish)", "Write the code, then with the servera tools \(place), add the databases it needs, set its variables, deploy it")
        return """
        \(task)

        1. Install the Servera CLI: `curl -fsSL \(origin)/cli/install.sh | sh`
        2. Sign in: `servera login \(origin)`. Tell me the code it shows; I allow it in the Servera app, with Enter Code under Settings → You → Agents and Tokens.
        3. Add its MCP server for yourself: `servera mcp install` (or `--agent <yours>`), then reload your tools.
        4. \(work), give it a domain, and tell me the URL.
        Ask me before deleting anything.
        """
    }
}
