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
        /// What it reads that has no value here.
        var needed: [Needed] = []
    }

    struct Variable: Sendable, Equatable, Identifiable {
        var id: String { key }
        let key: String
        let value: String
    }

    /// A variable the app says it reads and the folder gives no value for: asked in the plan.
    struct Needed: Sendable, Equatable, Identifiable {
        var id: String { key }
        let key: String
        /// The example's value, shown as a hint, never used as the value.
        let hint: String?
        /// Where it was found: ".env.example", "schema.prisma", "the Compose file".
        let source: String
    }

    /// A database the plan can add for variables that want one (DATABASE_URL, REDIS_URL…).
    struct Database: Sendable, Equatable, Identifiable {
        var id: String { template }
        /// The database template's key and the service's name.
        let template: String
        let name: String
        /// The variable of the database that holds its address.
        let variable: String
        /// What it fills: service id and the variable there.
        let fills: [Fill]

        struct Fill: Sendable, Equatable { let service: String; let key: String }

        /// The value a filled variable takes: a reference to the database's address.
        var reference: String { "${{\(name).\(variable)}}" }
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
    /// The Compose file's variables without a value or a default.
    var composeNeeded: [Needed] = []
    /// Databases offered for the variables that want one.
    var databases: [Database] = []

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
    /// What makes a directory an app: a Dockerfile, or what Railpack builds from (its providers'
    /// own detection rules, railpack.com/languages).
    static let markers = ["Dockerfile", "package.json",
                          "requirements.txt", "pyproject.toml", "Pipfile", "main.py", "app.py", "start.py", "bot.py", "server.py",
                          "go.mod", "go.work", "main.go", "index.php", "composer.json", "Gemfile", "gradlew", "Cargo.toml",
                          "deno.json", "deno.jsonc", "mix.exs", "gleam.toml", "CMakeLists.txt", "meson.build", "start.sh"]
    /// Markers matched by their ending: .NET projects and Maven's pom files.
    static let markerSuffixes = [".csproj"]
    static let markerPrefixes = ["pom."]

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
        var plan = planBase(tree, pruned: pruned)
        Needs.fill(&plan, tree: tree)
        return plan
    }

    private static func planBase(_ tree: any DropTree, pruned: [String] = []) -> DropPlan {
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
        /// What an app is, with the markers only an ending names (.NET, Maven) seen too.
        func label(_ dir: String) -> String {
            let found = stack(dir, has: has, text: text)
            guard found == "App" else { return found }
            let prefix = dir.isEmpty ? "" : dir + "/"
            let own = paths.filter { $0.hasPrefix(prefix) && !$0.dropFirst(prefix.count).contains("/") }.map { String($0.dropFirst(prefix.count)) }
            if own.contains(where: { $0.hasSuffix(".csproj") }) { return ".NET" }
            if own.contains(where: { $0.hasPrefix("pom.") }) { return "Java" }
            return found
        }
        /// A directory Railpack or a Dockerfile builds: one of the markers among its own files.
        func isApp(_ dir: String) -> Bool {
            if markers.contains(where: { has(dir, $0) }) { return true }
            let prefix = dir.isEmpty ? "" : dir + "/"
            return paths.contains { p in
                guard p.hasPrefix(prefix) else { return false }
                let name = String(p.dropFirst(prefix.count))
                guard !name.contains("/") else { return false }
                return markerSuffixes.contains { name.hasSuffix($0) } || markerPrefixes.contains { name.hasPrefix($0) }
            }
        }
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
                services.append(.init(name: service, dir: context, stack: build.dockerfile.map { _ in "Dockerfile" } ?? label(context),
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
            for dir in children.sorted() where isApp(dir) {
                // A package is an app only when it runs: a Dockerfile, or a start script.
                if parent == "packages", !has(dir, "Dockerfile"),
                   !(text(dir + "/package.json")?.contains("\"start\"") ?? false) { continue }
                apps.append(dir)
            }
        }
        if apps.count >= 2 || (apps.count == 1 && !isApp("")) {
            let services = apps.map { dir -> DropPlan.Service in
                let list = workspace ? files.map(\.path) : under(dir)
                let own = variables(dir)
                return .init(name: slug((dir as NSString).lastPathComponent), dir: dir, stack: label(dir),
                             builder: nil, staticDir: nil, dockerfile: nil, files: list,
                             stripPrefix: workspace ? "" : dir + "/", rootDir: workspace ? dir : nil, bytes: bytes(list),
                             variables: merge(rootVariables, own))
            }
            return DropPlan(name: name, kind: .apps, services: services, compose: nil, composeBuilds: [:],
                            leftOutSecrets: secretWords, leftOutDirs: leftDirs.sorted(),
                            warnings: workspace ? ["A workspace: every app is uploaded with the whole folder."] : [], staticFallback: nil)
        }

        // 3. One app at the root.
        if isApp("") {
            let list = files.map(\.path)
            let service = DropPlan.Service(name: name, dir: "", stack: label(""), builder: nil, staticDir: nil,
                                           dockerfile: nil, files: list, stripPrefix: "", rootDir: nil, bytes: bytes(list),
                                           variables: rootVariables)
            return DropPlan(name: name, kind: .app, services: [service], compose: nil, composeBuilds: [:],
                            leftOutSecrets: secretWords, leftOutDirs: leftDirs.sorted(), warnings: [], staticFallback: nil)
        }

        // 4. Static files.
        if let site = ["", "public", "dist", "build", "site", "www", "docs"].first(where: { has($0, "index.html") })
            ?? (has("", "Staticfile") ? "" : nil) {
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
        if ["requirements.txt", "pyproject.toml", "Pipfile", "main.py", "app.py", "start.py", "bot.py", "server.py"].contains(where: { has(dir, $0) }) {
            let body = (text(p("requirements.txt")) ?? "") + (text(p("pyproject.toml")) ?? "")
            for (needle, name) in [("django", "Django"), ("fastapi", "FastAPI"), ("flask", "Flask")] where body.lowercased().contains(needle) {
                return name
            }
            return "Python"
        }
        if has(dir, "go.mod") || has(dir, "go.work") || has(dir, "main.go") { return "Go" }
        if has(dir, "Gemfile") { return (text(p("Gemfile"))?.contains("rails") ?? false) ? "Rails" : "Ruby" }
        if has(dir, "composer.json") || has(dir, "index.php") {
            if has(dir, "artisan") { return "Laravel" }
            if text(p("composer.json"))?.contains("symfony/framework-bundle") ?? false { return "Symfony" }
            return "PHP"
        }
        if has(dir, "Cargo.toml") { return "Rust" }
        if has(dir, "deno.json") || has(dir, "deno.jsonc") { return "Deno" }
        if has(dir, "mix.exs") { return "Elixir" }
        if has(dir, "gleam.toml") { return "Gleam" }
        if has(dir, "gradlew") { return "Java" }
        if has(dir, "CMakeLists.txt") || has(dir, "meson.build") { return "C++" }
        if has(dir, "start.sh") { return "Shell" }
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

/// What the folder's apps read without a value here (ADR 0083): the keys an example .env names
/// that the .env does not give, a Prisma schema's env(), a Compose file's ${VAR} without a
/// default; and the databases that would fill the addresses among them.
enum Needs {
    static let examples = [".env.example", ".env.sample", ".env.template", ".env.dist"]

    static func fill(_ plan: inout DropPlan, tree: any DropTree) {
        let entries = Dictionary(tree.entries.map { ($0.path, $0.size) }, uniquingKeysWith: { a, _ in a })
        func text(_ path: String) -> String? {
            guard let size = entries[path], size < 512 * 1024, let data = try? tree.data(path) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        func join(_ dir: String, _ name: String) -> String { dir.isEmpty ? name : dir + "/" + name }

        if plan.kind == .compose, let compose = plan.compose {
            plan.composeNeeded = composeVariables(compose).map { .init(key: $0, hint: nil, source: "the Compose file") }
            return
        }
        var prismaProvider: [String: String] = [:]
        for i in plan.services.indices {
            let s = plan.services[i]
            let have = Set(s.variables.map(\.key))
            var needed: [DropPlan.Needed] = []
            func add(_ key: String, _ hint: String?, _ source: String) {
                guard !have.contains(key), !needed.contains(where: { $0.key == key }) else { return }
                needed.append(.init(key: key, hint: hint.flatMap { $0.isEmpty ? nil : $0 }, source: source))
            }
            // The app's own example first, then the folder's.
            for dir in Set([s.dir, ""]).sorted(by: { $0.count > $1.count }) {
                for name in examples {
                    guard let body = text(join(dir, name)) else { continue }
                    for v in DotEnv.parse(body) { add(v.key, v.value, name) }
                }
            }
            for dir in Set([s.dir, ""]) {
                for path in [join(dir, "prisma/schema.prisma"), join(dir, "schema.prisma")] {
                    guard let body = text(path) else { continue }
                    for key in matches(#"env\(\s*"([A-Za-z_][A-Za-z0-9_]*)"\s*\)"#, in: body) { add(key, nil, "schema.prisma") }
                    if let provider = matches(#"provider\s*=\s*"(postgresql|postgres|mysql|mongodb|sqlite|sqlserver|cockroachdb)""#, in: body).first {
                        prismaProvider[s.id] = provider
                    }
                }
            }
            plan.services[i].needed = needed
        }

        // Addresses a database can give, one database of each kind for every app that wants it.
        var fills: [String: [DropPlan.Database.Fill]] = [:]
        for s in plan.services {
            for n in s.needed {
                guard let template = database(for: n, prisma: prismaProvider[s.id]) else { continue }
                fills[template, default: []].append(.init(service: s.id, key: n.key))
            }
        }
        let names = ["postgres": ("Postgres", "DATABASE_URL"), "valkey": ("Redis", "REDIS_URL"),
                     "mysql": ("MySQL", "MYSQL_URL"), "mongo": ("MongoDB", "MONGO_URL")]
        plan.databases = fills.keys.sorted().compactMap { template in
            guard let (name, variable) = names[template] else { return nil }
            return DropPlan.Database(template: template, name: name, variable: variable, fills: fills[template] ?? [])
        }
    }

    /// The database a variable asks for, by its name, its example's scheme, or Prisma's provider.
    static func database(for n: DropPlan.Needed, prisma: String?) -> String? {
        let key = n.key.uppercased()
        let hint = (n.hint ?? "").lowercased()
        if key.contains("REDIS") || key.contains("VALKEY") || hint.hasPrefix("redis") { return "valkey" }
        if key.contains("MONGO") || hint.hasPrefix("mongodb") { return "mongo" }
        if key.contains("MYSQL") || hint.hasPrefix("mysql") { return "mysql" }
        let address = key == "DATABASE_URL" || key.hasPrefix("POSTGRES") && key.hasSuffix("URL") || key == "PG_URL"
        guard address || hint.hasPrefix("postgres") else { return nil }
        switch prisma {
        case "mysql"?: return "mysql"
        case "mongodb"?: return "mongo"
        case "sqlite"?, "sqlserver"?: return nil
        default: return "postgres"
        }
    }

    /// A Compose file's ${NAME} and $NAME without a default (${NAME:-x}, ${NAME-x} have one).
    static func composeVariables(_ text: String) -> [String] {
        var out: [String] = []
        for line in text.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            for key in matches(#"\$\{([A-Za-z_][A-Za-z0-9_]*)(?:(:?[-?])[^}]*)?\}"#, in: line, keepingDefaults: true) where !out.contains(key) {
                out.append(key)
            }
            for key in matches(#"(?<![$\\])\$([A-Za-z_][A-Za-z0-9_]*)"#, in: line) where !out.contains(key) {
                out.append(key)
            }
        }
        return out
    }

    /// The first group of every match; with `keepingDefaults`, matches with a default (group 2 is
    /// "-" or ":-") are left out, and those that demand a value ("?", ":?") kept.
    static func matches(_ pattern: String, in text: String, keepingDefaults: Bool = false) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound else { return nil }
            if keepingDefaults, m.numberOfRanges > 2, m.range(at: 2).location != NSNotFound {
                let op = ns.substring(with: m.range(at: 2))
                if op.hasSuffix("-") { return nil }
            }
            return ns.substring(with: m.range(at: 1))
        }
    }
}
