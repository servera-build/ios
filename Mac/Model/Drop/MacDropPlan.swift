import Foundation

/// What a dropped folder becomes (ADR 0083): read on the Mac, shown before anything is created.
struct DropPlan: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        /// A Compose file at the root: imported, its build contexts uploaded.
        case compose
        /// Several apps under apps/, services/ or packages/.
        case apps
        /// One app at the root.
        case app
        /// Only static files.
        case staticSite
        /// Nothing this knows how to run.
        case unclear
    }

    /// One service the plan creates, and what of the folder it gets.
    struct Service: Sendable, Identifiable, Equatable {
        var id: String { dir.isEmpty ? name : dir }
        var name: String
        /// Its directory in the drop ("" for the root).
        let dir: String
        /// What it is, in a word or two: "Next.js", "Python", "Dockerfile", "Static site".
        let stack: String
        /// The builder to set: "static" for static files; nil leaves Railpack or the Dockerfile.
        let builder: String?
        /// The static builder's directory, relative to what is uploaded.
        let staticDir: String?
        /// The Dockerfile to build with, relative to what is uploaded (a Compose build's).
        let dockerfile: String?
        /// What is uploaded: files of the drop, and the prefix taken off their names.
        let files: [String]
        let stripPrefix: String
        /// A workspace's app: the whole workspace is uploaded and this is its root directory.
        let rootDir: String?
        let bytes: Int64
        /// Variables from its .env, offered to the person.
        let variables: [Variable]
    }

    struct Variable: Sendable, Equatable, Identifiable {
        var id: String { key }
        let key: String
        let value: String
    }

    let name: String
    let kind: Kind
    var services: [Service]
    /// The Compose file's text, for a compose plan.
    let compose: String?
    /// The Compose services that build from here, by name: their context and Dockerfile.
    let composeBuilds: [String: (context: String, dockerfile: String?)]
    /// What was left out, in the words the plan shows: ".env and 2 keys", "node_modules".
    let leftOutSecrets: [String]
    let leftOutDirs: [String]
    /// The bytes that leave the Mac, all services together.
    var bytes: Int64 { services.reduce(0) { $0 + $1.bytes } }
    let warnings: [String]
    /// For an unclear drop: a folder of HTML that could be served as it is.
    let staticFallback: String?

    static func == (a: DropPlan, b: DropPlan) -> Bool { a.name == b.name && a.services == b.services }
}

extension DropPlan.Kind {
    var summary: String {
        switch self {
        case .compose: "Compose file"
        case .apps: "Several apps"
        case .app: "App"
        case .staticSite: "Static site"
        case .unclear: "Not recognised"
        }
    }
}

/// Reads a dropped tree into a plan. Pure: no network, no writing.
enum DropPlanner {
    static let composeNames = ["compose.yaml", "compose.yml", "docker-compose.yaml", "docker-compose.yml"]
    /// Directories never uploaded, whatever the ignore files say: history, dependencies, build
    /// output and caches.
    static let prunedDirs: Set<String> = [".git", "node_modules", ".next", ".turbo", ".vercel", ".cache", "__pycache__",
                                          ".venv", "venv", "target", ".svelte-kit", ".nuxt", ".output", ".parcel-cache"]
    static let markers = ["Dockerfile", "package.json", "requirements.txt", "pyproject.toml", "go.mod", "Gemfile",
                          "composer.json", "Cargo.toml", "deno.json", "mix.exs", "pom.xml", "build.gradle"]

    /// Whether a directory is left out of the walk (FolderTree's prune).
    @Sendable static func prune(_ dir: String) -> Bool {
        prunedDirs.contains((dir as NSString).lastPathComponent)
    }

    /// A secret file: never uploaded. A .env's values are offered as variables instead.
    static func isSecret(_ path: String) -> Bool {
        let base = (path as NSString).lastPathComponent.lowercased()
        if base == ".env" || base.hasPrefix(".env.") {
            return ![".env.example", ".env.sample", ".env.template", ".env.dist"].contains(base)
        }
        if base.hasPrefix("id_rsa") || base.hasPrefix("id_ed25519") || base.hasPrefix("id_ecdsa") { return true }
        return [".pem", ".key", ".p12", ".pfx", ".keystore"].contains { base.hasSuffix($0) }
    }

    static func plan(_ tree: any DropTree, pruned: [String] = []) -> DropPlan {
        let all = tree.entries
        // Directories a zip carries are pruned here; a folder's were never walked.
        var leftDirs = Set(pruned.map { ($0 as NSString).lastPathComponent })
        var secrets: [String] = []
        let ignore = IgnoreRules(tree)
        var files: [DropEntry] = []
        for e in all {
            let parts = e.path.split(separator: "/").map(String.init)
            if let hit = parts.dropLast().first(where: { prunedDirs.contains($0) }) {
                leftDirs.insert(hit)
                continue
            }
            if (e.path as NSString).lastPathComponent == ".DS_Store" { continue }
            if isSecret(e.path) {
                secrets.append(e.path)
                continue
            }
            if ignore.ignores(e.path) { continue }
            files.append(e)
        }
        let paths = Set(files.map(\.path))
        let sizes = Dictionary(files.map { ($0.path, $0.size) }, uniquingKeysWith: { a, _ in a })
        func has(_ dir: String, _ file: String) -> Bool { paths.contains(dir.isEmpty ? file : dir + "/" + file) }
        func under(_ dir: String) -> [String] {
            dir.isEmpty ? files.map(\.path) : files.map(\.path).filter { $0.hasPrefix(dir + "/") }
        }
        func bytes(_ list: [String]) -> Int64 { list.reduce(0) { $0 + (sizes[$1] ?? 0) } }
        func text(_ path: String) -> String? {
            guard let size = sizes[path] ?? all.first(where: { $0.path == path })?.size, size < 512 * 1024,
                  let data = try? tree.data(path) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        func variables(_ dir: String) -> [DropPlan.Variable] {
            let path = dir.isEmpty ? ".env" : dir + "/.env"
            guard secrets.contains(path), let body = text(path) else { return [] }
            return DotEnv.parse(body)
        }
        let rootVariables = variables("")
        let secretWords = secretSummary(secrets)
        let name = slug(tree.name)

        // 1. Compose.
        if let composeName = composeNames.first(where: { paths.contains($0) }), let content = text(composeName) {
            let builds = ComposeBuilds.read(content)
            var services: [DropPlan.Service] = []
            var warnings: [String] = []
            for (service, build) in builds.sorted(by: { $0.key < $1.key }) {
                let context = build.context == "." ? "" : build.context.trimmingCharacters(in: CharacterSet(charactersIn: "./"))
                let list = under(context)
                if list.isEmpty {
                    warnings.append("\(service) builds from \(build.context), which is not in the folder")
                    continue
                }
                services.append(.init(name: service, dir: context, stack: build.dockerfile.map { _ in "Dockerfile" } ?? stack(context, has: has, text: text),
                                      builder: nil, staticDir: nil, dockerfile: build.dockerfile, files: list,
                                      stripPrefix: context.isEmpty ? "" : context + "/", rootDir: nil, bytes: bytes(list), variables: []))
            }
            return DropPlan(name: name, kind: .compose, services: services, compose: content,
                            composeBuilds: builds.mapValues { ($0.context, $0.dockerfile) }, leftOutSecrets: secretWords,
                            leftOutDirs: leftDirs.sorted(), warnings: warnings, staticFallback: nil)
        }

        // 2. Several apps.
        let workspace = has("", "pnpm-workspace.yaml") || has("", "turbo.json") || has("", "nx.json") || has("", "lerna.json")
            || (text("package.json")?.contains("\"workspaces\"") ?? false)
        var apps: [String] = []
        for parent in ["apps", "services", "packages"] {
            let children = Set(files.map(\.path).compactMap { p -> String? in
                guard p.hasPrefix(parent + "/") else { return nil }
                let rest = p.dropFirst(parent.count + 1).split(separator: "/")
                return rest.count >= 2 ? parent + "/" + rest[0] : nil
            })
            for dir in children.sorted() where markers.contains(where: { has(dir, $0) }) {
                // A package is an app only when it runs: a Dockerfile, or a start script.
                if parent == "packages", !has(dir, "Dockerfile"),
                   !(text(dir + "/package.json")?.contains("\"start\"") ?? false) { continue }
                apps.append(dir)
            }
        }
        if apps.count >= 2 || (apps.count == 1 && !markers.contains(where: { has("", $0) })) {
            let services = apps.map { dir -> DropPlan.Service in
                let list = workspace ? files.map(\.path) : under(dir)
                let own = variables(dir)
                return .init(name: slug((dir as NSString).lastPathComponent), dir: dir, stack: stack(dir, has: has, text: text),
                             builder: nil, staticDir: nil, dockerfile: nil, files: list,
                             stripPrefix: workspace ? "" : dir + "/", rootDir: workspace ? dir : nil, bytes: bytes(list),
                             variables: merge(rootVariables, own))
            }
            return DropPlan(name: name, kind: .apps, services: services, compose: nil, composeBuilds: [:],
                            leftOutSecrets: secretWords, leftOutDirs: leftDirs.sorted(),
                            warnings: workspace ? ["A workspace: every app is uploaded with the whole folder."] : [], staticFallback: nil)
        }

        // 3. One app at the root.
        if markers.contains(where: { has("", $0) }) {
            let list = files.map(\.path)
            let service = DropPlan.Service(name: name, dir: "", stack: stack("", has: has, text: text), builder: nil, staticDir: nil,
                                           dockerfile: nil, files: list, stripPrefix: "", rootDir: nil, bytes: bytes(list),
                                           variables: rootVariables)
            return DropPlan(name: name, kind: .app, services: [service], compose: nil, composeBuilds: [:],
                            leftOutSecrets: secretWords, leftOutDirs: leftDirs.sorted(), warnings: [], staticFallback: nil)
        }

        // 4. Static files.
        if let site = ["", "public", "dist", "build", "site", "www", "docs"].first(where: { has($0, "index.html") }) {
            let list = files.map(\.path)
            let service = DropPlan.Service(name: name, dir: "", stack: "Static site", builder: "static",
                                           staticDir: site.isEmpty ? nil : site, dockerfile: nil, files: list, stripPrefix: "",
                                           rootDir: nil, bytes: bytes(list), variables: [])
            return DropPlan(name: name, kind: .staticSite, services: [service], compose: nil, composeBuilds: [:],
                            leftOutSecrets: secretWords, leftOutDirs: leftDirs.sorted(), warnings: [], staticFallback: nil)
        }

        // 5. Unclear: HTML somewhere can still be served.
        let html = files.map(\.path).filter { $0.lowercased().hasSuffix(".html") }
            .min { $0.split(separator: "/").count < $1.split(separator: "/").count }
        let fallback = html.map { ($0 as NSString).deletingLastPathComponent }
        return DropPlan(name: name, kind: .unclear, services: [], compose: nil, composeBuilds: [:], leftOutSecrets: secretWords,
                        leftOutDirs: leftDirs.sorted(), warnings: files.isEmpty ? ["The folder has no files to upload."] : [],
                        staticFallback: fallback)
    }

    /// The unclear drop served as static files from the folder with its HTML.
    static func asStatic(_ plan: DropPlan, tree: any DropTree, dir: String) -> DropPlan {
        let all = plan.leftOutSecrets.isEmpty ? tree.entries : tree.entries.filter { !isSecret($0.path) }
        let list = all.filter { e in !e.path.split(separator: "/").dropLast().contains { prunedDirs.contains(String($0)) } }
        let service = DropPlan.Service(name: plan.name, dir: "", stack: "Static site", builder: "static",
                                       staticDir: dir.isEmpty ? nil : dir, dockerfile: nil, files: list.map(\.path), stripPrefix: "",
                                       rootDir: nil, bytes: list.reduce(0) { $0 + $1.size }, variables: [])
        return DropPlan(name: plan.name, kind: .staticSite, services: [service], compose: nil, composeBuilds: [:],
                        leftOutSecrets: plan.leftOutSecrets, leftOutDirs: plan.leftOutDirs, warnings: [], staticFallback: nil)
    }

    /// What an app is, from its files: the framework when the manifest names one.
    static func stack(_ dir: String, has: (String, String) -> Bool, text: (String) -> String?) -> String {
        let p = { (f: String) in dir.isEmpty ? f : dir + "/" + f }
        if let pkg = text(p("package.json")) {
            let frameworks: [(String, String)] = [("\"next\"", "Next.js"), ("\"nuxt\"", "Nuxt"), ("\"@remix-run/", "Remix"),
                                                  ("\"astro\"", "Astro"), ("\"@sveltejs/kit\"", "SvelteKit"), ("\"@nestjs/core\"", "NestJS"),
                                                  ("\"@angular/core\"", "Angular"), ("\"vite\"", "Vite"), ("\"react-scripts\"", "React"),
                                                  ("\"express\"", "Express"), ("\"fastify\"", "Fastify"), ("\"hono\"", "Hono")]
            if let hit = frameworks.first(where: { pkg.contains($0.0) }) { return hit.1 }
            if has(dir, "bun.lockb") || has(dir, "bun.lock") { return "Bun" }
        }
        if has(dir, "Dockerfile") { return "Dockerfile" }
        if has(dir, "package.json") { return "Node.js" }
        if has(dir, "requirements.txt") || has(dir, "pyproject.toml") {
            let body = (text(p("requirements.txt")) ?? "") + (text(p("pyproject.toml")) ?? "")
            for (needle, name) in [("django", "Django"), ("fastapi", "FastAPI"), ("flask", "Flask")] where body.lowercased().contains(needle) {
                return name
            }
            return "Python"
        }
        if has(dir, "go.mod") { return "Go" }
        if has(dir, "Gemfile") { return (text(p("Gemfile"))?.contains("rails") ?? false) ? "Rails" : "Ruby" }
        if has(dir, "composer.json") { return has(dir, "artisan") ? "Laravel" : "PHP" }
        if has(dir, "Cargo.toml") { return "Rust" }
        if has(dir, "deno.json") { return "Deno" }
        if has(dir, "mix.exs") { return "Elixir" }
        if has(dir, "pom.xml") || has(dir, "build.gradle") { return "Java" }
        return "App"
    }

    /// A service or project name: lowercase letters, digits and dashes.
    static func slug(_ raw: String) -> String {
        let lowered = raw.lowercased().replacingOccurrences(of: ".zip", with: "")
        var out = ""
        for ch in lowered {
            if ch.isLetter && ch.isASCII || ch.isNumber && ch.isASCII { out.append(ch) } else if !out.hasSuffix("-") { out.append("-") }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "app" : String(trimmed.prefix(40))
    }

    private static func merge(_ base: [DropPlan.Variable], _ own: [DropPlan.Variable]) -> [DropPlan.Variable] {
        var out = base.filter { b in !own.contains { $0.key == b.key } }
        out += own
        return out
    }

    private static func secretSummary(_ secrets: [String]) -> [String] {
        let env = secrets.filter { ($0 as NSString).lastPathComponent.lowercased().hasPrefix(".env") }
        let keys = secrets.count - env.count
        var out: [String] = []
        if !env.isEmpty { out.append(env.count == 1 ? env[0] : "\(env.count) .env files") }
        if keys > 0 { out.append(keys == 1 ? "1 private key" : "\(keys) private keys") }
        return out
    }
}

/// The root's ignore files, read as `servera up` reads them: a pattern matches a file's name or its
/// path; negations are not followed.
struct IgnoreRules {
    private var patterns: [String] = []

    init(_ tree: any DropTree) {
        for name in [".serveraignore", ".gitignore", ".dockerignore"] {
            guard tree.entries.contains(where: { $0.path == name }), let data = try? tree.data(name),
                  let body = String(data: data, encoding: .utf8) else { continue }
            for raw in body.split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("!") else { continue }
                patterns.append(line.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            }
        }
    }

    func ignores(_ path: String) -> Bool {
        guard !patterns.isEmpty else { return false }
        let parts = path.split(separator: "/").map(String.init)
        for pattern in patterns {
            // A directory pattern ignores what is under it; a name pattern, any file of that name.
            for (i, part) in parts.enumerated() where Self.match(pattern, part) {
                if i < parts.count - 1 || !pattern.contains("/") { return true }
            }
            if Self.match(pattern, path) { return true }
            if pattern.contains("/"), path.hasPrefix(pattern + "/") { return true }
        }
        return false
    }

    private static func match(_ pattern: String, _ name: String) -> Bool {
        fnmatch(pattern, name, 0) == 0
    }
}

/// KEY=value lines, as a .env file has them.
enum DotEnv {
    static func parse(_ body: String) -> [DropPlan.Variable] {
        var out: [DropPlan.Variable] = []
        for raw in body.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if line.hasPrefix("export ") { line.removeFirst(7) }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
                value = String(value.dropFirst().dropLast())
            } else if let hash = value.range(of: " #") {
                value = value[..<hash.lowerBound].trimmingCharacters(in: .whitespaces)
            }
            guard key.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else { continue }
            out.removeAll { $0.key == key }
            out.append(.init(key: key, value: value))
        }
        return out
    }
}

/// The services of a Compose file that build from a context, read from the file's text: enough of
/// YAML for `services:` and each one's `build:` (a path, or a map with context and dockerfile).
enum ComposeBuilds {
    struct Build: Sendable { let context: String; let dockerfile: String? }

    static func read(_ text: String) -> [String: Build] {
        let lines = text.components(separatedBy: .newlines).map { line -> String in
            // Comments off, tabs as spaces.
            var l = line.replacingOccurrences(of: "\t", with: "  ")
            if let hash = l.range(of: " #") { l = String(l[..<hash.lowerBound]) }
            return l.hasPrefix("#") ? "" : l
        }
        func indent(_ l: String) -> Int { l.prefix { $0 == " " }.count }
        func value(_ l: String) -> String {
            guard let colon = l.firstIndex(of: ":") else { return "" }
            return l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        func key(_ l: String) -> String {
            guard let colon = l.firstIndex(of: ":") else { return "" }
            return l[..<colon].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        var out: [String: Build] = [:]
        guard let start = lines.firstIndex(where: { indent($0) == 0 && key($0) == "services" }) else { return out }
        var i = start + 1
        var serviceIndent: Int?
        while i < lines.count {
            let l = lines[i]
            if l.trimmingCharacters(in: .whitespaces).isEmpty { i += 1; continue }
            let ind = indent(l)
            if ind == 0 { break }
            if serviceIndent == nil { serviceIndent = ind }
            guard ind == serviceIndent else { i += 1; continue }
            let name = key(l)
            // The service's own lines.
            var j = i + 1
            var context: String?
            var dockerfile: String?
            while j < lines.count {
                let s = lines[j]
                if s.trimmingCharacters(in: .whitespaces).isEmpty { j += 1; continue }
                if indent(s) <= ind { break }
                if key(s) == "build" {
                    let v = value(s)
                    let buildIndent = indent(s)
                    if !v.isEmpty {
                        context = v
                    } else {
                        var k = j + 1
                        while k < lines.count, lines[k].trimmingCharacters(in: .whitespaces).isEmpty || indent(lines[k]) > buildIndent {
                            switch key(lines[k]) {
                            case "context": context = value(lines[k])
                            case "dockerfile": dockerfile = value(lines[k])
                            default: break
                            }
                            k += 1
                        }
                        if context == nil { context = "." }
                    }
                }
                j += 1
            }
            if let context, !name.isEmpty { out[name] = Build(context: context, dockerfile: dockerfile) }
            i = j
        }
        return out
    }
}
