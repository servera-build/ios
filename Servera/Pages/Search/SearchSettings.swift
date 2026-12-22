import Foundation

// Every place and setting by its name, and by what else people call it: the dashboard's list
// (web/src/features/search/settings.ts). A name is written as it stands where it leads.

enum SearchSettings {
    /// Something found by its name or by one of the other words for it.
    struct Entry: Sendable {
        let name: String
        let words: String

        init(_ name: String, _ words: String = "") {
            self.name = name
            self.words = words
        }
    }

    /// The panes of Settings: the pane itself, then what is set in it.
    static let installation: [SettingsPane: [Entry]] = [
        .you: [
            .init("You", "account profile me"),
            .init("Name and picture", "display name rename avatar photo image"),
            .init("Email", "mail address"),
            .init("Password", "change password reset password"),
            .init("Two-Step Sign-In", "2fa two factor mfa totp authenticator otp security"),
            .init("Recovery codes", "two step backup codes"),
            .init("Where you are signed in", "sessions browsers devices sign out everywhere"),
            .init("Connect iPhone or Mac", "apps ios ipad mobile phone pair qr"),
        ],
        .agents: [
            .init("Agents and Tokens", "ai mcp claude cursor codex copilot gemini windsurf api key access token personal token cli ci script"),
        ],
        .notifications: [
            .init("Notifications", "alerts channel slack discord telegram email webhook notify"),
            .init("Email Server", "smtp mail sender"),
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
            .init("New Services", "addresses of new services base domain wildcard generated domain apps"),
            .init("Cloudflare", "dns tunnel proxy"),
        ],
        .sources: [
            .init("Sources", "git repositories images"),
            .init("GitHub", "github app organization repositories"),
            .init("Git servers", "gitlab gitea forgejo bitbucket"),
            .init("Registries", "docker hub ghcr container registry private images credentials"),
        ],
        .people: [
            .init("People", "team users workspace"),
            .init("Members", "team users roles owner admin viewer remove leave"),
            .init("Invitations", "invite people add member"),
            .init("Workspace name and picture", "rename workspace logo icon"),
            .init("Delete workspace", "remove workspace"),
        ],
        .signIn: [
            .init("Sign-In", "login authentication security"),
            .init("Identity providers", "sso single sign on oidc saml openid google okta entra azure microsoft keycloak"),
            .init("Passwords", "disable passwords sso only"),
            .init("SCIM", "provisioning directory sync groups"),
        ],
        .activity: [
            .init("Activity Log", "audit log history"),
        ],
        .updates: [
            .init("Updates", "upgrade version release notes changelog"),
            .init("Update automatically", "auto update automatic upgrades window"),
        ],
        .thisMac: [.init("This Mac", "server home local sleep start at login")],
    ]

    /// What is set in a pane of a project's Settings. The first of a pane is the pane itself, but for General.
    static let project: [ProjectPane: [Entry]] = [
        .general: [
            .init("Project name", "rename project"),
            .init("Project picture", "logo icon image"),
            .init("Move to workspace", "transfer project"),
            .init("Delete project", "remove project danger"),
        ],
        .variables: [
            .init("Shared Variables", "env environment variables secrets config"),
        ],
        .environments: [
            .init("Environments", "staging production rename delete environment"),
            .init("Pull request previews", "pr preview environments branches"),
            .init("Build logs on GitHub", "checks pull request public details"),
        ],
        .access: [
            .init("Access", "project tokens ci"),
        ],
        .webhooks: [
            .init("Webhooks", "events callback http slack discord notify"),
        ],
    ]

    static let projectPlaces: [ProjectPlace: Entry] = [
        .services: .init("Services", "map canvas"),
        .logs: .init("Logs", "output errors stdout"),
        .health: .init("Health", "metrics observability monitoring usage cpu memory requests traffic latency errors"),
        .settings: .init("Settings", "preferences configuration"),
    ]

    /// What a service is, as far as its places and settings go.
    struct Kind: Sendable {
        var kind: String
        var template = ""
        /// repo, image, code, or nothing yet.
        var source = ""
        var standby = false
    }

    struct ServiceEntry: Sendable {
        /// The part of its settings it is in.
        let section: String
        let entry: Entry
        let fits: @Sendable (Kind) -> Bool

        init(_ section: String, _ name: String, _ words: String, _ fits: @escaping @Sendable (Kind) -> Bool) {
            self.section = section
            entry = Entry(name, words)
            self.fits = fits
        }
    }

    @Sendable private static func app(_ s: Kind) -> Bool { s.kind != "database" && s.kind != "bucket" }
    @Sendable private static func running(_ s: Kind) -> Bool { s.kind != "bucket" }
    @Sendable private static func database(_ s: Kind) -> Bool { s.kind == "database" && !s.standby }
    private static func from(_ source: String) -> @Sendable (Kind) -> Bool { { app($0) && $0.source == source } }
    private static func engine(_ of: String...) -> @Sendable (Kind) -> Bool { { database($0) && of.contains($0.template) } }

    static let service: [ServiceEntry] = [
        .init("general", "Name", "rename service", { _ in true }),
        .init("general", "Icon", "logo picture image", app),
        .init("source", "Repository", "source git github gitlab repo code connect disconnect", from("repo")),
        .init("source", "Image", "source docker container tag digest registry private", from("image")),
        .init("database", "Image", "docker container tag digest", database),
        .init("source", "Source", "repository image connect", from("")),
        .init("source", "Branch", "git", from("repo")),
        .init("source", "Deploy on push", "auto deploy automatic deploys git", from("repo")),
        .init("source", "Wait for CI", "wait for ci checks github actions tests", from("repo")),
        .init("source", "Root directory", "monorepo folder path subdirectory", from("repo")),
        .init("source", "Watch paths", "monorepo ignore glob patterns trigger", from("repo")),
        .init("source", "Builder", "dockerfile railpack nixpacks buildpack static site", from("repo")),
        .init("source", "Dockerfile path", "docker build file", from("repo")),
        .init("source", "Build command", "npm run build compile", from("repo")),
        .init("source", "Static directory", "static site public dist spa single page app index directory to serve", from("repo")),
        .init("source", "Runtime", "bun node python deno go php version", from("code")),
        .init("source", "Runs", "on request schedule worker mode", from("code")),
        .init("source", "Update automatically", "auto update newest image maintenance window patch", from("image")),
        .init("database", "Update automatically", "auto update newest image maintenance window patch", database),
        .init("networking", "Domains", "public network custom domain address url hostname https tls ssl certificate dns protect team only rate limit cloudflare proxy", app),
        .init("networking", "Port", "listen http target port", app),
        .init("networking", "TCP proxy", "public port external connect from outside", app),
        .init("networking", "Public access", "tcp proxy public port external connect from outside internet tls", database),
        .init("networking", "Private address", "private network internal hostname private dns", running),
        .init("deploy", "Start command", "run cmd entrypoint", app),
        .init("deploy", "Pre-deploy command", "migrate migrations release before deploy", app),
        .init("deploy", "Health check", "healthcheck ready liveness probe zero downtime timeout path", app),
        .init("deploy", "Cron schedule", "cron job periodic timer every hour", app),
        .init("deploy", "Restart policy", "crash always on failure retries", running),
        .init("deploy", "Working directory", "workdir cwd", app),
        .init("deploy", "User", "uid gid run as group", app),
        .init("deploy", "Shared memory", "shm chrome chromium playwright puppeteer", app),
        .init("deploy", "Overlap", "zero downtime teardown", app),
        .init("deploy", "Draining", "graceful shutdown sigterm teardown", app),
        .init("scale", "Server", "move to another server node host machine", running),
        .init("scale", "Scale to zero", "serverless sleep idle cold start concurrency instances", from("code")),
        .init("scale", "Replicas", "instances horizontal scaling", app),
        .init("scale", "Memory limit", "ram resource limits scale oom gb mb", running),
        .init("scale", "CPU limit", "vcpu cores processor resource limits scale", running),
        .init("storage", "Volume", "disk persistent storage data mount attach", running),
        .init("database", "Connection", "credentials connection string url username user login host", { $0.kind == "database" }),
        .init("database", "Password", "reset password rotate credentials", database),
        .init("database", "Version", "upgrade major version", engine("postgres", "redis", "valkey", "mysql", "mariadb")),
        .init("database", "Standby", "high availability ha replica failover takeover", { $0.kind == "database" && $0.template == "postgres" }),
        .init("database", "Connection pooling", "pgbouncer pooler pool max connections", engine("postgres")),
        .init("database", "Extensions", "pgvector vector postgis timescaledb pg_cron", engine("postgres")),
        .init("backups", "Backup schedule", "automatic backups daily hourly retention keep", database),
        .init("alerts", "Alerts", "monitor threshold notify", running),
    ]

    /// What else the places of a service or a volume are called.
    static let places: [ServicePlace: String] = [
        .overview: "metrics status usage cpu memory requests address connection string",
        .code: "files editor function source",
        .data: "tables rows query sql browse keys collections",
        .deployments: "history builds releases rollback roll back previous version",
        .files: "objects upload download browse",
        .backups: "restore point in time recovery pitr snapshot dump",
        .logs: "output errors stdout stderr tail",
        .variables: "env environment variables secrets config",
        .settings: "configuration options",
    ]

    /// A volume's settings, all in its last place.
    static let volume: [Entry] = [.init("Mount path", "folder directory attach"), .init("Server", "move to another server node machine")]
}
