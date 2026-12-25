import Foundation

/// Who did what to what, and when (ADR 0054).
struct ActivityPage: Decodable, Sendable {
    let entries: [LogEntry]
    let actors: [LogActor]?
    let next: String?
}

struct LogActor: Decodable, Sendable, Equatable {
    let id: UUID?
    let kind: String
    let name: String?
    let email: String?
    let avatar: String?
    /// The token's or the device's name, when one of them did it.
    let token: String?
    /// The agent that said its name while it used the token.
    let agent: String?

    /// What the marks and the names in the list tell apart.
    var whose: String { kind == "token" ? "token \(token ?? "")" : id?.uuidString ?? kind }
    var person: String { [name, email].compactMap { $0 }.first { !$0.isEmpty } ?? "Someone" }
}

struct LogEntry: Decodable, Sendable, Identifiable, Equatable {
    let id: UUID
    let at: Date
    let actor: LogActor
    let action: String
    let targetKind: String
    let targetId: UUID?
    let targetName: String?
    let project: String?
    /// Whom it was done to.
    let person: String?
    let data: JSONValue?

    /// A person, an agent or a script by the name of its token, or Servera itself.
    var who: String {
        if actor.kind == "system" { return "Servera" }
        guard actor.kind == "token" else { return actor.person }
        return actor.token.flatMap { $0.isEmpty ? nil : $0 } ?? "\(actor.person)’s token"
    }
}

/// What the log can be narrowed to: the first parts of the actions behind a word.
struct LogKind: Identifiable {
    let id: String
    let label: String
    let actions: String
    /// Only the installation's own entries, which its administrator sees.
    var installation = false

    static let all = [
        LogKind(id: "deployments", label: "Deployments", actions: "deployment,changes,cron"),
        LogKind(id: "services", label: "Services", actions: "service,compose,stack"),
        LogKind(id: "variables", label: "Variables", actions: "variables,shared_variables"),
        LogKind(id: "domains", label: "Domains and ports", actions: "domain,tcp_proxy"),
        LogKind(id: "data", label: "Databases and backups", actions: "database,backup,bucket,volume"),
        LogKind(id: "projects", label: "Projects", actions: "project,environment,dashboard,preview,previews,migration"),
        LogKind(id: "alerts", label: "Alerts and webhooks", actions: "monitor,webhook"),
        LogKind(id: "people", label: "People", actions: "workspace"),
        LogKind(id: "signins", label: "Sign-ins and accounts", actions: "auth,user,device,scim,setup", installation: true),
        LogKind(id: "tokens", label: "Agents and tokens", actions: "token,approval"),
        LogKind(id: "servers", label: "Servers", actions: "node", installation: true),
        LogKind(id: "settings", label: "Settings and updates", actions: "settings,system,installation,control_plane,notification_channel,signin,git,github,registry,extension"),
    ]
}

/// The values an entry recorded, read without minding what is there.
private struct Recorded {
    let values: [String: JSONValue]

    init(_ data: JSONValue?) { if case .object(let o) = data { values = o } else { values = [:] } }

    func text(_ key: String) -> String { if case .string(let s) = values[key] { s } else { "" } }
    func texts(_ key: String) -> [String] {
        guard case .array(let list) = values[key] else { return [] }
        return list.compactMap { if case .string(let s) = $0 { s } else { nil } }
    }
    func number(_ key: String) -> Int { if case .number(let n) = values[key] { Int(n) } else { 0 } }
    func on(_ key: String) -> Bool {
        switch values[key] {
        case .bool(let b): b
        case .null, nil: false
        case .number(let n): n != 0
        case .string(let s): !s.isEmpty
        default: true
        }
    }
    func has(_ key: String) -> Bool { values[key] != nil && values[key] != .null }
}

/// The activity log's entries as sentences: "created the service api", "restarted worker" (lib/auditLog.ts).
enum LogWords {
    /// What was done, as it reads after who did it. "{t}" is the name of what it was done to;
    /// "{service}" is that after the word, or "a service" when the log has no name for it.
    private static let says: [String: String] = [
        "deployment.create": "deployed {t}",
        "deployment.push": "deployed {t} after a push",
        "deployment.upload": "deployed {t} from a directory",
        "deployment.redeploy": "redeployed {t}",
        "deployment.rollback": "put back an older deployment of {t}",
        "deployment.restart": "restarted {t}",
        "deployment.cancel": "cancelled a deployment of {t}",
        "cron.run": "started a run of {t}",
        "cron.stop": "stopped a run of {t}",
        "service.create": "created {service}",
        "service.restore": "put back {service}",
        "service.purge": "deleted {service} for good",
        "service.config.update": "changed the settings of {t}",
        "service.changes.discard": "discarded the changes to {t}",
        "domain.create": "added {domain}",
        "domain.delete": "removed {domain}",
        "domain.keep": "kept {t} open to everyone",
        "domain.cloudflare.apply": "set up {t} at Cloudflare",
        "domain.cloudflare.revert": "put back the Cloudflare records of {t}",
        "volume.delete": "deleted {volume}",
        "volume.restore": "put back {volume}",
        "volume.purge": "deleted {volume} for good",
        "backup.create": "backed up {t}",
        "backup.base.create": "made a base backup of {t}",
        "backup.restore": "restored a backup",
        "backup.download": "downloaded a backup of {t}",
        "backup.delete": "deleted a backup of {t}",
        "backup.drill": "tested a restore of {t}",
        "bucket.cors": "changed the CORS rules of {t}",
        "bucket.credentials.reset": "made new keys for {t}",
        "bucket.mirror": "copied {t} elsewhere",
        "bucket.restore": "restored {t}",
        "database.import": "imported data into {t}",
        "database.password_rotate": "gave {t} a new password",
        "database.query.write": "ran a query that changes {t}",
        "database.key.create": "added a key to {t}",
        "database.key.set": "changed a key in {t}",
        "database.key.delete": "deleted a key from {t}",
        "database.key.expire": "changed when a key of {t} expires",
        "database.reopen": "opened the lost tables of {t} again",
        "database.bring_back": "brought the lost tables back into {t}",
        "database.loss_dismissed": "said that the lost tables of {t} were meant to go",
        "database.rebuild.finish": "finished the rebuild of {t}",
        "database.rebuild.rollback": "put {t} back to before its rebuild",
        "database.standby.add": "added a standby to {t}",
        "database.standby.remove": "removed the standby of {t}",
        "database.standby.promote": "made the standby of {t} take over",
        "database.takeover.on": "turned on automatic takeover for {t}",
        "database.takeover.off": "turned off automatic takeover for {t}",
        "project.create": "created {project}",
        "project.delete": "deleted {project}",
        "project.restore": "put back {project}",
        "project.purge": "deleted {project} for good",
        "project.arrange": "arranged the map of {t}",
        "project.logo": "changed the picture of {t}",
        "project.logo.delete": "removed the picture of {t}",
        "project.move": "moved {t} to another workspace",
        "project.import.railway": "imported {t} from Railway",
        "project.import.dokploy": "imported {t} from Dokploy",
        "environment.create": "created {environment}",
        "environment.rename": "renamed an environment to {t}",
        "environment.delete": "deleted {environment}",
        "environment.restore": "put back {environment}",
        "environment.purge": "deleted {environment} for good",
        "environment.sync": "copied another environment into {t}",
        "dashboard.update": "changed the charts of {t}",
        "previews.update": "changed the previews of {t}",
        "previews.seed": "changed the data that previews of {t} start with",
        "migration.copy": "copied data into {t}",
        "migration.cutover.start": "started switching {t} over",
        "migration.cutover.done": "switched {t} over",
        "migration.cutover.fail": "could not switch {t} over",
        "migration.cutover.cancel": "cancelled switching {t} over",
        "migration.move-back": "moved {t} back",
        "migration.finish": "finished moving {t} here",
        "migration.token.forget": "removed the Railway token of {t}",
        "monitor.create": "added {alert}",
        "monitor.update": "changed {alert}",
        "monitor.delete": "removed {alert}",
        "webhook.update": "changed a webhook",
        "webhook.delete": "removed a webhook",
        "workspace.create": "created {workspace}",
        "workspace.delete": "deleted {workspace}",
        "workspace.logo": "changed the workspace’s picture",
        "workspace.logo.delete": "removed the workspace’s picture",
        "workspace.github": "changed the GitHub accounts of the workspace",
        "workspace.invite.accept": "joined the workspace",
        "workspace.invite.decline": "declined an invitation",
        "auth.two_step.enable": "turned on two-step sign-in",
        "auth.two_step.disable": "turned off two-step sign-in",
        "auth.recovery_codes.renew": "made new recovery codes",
        "auth.password.change": "changed their password",
        "auth.session.end": "signed out a browser",
        "auth.device.confirm": "confirmed their password in the app",
        "setup.complete": "set up this installation",
        "user.avatar": "changed their picture",
        "user.avatar.delete": "removed their picture",
        "device.pairing": "made a code to connect an app",
        "device.notifications": "changed their notifications in the app",
        "token.revoke": "revoked {token}",
        "node.create": "added {server}",
        "node.delete": "removed {server}",
        "node.drain": "moved the services of {t} to other servers",
        "node.token.rotate": "made a new join command for {t}",
        "notification_channel.update": "changed where notifications go",
        "notification_channel.delete": "removed a notification channel",
        "settings.smtp": "changed the email server",
        "settings.smtp.delete": "removed the email server",
        "settings.backup_target.update": "changed where backups are copied",
        "settings.backup_target.delete": "stopped copying backups elsewhere",
        "settings.offsite_notice": "dismissed the reminder to copy backups elsewhere",
        "settings.recovery_key.reveal": "looked at the recovery key",
        "settings.recovery_kit.saved": "saved the recovery kit",
        "settings.cloudflare.save": "connected Cloudflare",
        "settings.cloudflare.delete": "disconnected Cloudflare",
        "control_plane.backup": "backed up Servera itself",
        "system.image_gc": "cleaned up unused images",
        "system.volume_gc": "cleaned up unused volumes",
        "installation.domains.cancel": "gave up moving this installation",
        "installation.domains.move_back": "moved this installation back",
        "github.app.manifest": "started setting up the GitHub App",
        "github.app.create": "connected the GitHub App",
        "github.app.disconnect": "disconnected the GitHub App",
        "extension.development": "connected the extension {t} in development",
        "extension.change": "changed the extension {t}",
        "extension.leave": "asked the extension {t} to clean up and leave",
        "extension.remove": "removed the extension {t}",
        "extension.restore": "put back the extension {t}",
        "extension.purge": "deleted the extension {t} for good",
    ]

    /// What depends on what the entry recorded; nil: the table above has it.
    private static func says(_ e: LogEntry) -> String? {
        let d = Recorded(e.data)
        func or(_ text: String, _ other: String) -> String { text.isEmpty ? other : text }
        func services(_ d: Recorded) -> String { Format.plural(d.number("services"), "service") }
        let role = ["owner", "admin"].contains(d.text("role")) ? "an \(d.text("role"))" : "a \(d.text("role"))"
        let pull = "pull request #\(d.number("number"))"
        let person = e.person.flatMap { $0.isEmpty ? nil : $0 }
        switch e.action {
        case "template.save": return "saved the project as the template \(or(d.text("name"), "of an unknown name"))"
        case "template.use": return "added the template \(or(d.text("name"), "of an unknown name"))"
        case "template.delete": return "deleted the template \(or(d.text("name"), "of an unknown name"))"
        case "changes.deploy": return "deployed the changes of \(services(d)) in {t}"
        case "service.update": return "renamed a service to \(or(d.text("name"), "{t}"))"
        case "service.delete": return d.text("with").isEmpty ? "deleted {service}" : "deleted {service} with \(d.text("with"))"
        case "service.image_update": return "updated {t} to \(or(d.text("image"), "a newer image"))"
        case "service.public_variable":
            return "said that \(or(d.text("name"), "a variable")) of {t} \(d.on("public") ? "is meant to be public" : "is a secret again")"
        case "service.exec":
            let command = d.texts("cmd").joined(separator: " ")
            if d.text("mode") == "db" { return "opened the database shell of {t}" }
            return command.isEmpty ? "opened a shell in {t}" : "ran \(command.count > 48 ? "\(command.prefix(47))…" : command) in {t}"
        case "service.invoke": return "sent \(d.text("method")) \(d.text("path")) to {t}"
        case "service.move": return "moved {t} to \(or(d.text("node"), "another server"))"
        case "compose.import": return "added \(services(d)) from a Compose file"
        case "stack.create": return "added the template \(d.text("stack"))"
        case "variables.update": return variables(d)
        case "shared_variables.update": return variables(d, "shared ")
        case "domain.protect": return d.on("protected") ? "put {t} behind a sign-in" : "opened {t} to everyone"
        case "domain.rate_limit": return d.on("rateLimit") ? "limited the requests to {t}" : "lifted the request limit of {t}"
        case "domain.cloudflare.proxy": return "turned \(d.on("proxied") ? "on" : "off") Cloudflare’s proxy for {t}"
        case "tcp_proxy.create": return "opened port \(d.number("publicPort")) to the internet"
        case "tcp_proxy.update": return d.on("requireTls") ? "made a public port require TLS" : "let a public port go without TLS"
        case "tcp_proxy.delete": return "closed port \(d.number("publicPort"))"
        case "volume.create": return d.text("mountPath").isEmpty ? "added a volume" : "added a volume at \(d.text("mountPath"))"
        case "database.action":
            if d.text("action") == "vacuum" { return "vacuumed \(d.text("table").isEmpty ? "{t}" : "\(d.text("table")) in {t}")" }
            return databaseActions[String(d.text("action").prefix { $0 != ":" })] ?? "changed {t}"
        case "database.extension": return d.on("install") ? "installed \(d.text("name")) in {t}" : "removed \(d.text("name")) from {t}"
        case "database.pitr": return "restored {t} to how it was on \(date(d.text("targetTime")).map { Format.dayTime($0) } ?? "another day")"
        case "database.tables_gone":
            let title = d.text("title")
            return title.isEmpty ? "noticed that tables disappeared from {t}" : "noticed that \(title.hasPrefix("The ") ? "the \(title.dropFirst(4))" : title)"
        case "database.pooling": return "turned \(d.on("enabled") ? "on" : "off") connection pooling for {t}"
        case "database.rows.change": return "changed \(Format.plural(d.number("changes"), "row")) of \(d.text("table")) in {t}"
        case "database.document.insert": return "added a document to \(d.text("collection")) in {t}"
        case "database.document.replace": return "changed a document of \(d.text("collection")) in {t}"
        case "database.document.delete": return "deleted a document of \(d.text("collection")) in {t}"
        case "database.rebuild": return "started rebuilding {t} on \(d.text("to"))"
        case "database.update_image": return "updated {t} to \(d.text("image"))"
        case "project.update":
            return !d.has("name") ? "changed the description of {t}" : !d.has("description") ? "renamed a project to \(d.text("name"))" : "changed {project}"
        case "project.github_build_logs": return d.on("on") ? "let GitHub show the build logs of {t}" : "took the build logs of {t} off GitHub"
        case "preview.create": return "made a preview of \(pull)"
        case "preview.approve": return "ran the fork's \(pull)"
        case "preview.delete": return "removed the preview of \(pull)"
        case "preview.seed": return d.text("state") == "failed" ? "could not fill a preview with data" : "filled a preview with data"
        case "webhook.create": return d.text("url").isEmpty ? "added a webhook" : "added a webhook to \(d.text("url"))"
        case "workspace.rename": return "renamed the workspace to \(d.text("name"))"
        case "workspace.invite": return "invited \(d.text("email")) as \(role)"
        case "workspace.invite.revoke": return person.map { "withdrew the invitation of \($0)" } ?? "withdrew an invitation"
        case "workspace.member.role": return "made \(person ?? "a former member") \(role)"
        case "workspace.member.remove":
            return d.text("user").lowercased() == e.actor.id?.uuidString.lowercased() ? "left the workspace" : "removed \(person ?? "a member")"
        case "registry.create": return "added the registry \(d.text("registry"))"
        case "registry.update": return "changed the registry \(d.text("registry"))"
        case "registry.delete": return "removed the registry \(d.text("registry"))"
        case "auth.login": return d.text("provider").isEmpty ? d.text("passkey").isEmpty ? "signed in" : "signed in with a passkey" : "signed in with \(d.text("provider"))"
        case "auth.email.change": return "changed their email address from \(d.text("from")) to \(d.text("to"))"
        case "auth.passkey.add": return "added the passkey \(d.text("passkey"))"
        case "auth.passkey.rename": return "renamed the passkey \(d.text("was")) to \(d.text("passkey"))"
        case "auth.passkey.remove": return "removed the passkey \(d.text("passkey"))"
        case "auth.passkey.refused": return "was not let in with the passkey \(d.text("passkey")), which may have been copied"
        case "auth.two_step.reset": return "turned off two-step sign-in for \(person ?? "someone")"
        case "auth.password.reset": return "gave \(person ?? "someone") a new password"
        case "auth.sso.connect": return "connected \(d.text("provider")) to their account"
        case "auth.sso.refused": return "turned away \(or(d.text("email"), "someone")), who came with \(d.text("provider"))"
        case "scim.user.provision": return "added \(d.text("email")), who came with \(d.text("provider"))"
        case "scim.user.activate": return "let \(person ?? "someone") in again, as \(d.text("provider")) said"
        case "scim.user.deactivate": return "shut \(person ?? "someone") out, as \(d.text("provider")) said"
        case "device.pair": return "connected the app on \(d.text("name"))"
        case "device.revoke": return d.text("name").isEmpty ? "signed out an app" : "signed out the app on \(d.text("name"))"
        case "token.create": return d.text("via").hasPrefix("cli-login") ? "signed in \(d.text("name"))" : "created {token}"
        case "token.update": return d.on("asks") ? "made {token} ask first" : "let {token} go ahead without asking"
        case "approval.ask": return "asked to \(d.text("what"))"
        case "approval.allow": return "allowed \(d.text("asker")) to \(d.text("what"))"
        case "approval.refuse": return "did not allow \(d.text("asker")) to \(d.text("what"))"
        case "approval.revoke": return "took back the yes for \(d.text("asker")) to \(d.text("what"))"
        case "approval.expire": return "did not allow \(d.text("asker")) to \(d.text("what")), because nobody answered"
        case "node.update":
            if d.values["schedulable"] == .bool(false) { return "closed {t} to new services" }
            // One that takes new services again is no build server any more: that needs no words of its own.
            guard d.values["schedulable"] != .bool(true), let builds = d.values["buildServer"]?.bool else { return "opened {t} to new services" }
            return builds ? "made {t} a build server" : "made {t} an ordinary server"
        case "extension.variables":
            return d.on("removed") ? "took \(d.text("key")) of \(d.text("extension")) out of {t}" : "gave {t} \(d.text("key")) for \(d.text("extension"))"
        case "extension.press": return "pressed \(d.text("button"))\(d.text("row").isEmpty ? "" : " on \(d.text("row"))") in {t}"
        case "extension.install": return "installed the extension {t}\(d.text("version").isEmpty ? "" : " \(d.text("version"))")"
        case "extension.update": return "updated the extension {t}\(d.text("version").isEmpty ? "" : " to \(d.text("version"))")"
        case "extension.back": return "went back to \(or(d.text("version"), "the version before")) of the extension {t}"
        case "extension.server.add": return "added the build server \(d.text("server")) for {t}"
        case "extension.server.remove": return "removed the build server \(d.text("server")) of {t}"
        case "notification_channel.create": return "turned on notifications by \(channels[d.text("kind")] ?? d.text("kind"))"
        case "system.upgrade": return "updated Servera to \(d.text("to"))"
        case "system.upgrade_nodes": return "updated the servers to \(d.text("to"))"
        case "system.auto_upgrade": return d.on("on") ? "let Servera update itself" : "stopped Servera from updating itself"
        case "installation.domains.stage": return "prepared a move to \(d.text("panel"))"
        case "installation.domains.move": return "moved this installation to \(d.text("panel"))"
        case "installation.domains.retire": return "let go of \(d.text("panel"))"
        case "git.connection.create": return "connected \(git[d.text("kind")] ?? "a Git server")"
        case "git.connection.token": return "replaced the token of \(git[d.text("kind")] ?? "a Git server")"
        case "git.connection.delete": return "disconnected \(git[d.text("kind")] ?? "a Git server")"
        case "github.account.approve": return "let \(d.text("account")) use the GitHub App"
        case "signin.administrator.add": return "made \(person ?? "someone") an administrator of the installation"
        case "signin.administrator.remove":
            return e.targetId != nil && e.targetId == e.actor.id ? "stopped being an administrator of the installation" : "removed \(person ?? "someone") as an administrator of the installation"
        case "signin.policy": return d.on("providersOnly") ? "left passwords to administrators" : "let everyone use a password"
        case "signin.provider.save": return d.on("new") ? "added \(d.text("name")) for signing in" : "changed how people sign in with \(d.text("name"))"
        case "signin.provider.delete": return d.text("name").isEmpty ? "removed a way to sign in" : "removed \(d.text("name")) from signing in"
        case "signin.scim.token": return "made a SCIM token for \(d.text("provider"))"
        case "signin.scim.token.delete": return d.text("provider").isEmpty ? "turned off SCIM" : "turned off SCIM for \(d.text("provider"))"
        default: return nil
        }
    }

    private static let databaseActions = [
        "enable-statements": "turned on query statistics for {t}", "reset-statements": "reset the query statistics of {t}",
        "enable-binlog": "turned on the binary log of {t}", "cancel": "stopped a query in {t}",
    ]
    private static let channels = ["slack": "Slack", "discord": "Discord", "telegram": "Telegram", "email": "email", "webhook": "webhook"]
    private static let git = ["gitlab": "GitLab", "gitea": "Gitea"]

    /// One variable by its name, several by how many.
    private static func variables(_ d: Recorded, _ kind: String = "") -> String {
        let set = d.texts("set"), removed = d.texts("remove")
        let all = set + removed + d.texts("seal").filter { !set.contains($0) }
        guard let first = all.first else { return "changed the \(kind)variables of {t}" }
        if all.count > 1 { return "changed \(Format.plural(all.count, "\(kind)variable")) of {t}" }
        return "\(!set.isEmpty ? "set" : !removed.isEmpty ? "removed" : "sealed") the \(kind)variable \(first) of {t}"
    }

    /// What stands in for a name the log does not know (any more), by what the entry was about.
    private static let nameless = ["deployment": "a deleted service", "service": "a deleted service", "project": "a deleted project",
                                   "environment": "a deleted environment", "node": "a removed server"]

    /// "created the service api": what an entry says after who did it.
    static func sentence(_ e: LogEntry) -> String {
        let name = e.targetName.flatMap { $0.isEmpty ? nil : $0 }
        return (says(e) ?? says[e.action] ?? byRule(e.action)).replacing(#/\{(\w+)\}/#) { found in
            let word = String(found.1)
            if word == "t" { return name ?? nameless[e.targetKind] ?? "something" }
            return name.map { "the \(word) \($0)" } ?? "\("aeiou".contains(word.first!) ? "an" : "a") \(word)"
        }
    }

    /// An entry where everyone knows who it was: "Changed the password".
    static func alone(_ e: LogEntry) -> String {
        var said = sentence(e)
        if let their = said.range(of: " their ") { said.replaceSubrange(their, with: " the ") }
        return said.prefix(1).uppercased() + said.dropFirst()
    }

    private static let verbs = ["create": "created", "add": "added", "update": "changed", "delete": "deleted", "remove": "removed", "restore": "put back"]

    /// An action this app has no words for yet: "widget.create" is "created the widget".
    private static func byRule(_ action: String) -> String {
        let parts = action.replacing("_", with: " ").split(separator: ".").map(String.init)
        let last = parts.last ?? "", thing = parts.dropLast().joined(separator: " ")
        return verbs[last].map { "\($0) the \(thing) {t}" } ?? "did \(thing) \(last) on {t}"
    }

    private static let labels = [
        "ip": "IP address", "twoStep": "Second step", "cmd": "Command", "set": "Set", "remove": "Removed", "seal": "Sealed", "url": "Address", "baseUrl": "Address",
        "sha": "Commit", "expiresInDays": "Expires", "targetTime": "Restored to", "bytes": "Size", "with": "Together with", "requireTls": "Requires TLS",
        "asks": "Asks first",
    ]
    private static let values = [
        "twoStep app": "A code from their app", "twoStep recovery-code": "A recovery code", "via cli-login": "The dashboard",
        "via cli-login-phone": "A connected phone", "via webhook": "A webhook", "via server": "The server’s own command",
    ]
    /// What a token may do, by its role, in the words it was made with.
    private static let access = ["viewer": "Read only", "member": "Deploy", "admin": "Full"]
    /// Yes or no of these is what the sentence says.
    private static let said: Set = ["approval.ask asker", "approval.ask token", "token.update asks", "automatic", "buildServer", "dismissed", "install", "new", "on", "protected", "providersOnly", "proxied", "schedulable", "signedOut"]

    /// What else an entry recorded: a line for each fact its sentence does not say, and what is no
    /// line (a service's settings) as it is stored.
    static func details(_ e: LogEntry) -> (facts: [(String, String)], more: String?) {
        let sentence = sentence(e)
        var facts: [(String, String)] = []
        var more: [String: JSONValue] = [:]
        for (key, value) in Recorded(e.data).values.sorted(by: { $0.key < $1.key }) where value != .null && value != .string("") && !said.contains(key) && !said.contains("\(e.action) \(key)") {
            switch value {
            case .object: more[key] = value
            case .array(let list) where list.contains(where: { if case .object = $0 { true } else if case .array = $0 { true } else { false } }): more[key] = value
            case .string(let role) where key == "role" && e.targetKind == "api_token": facts.append(("Access", access[role] ?? role))
            default:
                let says = fact(key, value)
                if !says.isEmpty, !sentence.contains(says) { facts.append((labels[key] ?? label(key), says)) }
            }
        }
        return (facts, more.isEmpty ? nil : JSONValue.object(more).prettyPrinted)
    }

    private static func fact(_ key: String, _ value: JSONValue) -> String {
        switch value {
        case .array(let list): return list.map(plain).filter { UUID(uuidString: $0) == nil }.joined(separator: key == "cmd" ? " " : key == "facts" ? " · " : ", ")
        case .bool(let on): return on ? "Yes" : "No"
        case .number(let n) where key == "bytes": return Format.bytes(n)
        case .number(let n) where key == "expiresInDays": return n > 0 ? "After \(Format.plural(Int(n), "day"))" : "Never"
        default:
            let text = plain(value)
            if key == "commit" || key == "sha" { return String(text.prefix(7)) }
            if key == "targetTime" || key.hasSuffix("At"), let date = date(text) { return Format.dateTime(date) }
            return UUID(uuidString: text) == nil ? values["\(key) \(text)"] ?? text : ""
        }
    }

    private static func plain(_ value: JSONValue) -> String { if case .string(let s) = value { s } else { value.prettyPrinted } }

    private static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }

    /// "poolSize": "Pool size".
    private static func label(_ key: String) -> String {
        key.prefix(1).uppercased() + key.dropFirst().map { $0.isUppercase ? " \($0.lowercased())" : String($0) }.joined()
    }
}
