import Foundation

/// The ways to start, in the one order they have everywhere, and what else people call each of them.
enum AddChoice: String, CaseIterable, Sendable {
    case git, folder, prompt, database, template, image, function, cron, bucket, compose, railway, dokploy, empty

    /// At home the last way to start with nothing is a project, in a project it is a service.
    func name(home: Bool) -> String {
        switch self {
        case .git: "Git Repository"
        case .folder: "Folder"
        case .database: "Database"
        case .template: "Template"
        case .image: "Container Image"
        case .function: "Function"
        case .cron: "Cron Job"
        case .bucket: "Bucket"
        case .compose: "Compose File"
        case .railway: "Move from Railway"
        case .dokploy: "Move from Dokploy"
        case .empty: home ? "Empty Project" : "Empty Service"
        case .prompt: "Your AI Agent"
        }
    }

    var words: String {
        switch self {
        case .git: "github gitlab gitea forgejo codeberg repo source code push branch app website static dockerfile nextjs next js react vue svelte astro remix nuxt express django flask fastapi rails laravel spring java rust"
        case .folder: "directory upload zip archive drop drag local computer files website static html project"
        case .database: "db data store"
        case .template: "apps catalogue ready made one click self hosted stack"
        case .image: "docker registry hub ghcr"
        case .function: "serverless lambda edge worker webhook endpoint api code script"
        case .cron: "schedule scheduled task timer periodic nightly hourly"
        case .bucket: "s3 storage object files uploads images minio r2"
        case .compose: "docker yaml yml stack import"
        case .railway, .dokploy: "import migrate migration"
        case .empty: "blank nothing scratch"
        case .prompt: "claude cursor codex copilot gemini windsurf mcp vibe prompt"
        }
    }
}

/// What a text may mean.
enum AddFound: Sendable {
    case repo(AddRepoRef, known: AddRepo?)
    case image(String)
    case compose(content: String?, url: String?, image: String?)
    case choice(AddChoice)
    case database(AddDatabase, version: String?)
    case template(AddTemplate)
    case function(AddRuntime)
    case prompt
}

/// Finds what is meant by what is typed, among everything there is to add
/// (web/src/features/add/find.ts, whose cases tools/add holds this to).
enum AddFind {
    // How well a word fits: the name itself, then how it begins, then a word inside it, then what else
    // it is called, then what is said of it, then what a product of its kind is called elsewhere.
    private static let exact = 900.0
    private static let starts = 800.0
    private static let word = 700.0
    private static let called = 600.0
    private static let about = 500.0
    private static let kin = 420.0
    private static let inside = 400.0
    /// A sentence is work for an agent, unless something here answers most of it.
    private static let sentence = 350.0

    /// Small letters without accents, words apart: "Uptime-Kuma" and "uptime kuma" are one name.
    static func fold(_ text: String) -> String {
        var out = ""
        var gap = false
        for scalar in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: continue
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber:
                if gap, !out.isEmpty { out += " " }
                gap = false
                out.unicodeScalars.append(scalar == "ı" ? "i" : scalar)
            default: gap = true
            }
        }
        return out
    }

    /// Words that say nothing about what is wanted.
    private static let saysNothing = Set((
        "a add alternative an and any app application best build can create deploy for free from get good have host hosted hosting i in install into is it launch lets like make me my need "
            + "new of on open or our place put run self server service set simple site software some something source start system that the this to tool up us use want we where which with your"
    ).components(separatedBy: " "))

    /// The products people know, and how the catalogue speaks of their kind.
    private static let kinds = [
        "1password": "password manager", "airtable": "no code database", "algolia": "search engine", "asana": "project management",
        "auth": "single sign on", "auth0": "single sign on", "authentication": "single sign on", "bitly": "url shortener",
        "chatgpt": "chat with", "commerce": "sales", "clerk": "single sign on", "cms": "publishing", "confluence": "wiki",
        "datadog": "monitoring", "discord": "team chat", "docusign": "sign documents", "dropbox": "files calendars", "ecommerce": "sales",
        "elasticsearch": "search engine", "erp": "sales", "evernote": "notes", "excel": "spreadsheet", "feedly": "feed", "gpt": "chat with",
        "helpdesk": "shared inbox", "heroku": "github", "ifttt": "automation", "intercom": "shared inbox", "jira": "issue tracking",
        "lastpass": "password manager", "launchdarkly": "feature flags", "linear": "project management", "links": "url shortener",
        "login": "single sign on", "looker": "business intelligence", "mailchimp": "newsletters", "medium": "blogs", "miro": "whiteboard",
        "mixpanel": "web analytics", "notion": "wiki", "okta": "single sign on", "pinecone": "vector database", "pingdom": "uptime",
        "plausible": "web analytics", "pocket": "read it later", "posthog": "web analytics", "quickbooks": "invoicing", "scraper": "crawler",
        "scraping": "crawler", "shop": "sales", "shopify": "sales", "slack": "team chat", "spotify": "music", "sso": "single sign on",
        "statuspage": "status pages", "store": "sales", "substack": "newsletters", "supabase": "postgres", "support": "shared inbox",
        "tableau": "business intelligence", "teams": "team chat", "todo": "tasks", "todoist": "tasks", "trello": "kanban", "vercel": "github",
        "weaviate": "vector database", "zapier": "automation", "zendesk": "shared inbox",
    ]

    /// What else each database is called, and what it is.
    private static let databaseWords: [String: (names: String, words: String)] = [
        "postgres": ("postgres pg psql", "sql pgvector postgis timescaledb"),
        "valkey": ("redis valkey", "cache queue key value"),
        "redis": ("redis", "cache queue key value"),
        "mysql": ("mysql", "sql"),
        "mariadb": ("mariadb", "sql mysql"),
        "mongo": ("mongo mongodb", "nosql document"),
    ]
    private static let languages = [
        "bun": "typescript javascript ts js", "node": "nodejs typescript javascript ts js", "python": "py",
        "deno": "typescript javascript ts js", "go": "golang",
    ]
    /// What is said beside a language when a function in it is meant: "python webhook".
    private static let every = AddPattern(#"^\s*every(?:\s+\S*){1,3}$"#, [.caseInsensitive])
    private static let functionWords = "function serverless lambda webhook endpoint api cron script handler code"

    /// Images people run by one word.
    private static let knownImages = Set(
        "nginx caddy httpd traefik haproxy rabbitmq memcached nats eclipse-mosquitto influxdb elasticsearch neo4j couchdb cassandra clickhouse adminer phpmyadmin drupal joomla mediawiki tomcat registry sonarqube vault consul busybox alpine ubuntu debian"
            .components(separatedBy: " "))

    private struct Entry {
        /// What it is called, any of them.
        let names: [String]
        /// What else it is called, or the kind of thing it is.
        var words: String?
        /// What is said of it.
        var about: String?
    }

    /// Where a word begins in a text; a word of one or two letters only counts whole ("go" is not "goals").
    private static func place(of word: String, in text: String?) -> Int? {
        guard let text else { return nil }
        let within = " \(text) "
        let sought = word.count > 2 ? " \(word)" : " \(word.trimmed) "
        guard let range = within.range(of: sought, options: .literal) else { return nil }
        return within.utf16.distance(from: within.startIndex, to: range.lowerBound)
    }

    private static func has(_ text: String?, _ word: String) -> Bool { place(of: word, in: text) != nil }

    /// "blogs" finds "blog", "invoice" finds "invoicing".
    private static func forms(_ word: String) -> [String] {
        [word] + ["s", "e", "es", "ing"].filter { word.hasSuffix($0) && word.count - $0.count > 3 }.map { String(word.dropLast($0.count)) }
    }

    private static func fit(_ word: String, _ e: Entry) -> Double {
        if e.names.contains(word) { return exact }
        if e.names.contains(where: { $0.hasPrefix(word) }) { return starts }
        if e.names.contains(where: { has($0, word) }) { return Self.word }
        let all = forms(word)
        // "docker" is a container image before it is the beginning of "dockerfile".
        if all.contains(where: { has(e.words, $0) }) { return called + (has(e.words, "\(word) ") ? 3 : 0) }
        let within = word.count > 2 && e.names.contains { $0.replacingOccurrences(of: " ", with: "").contains(word) }
        // What stands first in a description is what the thing is for.
        if let said = all.compactMap({ place(of: $0, in: e.about) }).min() { return about - min(60, Double(said) / 2) + (within ? 40 : 0) }
        if let kind = kinds[word], has(e.words, kind) || has(e.about, kind) { return kin - min(10, Double(place(of: kind, in: e.about) ?? 0) / 10) }
        return within ? inside : 0
    }

    /// The words that say what is wanted; all of them, when none does.
    private static func wanted(_ text: String) -> [String] {
        let all = fold(text).split(separator: " ").map(String.init)
        let words = all.filter { $0.count > 1 || all.count == 1 }
        let telling = words.filter { !saysNothing.contains($0) }
        return telling.isEmpty ? words : telling
    }

    private struct Scored<T> {
        let found: T
        var score: Double
        /// It answers only some of what was typed.
        var partly = false

        func lifted(by more: Double) -> Scored { score > 0 ? Scored(found: found, score: score + more, partly: partly) : self }
    }

    /// How well an entry answers what was typed; with `partly`, also when it answers half of a sentence.
    private static func fit<T>(_ found: T, _ whole: String, _ words: [String], _ e: Entry, partly: Bool = false) -> Scored<T> {
        if e.names.contains(whole) { return Scored(found: found, score: exact) }
        let fits = words.map { fit($0, e) }
        let missed = fits.count { $0 == 0 }
        if words.isEmpty || Double(missed) > (partly ? Double(words.count) / 2 : 0) { return Scored(found: found, score: 0) }
        // Of two that answer as much, the one whose name begins so.
        return Scored(found: found, score: fits.reduce(0, +) / Double(words.count) + (e.names.contains { $0.hasPrefix(whole) } ? 1 : 0), partly: missed > 0)
    }

    /// The best first; what answers everything leaves no room for what answers half of it.
    private static func best<T>(_ list: [Scored<T>]) -> [T] {
        let some = list.filter { $0.score > 0 }
        let complete = some.contains { !$0.partly }
        return some.filter { !complete || !$0.partly }.enumerated()
            .sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }
            .map(\.element.found)
    }

    private static let firstSentence = AddPattern(#"^(.*?)(?:;|\. |$)"#, .dotMatchesLineSeparators)
    private static let keepsIn = AddPattern(#",? (?:on|over|with its data in) (?:\w+(?: with \w+)?(?:, | and ))*(?:Postgres|MySQL|MariaDB|MongoDB|SQLite|Redis|Valkey)\b[^,]*$"#)

    /// Its first sentence without where it keeps its data: "blog" finds Ghost, "mysql" does not.
    private static func purpose(_ description: String) -> String {
        keepsIn.replacing(in: firstSentence.first(in: description)?[1] ?? description, with: "")
    }

    // What was folded is kept: the same few hundred descriptions are read with every letter typed.
    private final class Kept: @unchecked Sendable {
        private var entries: [String: Entry] = [:]
        private let lock = NSLock()

        func entry(_ key: String, _ make: () -> Entry) -> Entry {
            if let found = lock.withLock({ entries[key] }) { return found }
            let made = make()
            lock.withLock { entries[key] = made }
            return made
        }
    }
    private static let kept = Kept()

    private static func entry(_ t: AddTemplate) -> Entry {
        // The key of a saved one is an ID, which nobody types.
        kept.entry("template:\(t.key):\(t.name):\(t.description)") { Entry(names: t.saved == nil ? [fold(t.name), fold(t.key)] : [fold(t.name)], words: fold(t.category), about: fold(purpose(t.description))) }
    }
    private static func entry(_ d: AddDatabase) -> Entry {
        kept.entry("database:\(d.key)") {
            Entry(names: [fold(d.name), d.key] + (databaseWords[d.key]?.names.components(separatedBy: " ") ?? []), words: databaseWords[d.key]?.words)
        }
    }
    private static func entry(_ r: AddRepo) -> Entry {
        kept.entry("repo:\(r.fullName):\(r.connection ?? "")") {
            let slash = r.fullName.firstIndex(of: "/") ?? r.fullName.startIndex
            return Entry(names: [fold(String(r.fullName[slash...])), fold(r.fullName)], words: fold("\(r.fullName[..<slash]) \(r.connection ?? "")"))
        }
    }
    private static func entry(_ c: AddChoice, home: Bool) -> Entry { Entry(names: [fold(c.name(home: home))], words: c.words) }

    private static let version = AddPattern(#"(?:^|[\s:@v])(\d+(?:\.\d+)*)"#, .caseInsensitive)
    private static let fromVersion = AddPattern(#"(^|[\s:@])v?\d.*$"#, .caseInsensitive)
    private static let versionAfter = AddPattern(#"[\s@]+v?\d.*$"#, .caseInsensitive)

    /// The versions of a database that answer what was typed: all of them, unless one was named.
    private static func versions(of database: AddDatabase, for text: String) -> [String?] {
        guard let all = database.versions, !all.isEmpty else { return [nil] }
        guard let typed = version.first(in: text)?[1] else { return all }
        let named = all.filter { $0 == typed || $0.hasPrefix("\(typed).") || typed.hasPrefix("\($0).") }
        return named.isEmpty ? all : named
    }

    typealias Version = (database: AddDatabase, version: String?)

    /// The databases a text names, each in the versions it can have; the newest of each when nothing is typed.
    static func databases(_ databases: [AddDatabase], _ text: String) -> [Version] {
        if text.trimmed.isEmpty { return databases.map { ($0, $0.versions?.first) } }
        let name = fold(fromVersion.replacing(in: text, with: ""))
        let scored = databases.map { name.isEmpty ? Scored(found: $0, score: 1) : fit($0, name, name.components(separatedBy: " "), entry($0)) }
        // "mysql" is MySQL; MariaDB, which only speaks like it, is for "sql". Which version is asked of the one named.
        let named = scored.filter { $0.score >= starts }
        if named.isEmpty { return best(scored).map { ($0, $0.versions?.first) } }
        return best(named).flatMap { database in versions(of: database, for: text).map { (database, $0) } }
    }

    private static func byPush(_ repos: [AddRepo]) -> [AddRepo] {
        repos.enumerated().sorted { a, b in
            let (x, y) = (a.element.pushedAt ?? .distantPast, b.element.pushedAt ?? .distantPast)
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
    }

    /// The repositories whose name, or owner and name, has all that was typed; of equals the one pushed to last.
    static func repos(_ repos: [AddRepo], _ text: String) -> [AddRepo] {
        let whole = fold(text)
        let words = whole.split(separator: " ").map(String.init)
        return words.isEmpty ? byPush(repos) : best(byPush(repos).map { fit($0, whole, words, entry($0)) })
    }

    /// The templates that answer a name or a need; all of them when nothing is typed.
    static func templates(_ templates: [AddTemplate], _ text: String) -> [AddTemplate] {
        let words = wanted(text)
        let whole = fold(text)
        return words.isEmpty ? templates : best(templates.map { fit($0, whole, words, entry($0), partly: true) })
    }

    private static func bare(_ repo: String) -> String { AddGit.name(repo).withoutGit.lowercased() }
    /// The repository of a connected account that an address or owner/name means.
    static func known(_ repos: [AddRepo], _ repo: String) -> AddRepo? {
        let sought = bare(repo)
        return repos.first { bare($0.source) == sought }
    }

    private static func found(_ r: AddRepo) -> AddFound { .repo(AddRepoRef(repo: r.source), known: r) }

    /// Every reading of a repository, an image or a file whose shape was recognised.
    private static func byShape(_ meant: [AddMeaning], _ text: String, _ all: AddCatalogue) -> [AddFound] {
        // "postgres:16" is the database, with its backups, before it is an image like any other.
        var asDatabase: [AddFound] = []
        if case .image(let image) = meant[0], !image.contains("/") { asDatabase = databases(all.databases, text).map { .database($0.database, version: $0.version) } }
        // "acme/sh" may be on its way to acme/shop.
        let typed = text.trimmed.lowercased()
        var onTheWay: [AddFound] = []
        if case .repo = meant[0], !typed.contains(":") {
            onTheWay = byPush(all.repos).filter { $0.fullName.lowercased().hasPrefix(typed) && $0.fullName.lowercased() != typed }.map(found)
        }
        let read: [AddFound] = meant.map {
            switch $0 {
            case .repo(let ref): .repo(ref, known: known(all.repos, ref.repo))
            case .image(let image): .image(image)
            case .compose(let content, let url, let image): .compose(content: content, url: url, image: image)
            }
        }
        if case .repo(_, _?) = read[0] { return [read[0]] + onTheWay }
        return asDatabase + onTheWay + read
    }

    /// What a text may mean, the likeliest first: what its shape says, then what has that name, then what
    /// answers the need. The first is what Return does.
    static func find(_ text: String, in all: AddCatalogue, home: Bool) -> [AddFound] {
        if text.trimmed.isEmpty { return [] }
        let meant = AddUnderstand.read(text)
        if !meant.isEmpty { return byShape(meant, text, all) }

        let named = databases(all.databases, text)
        // A database and nothing else: "postgres", "redis 8".
        if let first = named.first, entry(first.database).names.contains(fold(versionAfter.replacing(in: text, with: ""))) {
            return named.map { .database($0.database, version: $0.version) }
        }

        // "every ni", "weekdays at 8", "30 2 * * *": what is said is when.
        if every.fits(text) || (text.trimmed.contains(where: \.isWhitespace) && AddSchedule.read(text) != nil) { return [.choice(.cron)] }

        let whole = fold(text)
        let typed = whole.components(separatedBy: " ")
        // "home-assistant" is one name: all of it counts, and what answers half of it is not meant.
        let image = text.trimmed.lowercased(), oneName = oneWord.fits(image)
        let words = oneName ? typed : wanted(text)
        var scored: [Scored<AddFound>] = AddChoice.allCases.map { fit(.choice($0), whole, words, entry($0, home: home)).lifted(by: 2) }
        scored += all.templates.map { fit(.template($0), whole, words, entry($0), partly: !oneName).lifted(by: 1) }
        scored += named.map { Scored(found: .database($0.database, version: $0.version), score: called + 1) }
        scored += all.runtimes.map { Scored(found: .function($0), score: function($0, words)) }
        scored += byPush(all.repos).map { fit(found($0), whole, typed, entry($0)) }
        var results = best(scored)
        if results.isEmpty { results = guesses(words, all) }
        // A sentence, or a wish that nothing answers whole, is work for an agent: before what answers half of it.
        if !oneName, typed.count > 3 || (words.count > 1 && !scored.contains { $0.score > 0 && !$0.partly }) {
            let half = words.count > 2 && scored.allSatisfy { $0.score < sentence }
            results.insert(.prompt, at: half ? 0 : results.count)
        }
        if !results.isEmpty { return results }
        // One word nothing here is called: an image, before it is a wish.
        if !oneName { return [.prompt] }
        return knownImages.contains(image) ? [.image(image)] : [.image(image), .prompt]
    }

    private static let oneWord = AddPattern("^[a-z0-9][a-z0-9._-]*$")

    /// Whether the first answer stays the first, whatever repositories there are: what a text is by its
    /// shape or its name does, what only answers to it does not.
    static func isCertain(_ text: String, _ first: AddFound?) -> Bool {
        guard let first else { return false }
        let typed = fold(text)
        return switch first {
        case .template(let t): fold(t.name).hasPrefix(typed) || fold(t.key).hasPrefix(typed)
        case .choice(let c): fold(c.name(home: false)).hasPrefix(typed) || AddSchedule.read(text) != nil
        case .prompt: typed.components(separatedBy: " ").count > 3
        default: true
        }
    }

    /// A function needs its language said; words like "api" beside it only make it surer.
    private static func function(_ r: AddRuntime, _ words: [String]) -> Double {
        let names = [r.key] + (languages[r.key]?.components(separatedBy: " ") ?? [])
        guard let language = words.first(where: { w in names.contains(w) || (w.count > 3 && names.contains { $0.hasPrefix(w) }) }) else { return 0 }
        if words.contains(where: { $0 != language && !names.contains($0) && !has(functionWords, $0) }) { return 0 }
        return r.key == language ? exact : called
    }

    /// For words that found nothing: what is spelled almost so.
    private static func guesses(_ words: [String], _ all: AddCatalogue) -> [AddFound] {
        func near(_ names: [String]) -> Bool {
            words.allSatisfy { w in
                w.count > 3 && names.contains { n in [w.count - 1, w.count, w.count + 1].contains { $0 <= n.count && oneSlip(Array(w), Array(n.prefix($0))) } }
            }
        }
        return all.databases.filter { near(entry($0).names) }.map { .database($0, version: $0.versions?.first) }
            + all.templates.filter { near(entry($0).names) }.map { .template($0) }
            + AddChoice.allCases.filter { near(fold($0.name(home: false)).components(separatedBy: " ")) }.map { .choice($0) }
    }

    /// The same word but for one wrong, missing, doubled or swapped letter.
    private static func oneSlip(_ a: [Character], _ b: [Character]) -> Bool {
        if abs(a.count - b.count) > 1 { return false }
        let same = zip(a, b).prefix { $0 == $1 }.count
        let (x, y) = (a.dropFirst(same), b.dropFirst(same))
        if x.dropFirst().elementsEqual(y.dropFirst()) || x.elementsEqual(y.dropFirst()) || x.dropFirst().elementsEqual(y) { return true }
        return x.count > 1 && y.count > 1 && x.first == y.dropFirst().first && x.dropFirst().first == y.first && x.dropFirst(2).elementsEqual(y.dropFirst(2))
    }

    /// As much as fits beside a name on one line.
    private static let short = 56
    private static let brackets = AddPattern(#" \([^)]*\)"#)
    private static let article = AddPattern("^(?:An?|The) (.)")
    private static let addsOn = AddPattern(#"^(?:a|an|and|as|behind|edited|for|in|on|over|signing|so|synced|that|the|to|where|with)\b"#)
    private static let keepsAt = AddPattern(" (?:on|over) (?:Postgres|MySQL)$")
    private static let cut = AddPattern(" (?:across|as|by|for|in|on|over|that|with) ")

    /// A template's description in the few words that stand beside its name; its category, when there are none.
    static func inShort(_ t: AddTemplate) -> String {
        var said = brackets.replacing(in: purpose(t.description), with: "").components(separatedBy: ":")[0]
        if said.hasSuffix(".") { said.removeLast() }
        if let first = article.first(in: said), let whole = first[0], let letter = first[1] { said = letter.uppercased() + said.dropFirst(whole.count) }
        let parts = said.components(separatedBy: ", ")
        // The first clause with the whole of its list: "Scan, OCR, tag and search …", but not "…, with a form builder".
        let list = parts.dropFirst().prefix { !addsOn.fits($0) }
        let clause = keepsAt.replacing(in: ([parts[0]] + list).joined(separator: ", "), with: "")
        if clause.utf16.count <= short { return clause }
        guard let end = cut.places(in: clause).last(where: { $0 <= short }) else { return t.category }
        return String(clause.utf16.prefix(end)) ?? t.category
    }
}
