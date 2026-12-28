import Foundation

// Every place and setting by its name, and by what else people call it: the dashboard's list
// (web/src/features/search/settings.ts). A name is written as it stands where it leads.

enum SearchSettings {
    /// Something found by its name or by one of the other words for it.
    struct Entry: Sendable {
        let name: String
        let words: String
        /// What it is as good as called.
        let kind: String?
        /// Who has it: everyone, without it.
        let needs: Needs?

        init(_ name: String, _ words: String = "", _ kind: String? = nil, needs: Needs? = nil) {
            (self.name, self.words, self.kind, self.needs) = (name, words, kind, needs)
        }

        /// Whether what it leads to is there for this person.
        func fits(role: String?, twoStep: Bool = false) -> Bool {
            switch needs {
            case .owner: role == "owner"
            case .admin: role == "owner" || role == "admin"
            case .twoStep: twoStep
            case nil: true
            }
        }
    }

    /// An admin of the workspace, its owner, or whoever signs in with a second step.
    enum Needs: Sendable { case admin, owner, twoStep }

    /// The panes of Settings: the pane itself, then what is set in it.
    static let installation: [SettingsPane: [Entry]] = [
        .you: [
            .init("You", "account profile me"),
            .init("Name and picture", "display name rename avatar photo image"),
            .init("Email", "mail address"),
            .init("Email", "change email address"),
            .init("Password", "change password reset password"),
            .init("Two-step sign-in", "2fa two factor mfa totp authenticator otp security"),
            .init("Recovery codes", "two step backup codes", needs: .twoStep),
            .init("Where you are signed in", "sessions browsers devices sign out everywhere"),
            .init("Connect a Phone or Mac", "apps ios iphone ipad android mobile pair qr"),
        ],
        .agents: [
            .init("Agents and Tokens", "ai mcp claude cursor codex copilot gemini windsurf api key access token personal token cli ci script"),
        ],
        .notifications: [
            .init("Notifications", "alerts channel slack discord telegram email webhook notify"),
            .init("Email server", "smtp mail sender"),
        ],
        .backups: [
            .init("Backups", "restore disaster recovery"),
            .init("Copies elsewhere", "off site offsite copy destination s3 sftp r2 b2 minio object storage encrypted"),
            .init("Recovery kit", "recovery key encryption disaster"),
            .init("Servera’s own backup", "control plane database"),
        ],
        .domains: [
            .init("Domains", "domain dns address hostname https certificate tls ssl"),
            .init("Dashboard", "dashboard address panel domain url own domain"),
            .init("New services", "addresses of new services base domain wildcard generated domain apps"),
            .init("Cloudflare", "dns tunnel proxy"),
        ],
        .sources: [
            .init("Sources", "git repositories images"),
            .init("GitHub", "github app organization repositories"),
            .init("Git servers", "gitlab gitea forgejo bitbucket"),
            .init("Container registries", "docker hub ghcr registry private images credentials"),
        ],
        .extensions: [
            .init("Extensions", "plugins addons add-ons integrations apps errors"),
        ],
        .people: [
            .init("People", "users workspace", "team"),
            .init("Members", "team users roles owner admin viewer remove leave"),
            .init("Invite People", "invitations add member", needs: .admin),
            .init("Workspace", "name and picture rename logo icon", needs: .admin),
            .init("Delete Workspace…", "remove workspace", needs: .owner),
        ],
        .administrators: [
            .init("Administrators", "admins superuser root installation servers"),
            .init("Add Administrator…", "make admin promote"),
        ],
        .signIn: [
            .init("Sign-In", "login authentication security"),
            .init("Add Provider", "identity providers sso single sign on oidc saml openid google okta entra azure microsoft keycloak"),
            .init("Passwords", "disable passwords sso only"),
            .init("SCIM", "provisioning directory sync groups"),
        ],
        .activity: [
            .init("Activity Log", "audit log history"),
        ],
        .updates: [
            .init("Updates", "upgrade version release notes changelog about"),
            .init("Update automatically", "auto update automatic upgrades window"),
        ],
        .thisMac: [.init("This Mac", "server home local sleep start at login")],
    ]

    /// What is set in a project's Settings: in a pane, or in a group of General.
    static let project: [(pane: ProjectPane, group: ProjectGroup?, entries: [Entry])] = [
        (.general, nil, [
            .init("Project name", "rename project", "name", needs: .admin),
            .init("Project icon", "logo picture image", needs: .admin),
            .init("Move to workspace", "transfer project", needs: .admin),
            .init("Delete Project…", "remove project danger", "delete", needs: .admin),
        ]),
        (.variables, nil, [
            .init("Shared Variables", "env environment variables secrets config"),
        ]),
        (.general, .environments, [
            .init("Environments", "staging production rename delete environment"),
            .init("Pull request previews", "pr preview environments branches"),
            .init("Build logs on GitHub", "checks pull request public details"),
        ]),
        (.general, .tokens, [
            .init("Tokens", "project access api ci"),
        ]),
        (.general, .webhooks, [
            .init("Webhooks", "events callback http slack discord notify"),
        ]),
    ]

    static let projectPlaces: [ProjectPlace: Entry] = [
        .services: .init("Services", "map canvas"),
        .logs: .init("Logs", "output errors stdout"),
        .health: .init("Health", "metrics observability monitoring usage cpu memory requests traffic latency errors"),
        .settings: .init("Settings", "project preferences configuration"),
    ]

    /// What a service is, as far as its places and settings go.
    struct Kind: Hashable, Sendable {
        var kind: String
        var template = ""
        /// repo, image, code, http, or nothing yet.
        var source = ""
        var standby = false
        /// It runs on a schedule.
        var cron = false
        /// A function that keeps running, asked or not.
        var worker = false
        /// A function that only runs while it is asked.
        var serverless = false
        /// Two versions of it never run side by side.
        var volume = false
        /// There is a build server, or it is set to use one.
        var buildServer = false
    }

    struct ServiceEntry: Sendable {
        /// The part of its settings it is in, and its own row there.
        let section: String
        let entry: Entry
        let row: String?
        let fits: @Sendable (Kind) -> Bool

        init(_ section: String, _ name: String, _ words: String, row: String? = nil, _ fits: @escaping @Sendable (Kind) -> Bool) {
            self.section = section
            entry = Entry(name, words)
            self.row = row
            self.fits = fits
        }
    }

    @Sendable private static func app(_ s: Kind) -> Bool { s.kind != "database" && s.kind != "bucket" }
    @Sendable private static func running(_ s: Kind) -> Bool { s.kind != "bucket" }
    @Sendable private static func database(_ s: Kind) -> Bool { s.kind == "database" && !s.standby }
    @Sendable private static func bucket(_ s: Kind) -> Bool { s.kind == "bucket" }
    /// A function starts its code itself, and a request has none.
    @Sendable private static func started(_ s: Kind) -> Bool { app(s) && s.source != "code" && s.source != "http" }
    @Sendable private static func lasting(_ s: Kind) -> Bool { !s.cron && !s.serverless }
    private static func from(_ source: String) -> @Sendable (Kind) -> Bool { { app($0) && $0.source == source } }
    private static func engine(_ of: String...) -> @Sendable (Kind) -> Bool { { database($0) && of.contains($0.template) } }

    static let service: [ServiceEntry] = [
        .init("general", "Name", "rename service", row: "name", { _ in true }),
        .init("general", "Icon", "logo picture image", row: "icon", app),
        .init("general", "Browser access (CORS)", "cross origin upload signed links", bucket),
        .init("general", "Keys", "access key secret credentials reset rotate s3", bucket),
        .init("source", "Repository", "source git github gitlab repo code connect disconnect", row: "source.repo", from("repo")),
        .init("source", "Image", "source docker container tag digest registry private", row: "source.image", from("image")),
        .init("database", "Image", "docker container tag digest", row: "source.image", database),
        .init("source", "Source", "repository image connect", row: "source", from("")),
        .init("source", "Branch", "git", row: "source.branch", from("repo")),
        .init("source", "Deploy on push", "auto deploy automatic deploys git", row: "source.autoDeploy", from("repo")),
        .init("source", "Wait for checks", "wait for ci checks github actions tests", row: "source.waitForCI", from("repo")),
        .init("source", "Root directory", "monorepo folder path subdirectory", row: "source.rootDir", from("repo")),
        .init("source", "Watch paths", "monorepo ignore glob patterns trigger", row: "source.watchPaths", from("repo")),
        .init("source", "Builder", "dockerfile railpack nixpacks buildpack static site", row: "build.builder", from("repo")),
        .init("source", "Dockerfile path", "docker build file", row: "build.builder", from("repo")),
        .init("source", "Build command", "npm run build compile", row: "build.builder", from("repo")),
        .init("source", "Build on a build server", "builder build node remote builds elsewhere", row: "build.buildServer", { from("repo")($0) && $0.buildServer }),
        .init("source", "Directory to serve", "static site public dist spa single page app index static directory", row: "build.builder", from("repo")),
        .init("source", "Runtime", "bun node python deno go php version", row: "source.runtimeVersion", from("code")),
        .init("source", "Runs", "on request schedule worker mode", row: "source.mode", from("code")),
        .init("source", "Update automatically", "auto update newest image maintenance window patch", row: "source.autoUpdate", from("image")),
        .init("source", "URL", "http request address call ping webhook endpoint", row: "source.request.url", from("http")),
        .init("source", "Method", "http request get post put patch delete", row: "source.request.method", from("http")),
        .init("source", "Headers", "http request authorization token", row: "source.request.headers", from("http")),
        .init("source", "Body", "http request payload data json", row: "source.request.body", from("http")),
        .init("source", "Retries", "http request try again attempts", row: "source.request.retries", from("http")),
        .init("source", "Timeout", "http request seconds", row: "source.request.timeoutSeconds", from("http")),
        .init("database", "Update automatically", "auto update newest image maintenance window patch", row: "source.autoUpdate", database),
        .init("networking", "Domains", "public network custom domain address url hostname https tls ssl certificate dns protect team only rate limit cloudflare proxy expose publish", app),
        .init("networking", "Port", "listen http target port expose", row: "networking.port", app),
        .init("networking", "TCP Proxy", "public port external connect from outside expose", app),
        .init("networking", "Public access", "tcp proxy public port external connect from outside internet tls expose publish", row: "public", database),
        .init("networking", "Private address", "private network internal hostname private dns", row: "private", running),
        .init("deploy", "Start command", "run cmd entrypoint", row: "deploy.startCommand", { started($0) || database($0) }),
        .init("deploy", "Pre-deploy command", "migrate migrations release before deploy", row: "deploy.preDeployCommand", started),
        .init("deploy", "Health check", "healthcheck ready liveness probe zero downtime timeout path", row: "deploy.healthcheckPath", { app($0) && !$0.cron }),
        .init("deploy", "Check pages before going live", "first visitor smoke test held back broken page leaked secret key", row: "deploy.pageCheck", { started($0) && !$0.cron && !$0.volume }),
        .init("deploy", "Cron schedule", "cron job periodic timer every hour", row: "deploy.cronSchedule", app),
        .init("deploy", "Restart policy", "crash always on failure retries", row: "deploy.restartPolicy", { (app($0) || database($0)) && lasting($0) }),
        .init("deploy", "Working directory", "workdir cwd", row: "deploy.workingDir", started),
        .init("deploy", "User", "uid gid run as group", row: "deploy.user", started),
        .init("deploy", "Shared memory", "shm chrome chromium playwright puppeteer", row: "deploy.shmSizeMB", { app($0) && $0.source != "http" }),
        .init("deploy", "Overlap", "zero downtime teardown", row: "deploy.overlapSeconds", { app($0) && !$0.cron }),
        .init("deploy", "Draining", "graceful shutdown sigterm teardown", row: "deploy.drainSeconds", { app($0) && !$0.cron }),
        .init("scale", "Server", "move to another server node host machine", row: "server", running),
        .init("scale", "Scale to zero", "serverless sleep idle cold start concurrency instances", row: "deploy.scale", { $0.source == "code" && !$0.cron && !$0.worker }),
        .init("scale", "Replicas", "scale instances horizontal scaling", row: "deploy.replicas", { app($0) && lasting($0) }),
        .init("scale", "Memory limit", "ram resource limits scale oom gb mb", row: "deploy.resources.memoryMB", running),
        .init("scale", "CPU limit", "vcpu cores processor resource limits scale", row: "deploy.resources.cpus", running),
        .init("scale", "Volume", "disk persistent storage data mount attach", row: "volume", running),
        .init("database", "Password", "reset password rotate credentials", row: "password", database),
        .init("database", "Version", "upgrade major version", row: "version", engine("postgres", "redis", "valkey", "mysql", "mariadb")),
        .init("database", "Standby", "high availability ha replica failover takeover", row: "standby", { $0.kind == "database" && $0.template == "postgres" }),
        .init("database", "Connection pooling", "pgbouncer pooler pool max connections", row: "pooling", engine("postgres")),
        .init("database", "Extensions", "pgvector vector postgis timescaledb pg_cron", row: "extensions", engine("postgres")),
        // The section has a place of its own, Backups.
        .init("backups", "Back up", "backup schedule automatic backups daily hourly", database),
        .init("backups", "Keep for", "keep backups for retention days", database),
        .init("backups", "Point-in-time recovery", "pitr wal archive restore", engine("postgres")),
        .init("backups", "Test a restore", "drill verify check backups", database),
        .init("alerts", "Alerts", "monitor threshold notify", running),
    ]

    /// What else the places of a service or a volume are called.
    static let places: [ServicePlace: String] = [
        .overview: "metrics status usage cpu memory requests address",
        .code: "files editor function source",
        .data: "tables rows query sql browse keys collections",
        .deployments: "history builds releases rollback roll back previous version",
        .backups: "restore point in time recovery pitr snapshot dump",
        .logs: "output errors stdout stderr tail",
        .variables: "env environment variables secrets config",
        .settings: "service configuration options",
    ]

    /// The first place of these shows other things than that of an app.
    static let first: [String: String] = [
        "database": "metrics status usage cpu memory address connect connection string url credentials username user login host",
        "bucket": "endpoint region access key secret credentials connect connection s3 url objects files size",
        "volume": "overview size space full disk",
    ]
    /// What a place is as good as called.
    static let called: [ServicePlace: String] = [.variables: "env", .backups: "restore"]

    /// A volume's settings, all in its last place.
    static let volume: [Entry] = [.init("Mounted at", "mount path folder directory attach"), .init("Server", "move to another server node machine")]
    /// And in its Backups, which a volume of a database does not have.
    static let volumeBackups: [Entry] = [
        .init("Back up", "backup schedule automatic backups daily hourly"),
        .init("Keep for", "keep backups for retention days"),
        .init("While copying", "pause while copying stop service during backup consistent"),
    ]
}
