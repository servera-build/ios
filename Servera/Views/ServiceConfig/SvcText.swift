import Foundation

// The dashboard's pure helpers, as the app needs them: .env text (lib/dotenv.ts), variable
// references (lib/references.ts), change sets in words (lib/changes.ts) and pending changes.

/// Something a service saved that waits for its next deploy: the change bars look again at once.
enum SvcEvents {
    static let changed = Notification.Name("SvcPendingChangesChanged")

    @MainActor static func post() { NotificationCenter.default.post(name: changed, object: nil) }
}

// MARK: .env

enum SvcDotenv {
    /// Letters, digits and underscores, not starting with a digit.
    static func isValidKey(_ key: String) -> Bool {
        key.count <= 256 && key.wholeMatch(of: #/[A-Za-z_][A-Za-z0-9_]*/#) != nil
    }

    /// KEY=value lines, with comments, `export`, and single or double quoted values.
    static func parse(_ text: String) -> (values: [String: String], errors: [String]) {
        var values: [String: String] = [:]
        var errors: [String] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            defer { i += 1 }
            var line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            guard let eq = line.firstIndex(of: "="), eq != line.startIndex else {
                errors.append("Line \(i + 1): expected KEY=value")
                continue
            }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            guard isValidKey(key) else {
                errors.append("Line \(i + 1): invalid variable name \"\(key)\"")
                continue
            }
            if let q = value.first, q == "\"" || q == "'" {
                // A quoted value continues over lines until its closing quote.
                var body = String(value.dropFirst())
                while !body.hasSuffix(String(q)), i + 1 < lines.count {
                    i += 1
                    body += "\n" + lines[i]
                }
                guard body.hasSuffix(String(q)) else {
                    errors.append("Line \(i + 1): unterminated quote for \(key)")
                    continue
                }
                value = String(body.dropLast())
                if q == "\"" {
                    value = value.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\"")
                        .replacingOccurrences(of: "\\\\", with: "\\")
                }
            } else if let hash = value.firstMatch(of: #/\s#/#) {
                value = value[..<hash.range.lowerBound].trimmingCharacters(in: .whitespaces)
            }
            values[key] = value
        }
        return (values, errors)
    }

    /// KEY=value lines, quoted where needed so `parse` reads them back the same.
    static func serialize(_ vars: [String: String]) -> String {
        vars.keys.sorted().map { key in
            let v = vars[key] ?? ""
            let needsQuotes = v.contains(where: { $0.isWhitespace || "#\"'\\".contains($0) })
            guard needsQuotes else { return "\(key)=\(v)" }
            let escaped = v.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            return "\(key)=\"\(escaped)\""
        }.joined(separator: "\n")
    }
}

// MARK: References

/// A variable a value can reference: what goes between ${{ and }}.
struct SvcCandidate: Hashable, Sendable {
    enum Kind: Int, Sendable { case own = 0, shared = 1, service = 2, provided = 3 }
    let path: String
    let kind: Kind
    let key: String
    var serviceID: UUID?
}

struct SvcMatch: Hashable, Sendable {
    let candidate: SvcCandidate
    let score: Double
    let hits: [Int]
}

enum SvcRefs {
    /// The server's reference syntax (internal/server/vars.go refRe).
    nonisolated(unsafe) static let pattern = #/\$\{\{\s*(?:([^{}]+?)\.)?([A-Za-z_][A-Za-z0-9_]*)\s*\}\}/#

    /// A value that is one reference and nothing else: its scope (if any) and key.
    static func whole(_ value: String) -> (scope: String?, key: String)? {
        guard let m = value.wholeMatch(of: #/\s*\$\{\{\s*(?:([^{}]+?)\.)?([A-Za-z_][A-Za-z0-9_]*)\s*\}\}\s*/#) else { return nil }
        return (m.1.map { String($0).trimmingCharacters(in: .whitespaces) }, String(m.2))
    }

    /// A secret in a resolved value, hidden: a URL's password, or all but the first few characters.
    static func masked(_ v: String) -> String {
        if v.firstMatch(of: #/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//#) != nil {
            return v.replacing(#/(:\/\/[^:\/@]*:)[^@]*@/#) { "\($0.1)•••@" }
        }
        return v.count > 6 ? "\(v.prefix(4))•••" : "•••"
    }

    /// The references a value can use: the service's own (and Servera's) as KEY, the shared ones,
    /// and every other service's by name, or by slug when the name cannot be written or is not unique.
    static func candidates(_ refs: SvcReferences, selfID: UUID?) -> [SvcCandidate] {
        var out: [SvcCandidate] = []
        if let me = refs.services.first(where: { $0.id == selfID }) {
            out += me.own.map { SvcCandidate(path: $0, kind: .own, key: $0) }
            out += me.provided.map { SvcCandidate(path: $0, kind: .provided, key: $0) }
        }
        out += refs.shared.map { SvcCandidate(path: "shared.\($0)", kind: .shared, key: $0) }
        var names: [String: Int] = [:]
        for s in refs.services { names[s.name.lowercased(), default: 0] += 1 }
        for s in refs.services where s.id != selfID {
            let writable = s.name.wholeMatch(of: #/[^{}.]+/#) != nil && names[s.name.lowercased()] == 1 && s.name.lowercased() != "shared"
            let scope = writable ? s.name : s.slug
            for key in s.own + s.provided { out.append(SvcCandidate(path: "\(scope).\(key)", kind: .service, key: key, serviceID: s.id)) }
        }
        return out
    }

    /// The reference being typed before the caret: where its "$" is and what was typed after "${{".
    static func atCaret(_ text: String, caret: String.Index) -> (start: String.Index, query: String)? {
        let before = text[..<caret]
        guard let dollar = before.lastIndex(of: "$") else { return nil }
        let typed = String(before[dollar...])
        guard let m = typed.wholeMatch(of: #/\$(?:\{(?:\{\s*([^{}\s]*))?)?/#) else { return nil }
        return (dollar, m.1.map(String.init) ?? "")
    }

    /// The text with ${{path}} in place of what was typed from start to the caret, and the caret after it.
    static func insert(_ text: String, start: String.Index, caret: String.Index, path: String) -> (text: String, caret: Int) {
        var after = String(text[caret...])
        if let closing = after.prefixMatch(of: #/\s*\}\}/#) { after.removeSubrange(closing.range) }
        let ref = "${{\(path)}}"
        let head = String(text[..<start]) + ref
        return (head + after, head.count)
    }

    private static func boundary(_ s: [Character], _ i: Int) -> Bool {
        i == 0 || s[i - 1] == "." || s[i - 1] == "_" || (s[i - 1].isLowercase && s[i].isUppercase)
    }

    /// Every query character in order, case-insensitive; word starts and runs score higher.
    static func fuzzy(_ query: String, _ path: String) -> (score: Double, hits: [Int])? {
        if query.isEmpty { return (0, []) }
        let q = Array(query.lowercased())
        let original = Array(path)
        let p = Array(path.lowercased())
        guard original.count == p.count else { return path.lowercased().contains(query.lowercased()) ? (1, []) : nil }
        var best: (score: Double, hits: [Int])?
        for from in p.indices where p[from] == q[0] {
            var hits: [Int] = []
            var i = from
            for ch in q {
                var at = -1
                var j = i
                while j < p.count {
                    if p[j] == ch, boundary(original, j) || (!hits.isEmpty && j == hits.last! + 1) { at = j; break }
                    j += 1
                }
                if at < 0 { at = p[i...].firstIndex(of: ch) ?? -1 }
                if at < 0 { hits = []; break }
                hits.append(at)
                i = at + 1
                if i > p.count { break }
            }
            guard hits.count == q.count else { continue }
            var score = 0.0
            for (n, h) in hits.enumerated() {
                score += 1
                if boundary(original, h) { score += 8 }
                if n > 0, h == hits[n - 1] + 1 { score += 5 }
            }
            score -= Double(hits[0]) * 0.5
            score -= Double(p.count - q.count) * 0.05
            if p.starts(with: q) { score += 20 }
            if best == nil || score > best!.score { best = (score, hits) }
        }
        return best
    }

    /// The candidates that match, best first; a query naming a service matches all its variables alike.
    static func rank(_ query: String, _ candidates: [SvcCandidate]) -> [SvcMatch] {
        var out: [SvcMatch] = []
        for c in candidates {
            let dot = c.path.firstIndex(of: ".")
            let scoped = dot.flatMap { dot in query.contains(".") ? nil : fuzzy(query, String(c.path[..<dot])) }
            if let scoped, !query.isEmpty {
                out.append(SvcMatch(candidate: c, score: scoped.score + 30, hits: scoped.hits))
            } else if let m = fuzzy(query, c.path) {
                out.append(SvcMatch(candidate: c, score: m.score, hits: m.hits))
            }
        }
        return out.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.candidate.kind != $1.candidate.kind { return $0.candidate.kind.rawValue < $1.candidate.kind.rawValue }
            return $0.candidate.path < $1.candidate.path
        }
    }

    /// A value in pieces: plain text and references, each reference with whether it points at something known.
    static func split(_ value: String, known: Set<String>?) -> [(text: String, ref: Bool, known: Bool)] {
        var out: [(String, Bool, Bool)] = []
        var last = value.startIndex
        for m in value.matches(of: pattern) {
            if m.range.lowerBound > last { out.append((String(value[last..<m.range.lowerBound]), false, true)) }
            let path = (m.1.map { "\(String($0).trimmingCharacters(in: .whitespaces))." } ?? "") + m.2
            out.append((String(value[m.range]), true, known.map { $0.contains(path.lowercased()) } ?? true))
            last = m.range.upperBound
        }
        if last < value.endIndex { out.append((String(value[last...]), false, true)) }
        return out
    }
}

// MARK: Changes in words

enum SvcChangeWords {
    /// Settings sections as the change bar names them.
    static let sections = [
        "source": "Source", "build": "Build", "deploy": "Deploy", "networking": "Networking",
        "database": "Extensions loaded at start", "backup": "Point-in-time recovery",
    ]

    private static let labels = [
        "source.type": "Source", "source.repo": "Repository", "source.branch": "Branch", "source.rootDir": "Root directory",
        "source.watchPaths": "Watch paths", "source.autoDeploy": "Deploy on push", "source.waitForCI": "Wait for CI",
        "source.image": "Image", "build.builder": "Builder", "build.dockerfilePath": "Dockerfile path",
        "build.buildCommand": "Build command", "build.staticDir": "Static directory", "build.spaFallback": "Single-page app fallback",
        "deploy.startCommand": "Start command", "deploy.preDeployCommand": "Pre-deploy command",
        "deploy.healthcheckPath": "Healthcheck path", "deploy.healthcheckTimeout": "Healthcheck timeout",
        "deploy.healthcheckCommand": "Healthcheck command", "deploy.liveness": "Keep checking",
        "deploy.restartPolicy": "Restart policy", "deploy.maxRestarts": "Maximum restarts", "deploy.replicas": "Replicas",
        "deploy.cronSchedule": "Cron schedule", "deploy.resources.cpus": "CPU limit", "deploy.resources.memoryMB": "Memory limit",
        "deploy.drainSeconds": "Draining", "deploy.overlapSeconds": "Overlap", "networking.port": "Port",
        "networking.aliases": "Private names",
    ]

    private static let units = [
        "deploy.healthcheckTimeout": "s", "deploy.drainSeconds": "s", "deploy.overlapSeconds": "s",
        "deploy.resources.memoryMB": " MB", "deploy.resources.cpus": " vCPU",
    ]

    private static let switches: Set<String> = ["source.autoDeploy", "source.waitForCI", "build.spaFallback", "deploy.liveness"]

    static func label(_ path: String) -> String { labels[path] ?? path }

    /// A setting's value in words; nil when it is not set.
    static func value(_ path: String, _ v: JSONValue?) -> String? {
        if switches.contains(path) { return v == .bool(true) ? "on" : "off" }
        switch v ?? .null {
        case .null: return nil
        case .string(let s): return s.isEmpty ? nil : s
        case .bool(let b): return b ? "on" : "off"
        case .number(let n):
            let text = n == n.rounded() ? String(Int(n)) : String(n)
            return text + (units[path] ?? "")
        case .array(let a): return a.map { $0.string ?? "\($0)" }.joined(separator: ", ")
        case .object:
            let data = (try? JSONEncoder().encode(v)) ?? Data()
            return String(data: data, encoding: .utf8)
        }
    }

    /// How many changes, each setting and variable once (sections without fields count once).
    static func count(_ c: SvcServiceChanges) -> Int {
        c.fieldList.count + c.sections.filter { $0 == "database" || $0 == "backup" }.count + c.ownList.count + c.sharedList.count
    }

    static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
}

// MARK: Settings

/// Drops empty or inactive form fields and keeps the rest of a config (normalize.ts).
func svcNormalize(_ input: JSONValue) -> JSONValue {
    var c = input
    func str(_ path: String) -> JSONValue {
        let s = c[path].string ?? ""
        return s.trimmingCharacters(in: .whitespaces).isEmpty ? .null : .string(s)
    }
    func positive(_ path: String) -> JSONValue {
        if let n = c[path].double, n != 0 { return .number(n) }
        return .null
    }
    let isRepo = c["source.type"].string == "repo"
    let autoDeploy = c["source.autoDeploy"]
    c["source.repo"] = isRepo ? str("source.repo") : .null
    c["source.branch"] = isRepo ? str("source.branch") : .null
    c["source.rootDir"] = isRepo ? str("source.rootDir") : .null
    c["source.watchPaths"] = isRepo && !(c["source.watchPaths"].array ?? []).isEmpty ? c["source.watchPaths"] : .null
    c["source.image"] = isRepo ? .null : str("source.image")
    c["source.autoDeploy"] = isRepo ? autoDeploy : .bool(false)
    c["source.waitForCI"] = isRepo && autoDeploy == .bool(true) && c["source.waitForCI"] == .bool(true) ? .bool(true) : .null
    let builder = c["build.builder"].string ?? ""
    c["build.builder"] = isRepo && !builder.isEmpty ? .string(builder) : .null
    c["build.dockerfilePath"] = isRepo ? str("build.dockerfilePath") : .null
    c["build.buildCommand"] = isRepo ? str("build.buildCommand") : .null
    c["build.staticDir"] = isRepo && builder == "static" ? str("build.staticDir") : .null
    c["build.spaFallback"] = isRepo && builder == "static" && c["build.spaFallback"] == .bool(true) ? .bool(true) : .null
    c["deploy.startCommand"] = str("deploy.startCommand")
    c["deploy.preDeployCommand"] = str("deploy.preDeployCommand")
    let hasPath = !(c["deploy.healthcheckPath"].string ?? "").isEmpty
    c["deploy.healthcheckPath"] = str("deploy.healthcheckPath")
    c["deploy.healthcheckTimeout"] = hasPath ? positive("deploy.healthcheckTimeout") : .null
    c["deploy.cronSchedule"] = str("deploy.cronSchedule")
    if (c["deploy.restartPolicy"].string ?? "").isEmpty { c["deploy.restartPolicy"] = .null }
    c["deploy.resources.cpus"] = positive("deploy.resources.cpus")
    c["deploy.resources.memoryMB"] = positive("deploy.resources.memoryMB")
    if c["deploy.resources"].isNull { c["deploy.resources"] = .object([:]) }
    c["networking.port"] = positive("networking.port")
    if c["networking"].isNull { c["networking"] = .object([:]) }
    c["backup.schedule"] = str("backup.schedule")
    c["backup.retentionDays"] = positive("backup.retentionDays")
    if c["backup"].isNull { c["backup"] = .object([:]) }
    if c["build"].isNull { c["build"] = .object([:]) }
    return c
}

/// Common schedules, offered wherever a cron schedule is set (UTC).
let svcCronPresets: [(String, String)] = [
    ("Every 15 minutes", "*/15 * * * *"), ("Hourly", "0 * * * *"), ("Daily at 03:00", "0 3 * * *"), ("Weekly", "0 3 * * 1"),
]

/// Backup schedules in words (lib/backupSchedule.ts).
let svcBackupPresets: [(id: String, label: String, cron: String)] = [
    ("daily", "Every day", "17 3 * * *"), ("six-hours", "Every 6 hours", "17 */6 * * *"),
    ("hourly", "Every hour", "17 * * * *"), ("off", "Off", ""),
]

func svcBackupPreset(_ cron: String?) -> String {
    svcBackupPresets.first { $0.cron == (cron ?? "").trimmingCharacters(in: .whitespaces) }?.id ?? "custom"
}

func svcDescribeBackup(_ cron: String?) -> String {
    svcBackupPresets.first { $0.cron == (cron ?? "").trimmingCharacters(in: .whitespaces) }.map { $0.label.lowercased() } ?? "on \(cron ?? "")"
}

/// A domain's state in words (lib/domainState.ts): only "live" is the good state.
func svcDomainState(_ d: SvcDomain) -> (label: String, tone: SvcTone) {
    svcDNSState(d.dns?.state, provider: d.dns?.provider)
}

/// The same, from a DNS state and the provider it points to (dnsState).
func svcDNSState(_ state: String?, provider: String?) -> (label: String, tone: SvcTone) {
    switch state {
    case "live": ("Live", .success)
    case "local": ("Local", .neutral)
    case "ready": ("Waiting for certificate", .warning)
    case "proxied": ("Behind Cloudflare proxy", .warning)
    case "elsewhere": (provider.map { "Points to \($0)" } ?? "Points elsewhere", .warning)
    case "missing": ("No DNS record", .warning)
    case "error": ("Check failed", .danger)
    default: ("Checking…", .neutral)
    }
}

enum SvcTone { case success, warning, danger, neutral }

/// The windows a domain's rate limit is set in (lib/rateLimit.ts).
let svcRateWindows: [(seconds: Int, label: String, short: String)] = [(1, "second", "s"), (60, "minute", "min"), (3600, "hour", "h")]

func svcRateLabel(_ rl: SvcRateLimit) -> String {
    let w = svcRateWindows.first { $0.seconds == rl.windowSeconds }
    return "\(rl.requests.formatted())/\(w?.short ?? "\(rl.windowSeconds)s")"
}

/// A repository as the dashboard names it (lib/github.ts).
enum SvcRepo {
    static func name(_ repo: String?) -> String {
        var r = (repo ?? "").trimmingCharacters(in: .whitespaces)
        while r.hasSuffix("/") { r.removeLast() }
        if let m = r.prefixMatch(of: #/(?i)https:\/\/(www\.)?github\.com\//#) {
            r = String(r[m.range.upperBound...])
            if r.hasSuffix(".git") { r.removeLast(4) }
        }
        return r
    }

    static func isRef(_ repo: String?) -> Bool {
        let r = name(repo)
        return r.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9-]{0,38}\/[A-Za-z0-9._-]{1,100}/#) != nil
            || r.wholeMatch(of: #/https?:\/\/[^\/\s?#]+\/[^\s?#]+\/[^\s?#]+/#) != nil
    }

    static func label(_ repo: String?) -> String {
        var r = name(repo).replacing(#/^https?:\/\//#, with: "")
        if r.hasSuffix(".git") { r.removeLast(4) }
        return r
    }

    static func isGitHub(_ repo: String?) -> Bool {
        name(repo).wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9-]{0,38}\/[A-Za-z0-9._-]{1,100}/#) != nil
    }

    static func url(_ repo: String?) -> URL? {
        let r = name(repo)
        return isGitHub(r) ? URL(string: "https://github.com/\(r)") : URL(string: r.hasSuffix(".git") ? String(r.dropLast(4)) : r)
    }
}

/// Which saved registry credentials pull an image (lib/registries.ts): the longest registry prefix.
func svcCredential(_ creds: [SvcRegistries.Credential], for ref: String) -> SvcRegistries.Credential? {
    var name = ref.trimmingCharacters(in: .whitespaces).lowercased()
    guard !name.isEmpty else { return nil }
    name = String(name.split(separator: "@").first ?? "")
    if let colon = name.lastIndex(of: ":"), colon > (name.lastIndex(of: "/") ?? name.startIndex) || !name.contains("/") {
        name = String(name[..<colon])
    }
    var parts = name.split(separator: "/").map(String.init)
    var domain = "docker.io"
    if parts.count > 1, parts[0].contains(".") || parts[0].contains(":") || parts[0] == "localhost" {
        domain = parts.removeFirst()
    }
    var path = parts.joined(separator: "/")
    if ["index.docker.io", "registry-1.docker.io", "registry.hub.docker.com"].contains(domain) { domain = "docker.io" }
    if domain == "docker.io", !path.contains("/") { path = "library/" + path }
    guard !path.isEmpty else { return nil }
    let repo = "\(domain)/\(path)"
    return creds.filter { repo == $0.registry || repo.hasPrefix($0.registry + "/") }.max { $0.registry.count < $1.registry.count }
}

/// "sha256:bed062421302": a digest as people read it.
func svcShortDigest(_ d: String?) -> String {
    guard let d, !d.isEmpty else { return "" }
    let parts = d.split(separator: ":", maxSplits: 1)
    guard parts.count == 2, parts[1].count > 12 else { return d }
    return "\(parts[0]):\(parts[1].prefix(12))"
}

/// An update window's days, Monday first; the values are the server's (0 is Sunday).
let svcDays: [(Int, String, String)] = [
    (1, "M", "Monday"), (2, "T", "Tuesday"), (3, "W", "Wednesday"), (4, "T", "Thursday"), (5, "F", "Friday"),
    (6, "S", "Saturday"), (0, "S", "Sunday"),
]

func svcHour(_ h: Int) -> String { String(format: "%02d:00", h) }

/// "05:00–08:00 your time", when the device's clock differs from UTC.
func svcLocalHint(start: Int, end: Int) -> String? {
    let offset = Double(TimeZone.current.secondsFromGMT()) / 3600
    guard offset != 0 else { return nil }
    func at(_ h: Int) -> String {
        let local = (Double(h) + offset).truncatingRemainder(dividingBy: 24)
        let l = local < 0 ? local + 24 : local
        return l == l.rounded() ? svcHour(Int(l)) : String(format: "%02d:%02d", Int(l), Int(((l - l.rounded(.down)) * 60).rounded()))
    }
    return "\(at(start))–\(at(end)) your time"
}

/// When an update window opens next: "now", or "Wednesday 02:00 UTC".
func svcNextWindow(start: Int, end: Int, days: [Int], now: Date = .now) -> String {
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    for i in 0..<(8 * 24) {
        let t = now.addingTimeInterval(Double(i) * 3600)
        let h = utc.component(.hour, from: t)
        let weekday = utc.component(.weekday, from: t) - 1
        let day = start > end && h < end ? (weekday + 6) % 7 : weekday
        let inHours = start == end ? true : start < end ? (h >= start && h < end) : (h >= start || h < end)
        if inHours, days.isEmpty || days.contains(day) {
            return i == 0 ? "now" : "\(svcDays.first { $0.0 == weekday }?.2 ?? "") \(svcHour(h)) UTC"
        }
    }
    return "never"
}
