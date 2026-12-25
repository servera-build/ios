import Foundation

// What the server makes of a Compose file (POST /compose/preview), and how its parts are called: the
// same words as on the dashboard (features/compose/composeText.ts).

struct ComposePreview: Decodable, Sendable {
    let content: String
    let plan: ComposePlan
    /// Where each service's card will stand on the map.
    let positions: [String: [Double]]?
}

struct ComposePlan: Decodable, Sendable {
    struct Variable: Decodable, Sendable, Identifiable, Hashable {
        let name: String
        var required = true
        var secret: Bool?
        var `default`: String?
        var usedBy: [String]?
        var id: String { name }
    }
    struct Skipped: Decodable, Sendable { let name: String }

    let services: [ComposeService]
    let variables: [Variable]
    let skipped: [Skipped]?
    /// About the file as a whole: its networks, and the x-servera keys the installation does not know.
    var notes: [String]?
}

struct ComposeService: Decodable, Sendable, Identifiable {
    struct Build: Decodable, Sendable { let context: String }
    struct Volume: Decodable, Sendable, Hashable { let path: String; let source: String?; let bind: Bool? }
    struct Note: Decodable, Sendable, Hashable { let what: String; let why: String }
    struct Rewrite: Decodable, Sendable { let variable: String; let from: String }

    let name: String
    let title: String?
    let slug: String
    let image: String
    let build: Build?
    let database: String?
    let version: String?
    var managed: Bool
    /// domain, tcp or nothing.
    var `public`: String
    let port: Int?
    let startCommand: String?
    /// What the command says, for a file that writes it as a list: it runs without a shell.
    let startArgs: [String]?
    let healthcheckPath: String?
    let replicas: Int?
    let cpus: Double?
    let memoryMB: Int?
    let restart: String?
    let user: String?
    let workingDir: String?
    let shmSizeMB: Int?
    let volumes: [Volume]?
    let variables: [String: String]
    let rewrites: [Rewrite]?
    let notCarried: [Note]?
    let uses: [String]?
    var id: String { name }
}

/// What a person decided for one service, over what the file says.
struct ComposeChoice: Encodable, Sendable, Hashable {
    var managed: Bool?
    var `public`: String?
}

struct ComposeRequest: Encodable, Sendable, Hashable {
    var content: String?
    var url: String?
    var values: [String: String] = [:]
    var choices: [String: ComposeChoice] = [:]
    var projectId: UUID?
}

// MARK: - Words

extension ComposeService {
    private static let databases = ["postgres": "PostgreSQL", "mysql": "MySQL", "mariadb": "MariaDB", "redis": "Redis",
                                    "valkey": "Redis (Valkey)", "mongo": "MongoDB"]

    var isBucket: Bool { managed && database == "bucket" }

    /// The name on its card, also when the project already has a service called so: "db" is then "db-2".
    var shownName: String {
        if let title, !title.isEmpty { return title }
        if isBucket { return "Bucket" }
        guard let n = Pattern.first(#"-(\d+)$"#, slug)?[1], !Pattern.has("[^a-z0-9]\(n)$", name, caseless: true) else { return name }
        return slug
    }

    /// What it starts with, as its settings will show it.
    var startLine: String? {
        if let startArgs, !startArgs.isEmpty { return StartCommand.written(startArgs) }
        return startCommand.map { Pattern.replace("^exec ", in: $0, with: "") }
    }

    /// What it becomes: "PostgreSQL 17", "Bucket", or the image it runs.
    var becomes: String {
        if isBucket { return "Bucket" }
        if managed, let database { return [Self.databases[database] ?? database, version ?? ""].filter { !$0.isEmpty }.joined(separator: " ") }
        return image
    }

    /// What its registry said about an image it did not hand over.
    var missingImage: Note? { notCarried?.first { $0.what.hasPrefix("image ") } }

    /// The one line under its name: what a person has to see to, else what it becomes.
    var line: (text: String, warns: Bool) {
        if missingImage != nil { return ("Image not found", true) }
        if build != nil { return ("Needs its repository", true) }
        let left = (notCarried ?? []).filter(\.isMissed)
        if left.count == 1 { return (left[0].short, true) }
        if left.count > 1 { return ("\(left.count) things stay behind", true) }
        return (becomes, false)
    }

    func icon(size: CGFloat) -> ServiceIcon {
        let known = managed ? database : nil
        return ServiceIcon(kind: isBucket ? "bucket" : managed ? "database" : "app", template: known, icon: known,
                           sourceType: build != nil ? "repo" : image.isEmpty ? nil : "image", repo: nil, image: image, size: size)
    }
}

extension ComposeService.Note {
    /// Whether it is missed: a file, a second port, a volume that was shared. The rest (a container's
    /// name, a network) has its answer on Servera.
    var isMissed: Bool {
        Pattern.has(#"^(env_file|extends: |pre_start|port \d|file |directory |command: |the Docker socket|privileged|cap_add|devices|secrets and configs|network_mode: host|volumes_from|volume \S+ shared|user: |working_dir: |the image's entrypoint|x-servera\.|\w+=)"#, what)
            // A directory that gets no volume in its place, or one of settings, which does not fill by itself.
            || (what.hasPrefix("host directory ") && (!isVolume || Pattern.has(" /(etc|usr|docker-entrypoint)", why)))
    }

    /// The host's directory is said with the volume that takes its place.
    var isVolume: Bool { what.hasPrefix("host directory ") && why.hasSuffix(" gets a volume instead") }

    /// It is missed, short enough for a card.
    var short: String {
        if let shared = Pattern.first(#"^volume (\S+) shared "#, what)?[1] { return "\(shared) is not shared" }
        if let key = Pattern.first(#"^(\w+)="#, what)?[1] { return "\(key) needs a new value" }
        if what.hasPrefix("extends: ") { return "What it takes from \(what.dropFirst(9)) stays behind" }
        if what.hasPrefix("command: ") { return "Its command stays behind" }
        if what == "the image's entrypoint" { return "Check its start command" }
        // A file is called what it is called; everything else starts the sentence.
        let file = Pattern.first(#"^(?:file|host directory|directory) .*?([^/]+)/?$"#, what)?[1]
        let name = file ?? Pattern.replace(#"^(user|working_dir): .*"#, in: Pattern.replace("^cap_add: ", in: what, with: ""), with: "$1").sentenceStart
        return "\(name) \(Pattern.has("^(Devices|Secrets)", name) ? "stay" : "stays") behind"
    }
}

extension String {
    /// Starts a sentence; a key of a file stays as it is written there.
    var sentenceStart: String { Pattern.has(#"^(\w*_\w*\b|x-servera\.)"#, self) ? self : prefix(1).uppercased() + dropFirst() }
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}

// MARK: - Values

/// The file's own ${VARIABLES}: which have to be typed, and which are made here (values.ts).
enum ComposeValues {
    /// Words of a name whose secret is handed out by somebody else: a random one would not open anything.
    private static let given = Set(("API ACCESS CLIENT PUBLIC PRIVATE LICENSE LICENCE SSH DEPLOY SITE SMTP MAIL EMAIL IMAP LDAP AWS S3 GCP AZURE GOOGLE GITHUB "
        + "GITLAB GH OPENAI ANTHROPIC HF NPM STRIPE PAYPAL TWILIO SENDGRID MAILGUN RESEND POSTMARK SLACK DISCORD TELEGRAM BOT CLOUDFLARE CF TUNNEL OAUTH "
        + "OAUTH2 OIDC SAML SSO WEBHOOK SENTRY CAPTCHA RECAPTCHA HCAPTCHA TURNSTILE").split(separator: " ").map(String.init))

    /// A secret only the file's own services have to agree on, such as a new database's password: any
    /// random value will do, so Servera makes one instead of asking.
    static func madeHere(_ v: ComposePlan.Variable) -> Bool {
        guard v.secret == true, v.required else { return false }
        let name = v.name.uppercased()
        let words = name.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
        if words.contains(where: given.contains) { return false }
        // A token is somebody else's too, unless its name says it guards this very app.
        return !name.contains("TOKEN") || Pattern.has("(^|_)(ADMIN|INTERNAL|SESSION|JWT|ROOT|RPC|METRICS|SETUP|CSRF|AUTH)(_|$)", name)
    }

    static func randomSecret() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        var random = SystemRandomNumberGenerator()
        return String((0..<32).map { _ in alphabet.randomElement(using: &random)! })
    }

    static func unanswered(_ variables: [ComposePlan.Variable], _ typed: [String: String]) -> [ComposePlan.Variable] {
        variables.filter { $0.required && (typed[$0.name] ?? "").isBlank && !madeHere($0) }
    }

    /// What was typed. A field left empty is no answer: the file's own default stands.
    static func typedOnly(_ typed: [String: String]) -> [String: String] { typed.filter { !$0.value.isBlank } }

    /// What the import is given: what was typed, and a secret for each one that is made here.
    static func answers(_ variables: [ComposePlan.Variable], _ typed: [String: String]) -> [String: String] {
        var out = typedOnly(typed)
        for v in variables where out[v.name] == nil && madeHere(v) { out[v.name] = randomSecret() }
        return out
    }

    /// The address, when the text is one and nothing else: the file is then fetched from it.
    static func link(in text: String) -> String? {
        Pattern.first(#"^\s*(https?://[^\s"'<>]+)\s*$"#, text, caseless: true)?[1]
    }
}

// MARK: - The project's name

extension ComposePlan {
    /// What a new project is called when nobody says: the file's own name for itself, else the folder it
    /// was fetched from, else its first app that visitors reach, by its image when it is only called "web".
    func projectName(content: String, from link: String?) -> String {
        if let own = Pattern.first(##"^name:[ \t]*["']?([^"'#\s$][^"'#\n$]*?)["']?[ \t]*(?:#.*)?$"##, content, lines: true)?[1] { return own }
        if let link, let url = URL(string: link) {
            let folders = url.path(percentEncoded: false).split(separator: "/").map(String.init).dropLast()
            // The nearest folder that says something; on a code host the first is its owner.
            let found = folders.dropFirst(folders.count > 1 ? 1 : 0).last {
                !Pattern.has("^(main|master|develop|trunk|head|blob|raw|refs|heads|tree|docker|compose|deploy|deployment|examples?|self-?host(ed|ing)?|hosting|install|infra|config|src|public|static|files|download)$", $0, caseless: true)
                    && !Pattern.has(#"^v?\d"#, $0)
            }
            if let found { return found }
        }
        // The plan is in the order of the alphabet, the file in the order somebody thought of.
        let file = ComposeLines(content)
        let services = services.map { ($0, file.line(of: "services.\($0.name)") ?? 0) }.sorted { $0.1 < $1.1 }.map(\.0)
        let apps = services.filter { !$0.managed && $0.database == nil }
        guard let app = apps.first(where: { $0.public == "domain" }) ?? apps.first ?? services.first else { return "compose" }
        if let title = app.title, !title.isEmpty { return title }
        let image = app.image.split(separator: "/").last?.split { ":@".contains($0) }.first.map(String.init)
        // Names a service has in any file.
        let any = Pattern.has("^(app|application|web|website|www|site|server|service|main|frontend|backend|api|client)$", app.name, caseless: true)
        return any && app.build == nil ? image ?? app.name : app.name
    }
}

// MARK: - Matching

/// The patterns the dashboard reads the same texts with; each is compiled once.
enum Pattern {
    nonisolated(unsafe) private static let compiled = NSCache<NSString, NSRegularExpression>()

    static func regex(_ pattern: String, caseless: Bool = false, lines: Bool = false) -> NSRegularExpression {
        let key = "\(caseless)\(lines)\(pattern)" as NSString
        if let known = compiled.object(forKey: key) { return known }
        var options: NSRegularExpression.Options = []
        if caseless { options.insert(.caseInsensitive) }
        if lines { options.insert(.anchorsMatchLines) }
        // A pattern written here is right, or the app does not get past its first try.
        let made = try! NSRegularExpression(pattern: pattern, options: options)
        compiled.setObject(made, forKey: key)
        return made
    }

    /// The whole match and its groups; a group that took no part is nil.
    static func first(_ pattern: String, _ text: String, caseless: Bool = false, lines: Bool = false) -> [String?]? {
        let whole = text as NSString
        guard let m = regex(pattern, caseless: caseless, lines: lines).firstMatch(in: text, range: NSRange(location: 0, length: whole.length)) else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? nil : whole.substring(with: m.range(at: $0)) }
    }

    static func has(_ pattern: String, _ text: String, caseless: Bool = false) -> Bool { first(pattern, text, caseless: caseless) != nil }

    static func count(_ pattern: String, _ text: String) -> Int {
        regex(pattern).numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    static func replace(_ pattern: String, in text: String, with: String, caseless: Bool = false) -> String {
        regex(pattern, caseless: caseless).stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: with)
    }
}
