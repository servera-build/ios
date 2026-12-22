import SwiftUI

/// Settings → Workspace → Audit log (AuditLogSection.tsx): every change made through Servera, newest
/// first, by whom and to what. The installation's administrator can add the installation's own.
struct SetAuditPane: View {
    let workspace: Session.Workspace
    @Environment(Session.self) private var session
    @State private var category = ""
    @State private var actor = ""
    @State private var installation = false
    @State private var entries: [SetAuditEntry]?
    @State private var next: String?
    @State private var actors: [SetAuditActor] = []
    @State private var failure: String?
    @State private var loadingMore = false
    @State private var open: Set<UUID> = []

    var body: some View {
        SetPaneBody(pane: .audit) {
            filters
            content
        }
        .refreshable { await load() }
        .task(id: "\(category)|\(actor)|\(installation)") { await load() }
    }

    private var categories: [(String, String)] {
        installation ? SetAudit.categories + SetAudit.installationCategories : SetAudit.categories
    }

    @ViewBuilder
    private var filters: some View {
        #if os(macOS)
        // One row, as the dashboard's: what, who, and whose entries.
        HStack(spacing: 8) {
            DSSelect(selection: $category, options: categories.map { (value: $0.0, title: $0.1) }).frame(width: 180)
            DSSelect(selection: $actor, options: [(value: "", title: "Everyone")] + actors.compactMap { a in
                a.id.map { (value: $0.uuidString, title: a.name.flatMap { $0.isEmpty ? nil : $0 } ?? a.email ?? "") }
            })
            .frame(width: 180)
            if session.isAdmin {
                DSSegmented(selection: $installation, options: [(value: false, title: "This workspace"), (value: true, title: "With the installation")])
                    .onChange(of: installation) {
                        if !installation, SetAudit.installationCategories.contains(where: { $0.0 == category }) { category = "" }
                    }
            }
            Spacer(minLength: 0)
        }
        #else
        iosFilters
        #endif
    }

    private var iosFilters: some View {
        VStack(alignment: .leading, spacing: 10) {
            if session.isAdmin {
                Picker("Whose entries", selection: $installation) {
                    Text("This workspace").tag(false)
                    Text("With the installation").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: installation) {
                    if !installation, SetAudit.installationCategories.contains(where: { $0.0 == category }) { category = "" }
                }
            }
            CardList {
                PickerRow(label: "What", selection: $category, options: categories)
                PickerRow(label: "Who", selection: $actor,
                          options: [("", "Everyone")] + actors.compactMap { a in a.id.map { ($0.uuidString, a.name.flatMap { $0.isEmpty ? nil : $0 } ?? a.email ?? "") } })
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let entries {
            if entries.isEmpty {
                CardList { OldEmptyRow(text: category.isEmpty && actor.isEmpty ? "Nothing has been changed yet." : "Nothing matches these filters.") }
            } else {
                ForEach(days(entries), id: \.label) { day in
                    SetSection(day.label) {
                        CardList {
                            ForEach(day.items) { row($0) }
                        }
                    }
                }
                if next != nil {
                    SmallButton(title: "Show Older", busy: loadingMore) { Task { await more() } }
                }
            }
        } else if let failure {
            LoadableView(state: Loadable<Int>.failed(failure), retry: load) { _ in EmptyView() }
        } else {
            OldSkeletonRows(rows: 6)
        }
    }

    private func row(_ e: SetAuditEntry) -> some View {
        let details = SetAudit.details(e.data)
        let expanded = open.contains(e.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                guard details != nil else { return }
                withAnimation(.snappy) { if expanded { open.remove(e.id) } else { open.insert(e.id) } }
            } label: {
                HStack(alignment: KitInset.centered ? .center : .top, spacing: 12) {
                    SetInitials(name: e.actor.kind == "system" ? "Servera" : (e.actor.name.flatMap { $0.isEmpty ? nil : $0 } ?? e.actor.email ?? "?"), size: KitInset.avatar,
                                avatar: e.actor.avatar)
                    Text("\(Text(SetAudit.actor(e)).fontWeight(.medium)) \(SetAudit.sentence(e))\(Text(e.project.map { " in \($0)" } ?? "").foregroundStyle(Theme.fgMuted))")
                        .font(.ui.subheadline)
                        .foregroundStyle(Theme.fg)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(setClock(e.at)).font(.ui.caption).foregroundStyle(Theme.fgMuted).monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.ui.caption2.weight(.semibold))
                        .foregroundStyle(Theme.fgSubtle)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .opacity(details == nil ? 0 : 1)
                        // Lined up with the first line on the iPhone; centred with the row on the Mac.
                        .padding(.top, KitInset.centered ? 0 : 3)
                }
                .padding(.horizontal, KitInset.row)
                .padding(.vertical, KitInset.centered ? 10 : 11)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(details == nil ? "" : expanded ? "Expanded" : "Collapsed")
            if expanded, let details {
                ScrollView(.horizontal) {
                    Text(details)
                        .font(.ui.caption2.monospaced())
                        .foregroundStyle(Theme.fgMuted)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .frame(maxHeight: 256)
                .background(Theme.surface3.opacity(0.6), in: .rect(cornerRadius: Theme.control))
                .padding(.leading, 56)
                .padding(.trailing, 16)
                .padding(.bottom, 12)
            }
        }
    }

    private struct Day { let label: String; var items: [SetAuditEntry] }

    private func days(_ list: [SetAuditEntry]) -> [Day] {
        var days: [Day] = []
        for e in list {
            let label = setDayLabel(e.at)
            if days.last?.label == label { days[days.count - 1].items.append(e) } else { days.append(Day(label: label, items: [e])) }
        }
        return days
    }

    private func query(before: String?) -> [String: String] {
        var q: [String: String] = [:]
        if let before { q["before"] = before }
        if !category.isEmpty { q["category"] = category }
        if !actor.isEmpty { q["actor"] = actor }
        if installation { q["installation"] = "true" }
        return q
    }

    private func load() async {
        do {
            let page: SetAuditPage = try await session.client.get("/workspaces/\(workspace.id.uuidString)/audit-log", query: query(before: nil))
            entries = page.entries
            next = page.next.flatMap { $0.isEmpty ? nil : $0 }
            // The people in the log come with its first page; they stay while a filter narrows it.
            if let found = page.actors, found.count > actors.count { actors = found }
            failure = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            if entries == nil { failure = error.localizedDescription }
        }
    }

    private func more() async {
        guard let next else { return }
        loadingMore = true
        defer { loadingMore = false }
        if let page: SetAuditPage = try? await session.client.get("/workspaces/\(workspace.id.uuidString)/audit-log", query: query(before: next)) {
            entries = (entries ?? []) + page.entries
            self.next = page.next.flatMap { $0.isEmpty ? nil : $0 }
        }
    }
}

/// The audit log's entries as sentences (lib/auditLog.ts): "created service api", "changed the
/// variables of api". The actions whose words do not read well by rule have their own sentence.
enum SetAudit {
    static let sentences: [String: String] = [
        "service.config.update": "changed the settings of {t}",
        "service.changes.discard": "discarded the changes to {t}",
        "service.image_update": "updated the image of {t}",
        "service.exec": "ran a command in {t}",
        "service.move": "moved {t} to another server",
        "variables.update": "changed the variables of {t}",
        "shared_variables.update": "changed the shared variables of {t}",
        "deployment.create": "deployed {t}",
        "deployment.restart": "restarted {t}",
        "deployment.cancel": "cancelled a deployment of {t}",
        "deployment.upload": "uploaded code to {t}",
        "cron.run": "ran the cron job {t}",
        "project.arrange": "arranged the canvas of {t}",
        "project.import.railway": "imported {t} from Railway",
        "project.move": "moved {t} to another workspace",
        "project.logo": "changed the logo of {t}",
        "user.avatar": "changed their picture",
        "user.avatar.delete": "removed their picture",
        "project.logo.delete": "removed the logo of {t}",
        "compose.import": "imported a Compose file into {t}",
        "stack.create": "added the template {t}",
        "previews.update": "changed the pull request previews of {t}",
        "migration.copy": "copied data from Railway into {t}",
        "migration.finish": "finished the move from Railway of {t}",
        "migration.token.forget": "removed the Railway token of {t}",
        "database.query.write": "ran a writing query on {t}",
        "database.rows.change": "changed rows in {t}",
        "database.password_rotate": "rotated the password of {t}",
        "database.pitr": "restored {t} to a point in time",
        "database.rebuild": "rebuilt {t}",
        "database.rebuild.finish": "finished the rebuild of {t}",
        "database.rebuild.rollback": "rolled back the rebuild of {t}",
        "database.standby.add": "added a standby to {t}",
        "database.standby.remove": "removed the standby of {t}",
        "database.standby.promote": "promoted the standby of {t}",
        "database.takeover.on": "turned on automatic takeover for {t}",
        "database.takeover.off": "turned off automatic takeover for {t}",
        "database.update_image": "changed the image of {t}",
        "database.extension": "changed the extensions of {t}",
        "database.import": "imported data into {t}",
        "backup.create": "backed up {t}",
        "backup.base.create": "took a base backup of {t}",
        "backup.restore": "restored a backup of {t}",
        "backup.drill": "ran a restore drill of {t}",
        "bucket.credentials.reset": "reset the credentials of {t}",
        "bucket.mirror": "copied the bucket {t} off-site",
        "bucket.restore": "restored the bucket {t}",
        "domain.cloudflare.apply": "set up {t} on Cloudflare",
        "domain.cloudflare.proxy": "changed Cloudflare’s proxy for {t}",
        "domain.cloudflare.revert": "undid the Cloudflare setup of {t}",
        "node.drain": "drained the server {t}",
        "node.token.rotate": "gave the server {t} a new join token",
        "workspace.invite": "invited {t}",
        "workspace.invite.revoke": "revoked an invitation to {t}",
        "workspace.invite.accept": "joined {t}",
        "workspace.invite.decline": "declined an invitation to {t}",
        "workspace.member.remove": "removed a member of {t}",
        "workspace.member.role": "changed a member’s role in {t}",
        "workspace.github": "changed the Git accounts of {t}",
        "workspace.logo": "changed the logo of {t}",
        "workspace.logo.delete": "removed the logo of {t}",
        "github.app.create": "connected the GitHub App",
        "github.app.disconnect": "disconnected the GitHub App",
        "github.app.manifest": "started setting up the GitHub App",
        "settings.recovery_key.reveal": "revealed the recovery key",
        "settings.recovery_kit.saved": "confirmed the recovery kit is saved",
        "settings.offsite_notice": "dismissed the off-site backup notice",
        "settings.smtp": "changed the email server",
        "settings.backup_target.update": "changed the off-site backup target",
        "settings.backup_target.delete": "removed the off-site backup target",
        "settings.cloudflare.save": "connected Cloudflare",
        "settings.cloudflare.delete": "disconnected Cloudflare",
        "control_plane.backup": "backed up Servera’s own database",
        "system.upgrade": "started an upgrade of Servera",
        "system.upgrade_nodes": "started upgrading the servers",
        "system.image_gc": "cleaned up unused images",
        "system.volume_gc": "cleaned up unused volumes",
        "registry.create": "added registry credentials for {t}",
        "registry.update": "changed the registry credentials for {t}",
        "registry.delete": "removed the registry credentials for {t}",
        "dashboard.update": "changed the dashboard of {t}",
    ]

    static let verbs: [String: String] = [
        "create": "created", "delete": "deleted", "update": "changed", "rename": "renamed", "restart": "restarted",
        "cancel": "cancelled", "add": "added", "remove": "removed", "move": "moved", "run": "ran", "restore": "restored",
        "revoke": "revoked", "action": "acted on",
    ]

    static let nouns: [String: String] = [
        "service": "service", "deployment": "deployment of", "domain": "domain", "tcp_proxy": "TCP proxy of", "volume": "volume",
        "webhook": "webhook", "monitor": "monitor", "environment": "environment", "project": "project", "node": "server",
        "notification_channel": "notification channel", "git": "Git connection", "workspace": "workspace", "database": "database",
        "token": "API token",
    ]

    /// "created service api", "changed the settings of api": the entry after its actor.
    static func sentence(_ e: SetAuditEntry) -> String {
        let name = e.targetName ?? ""
        if let whole = sentences[e.action] {
            return whole.replacingOccurrences(of: "{t}", with: name.isEmpty ? "it" : name).trimmingCharacters(in: .whitespaces)
        }
        let parts = e.action.split(separator: ".").map(String.init)
        let last = parts.last ?? ""
        let verb = verbs[last] ?? last.replacingOccurrences(of: "_", with: " ")
        let head = parts.dropLast()
        let noun = nouns[head.joined(separator: "_")] ?? nouns[parts.first ?? ""] ?? head.joined(separator: " ").replacingOccurrences(of: "_", with: " ")
        return [verb, noun, name].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Who did it, as a person reads it.
    static func actor(_ e: SetAuditEntry) -> String {
        if e.actor.kind == "system" { return "Servera" }
        let who = e.actor.name.flatMap { $0.isEmpty ? nil : $0 } ?? e.actor.email.flatMap { $0.isEmpty ? nil : $0 } ?? "Someone"
        return e.actor.kind == "token" ? "\(who) (API token)" : e.actor.kind == "agent" ? "\(who)’s agent" : who
    }

    /// The entry's recorded details as indented JSON, or nil when it has none.
    static func details(_ data: JSONValue?) -> String? {
        guard let data, data != .null, data != .object([:]) else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(data)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// The filter's categories: the first part of the actions they hold.
    static let categories: [(String, String)] = [
        ("", "Everything"), ("service", "Services"), ("deployment", "Deployments"), ("variables", "Variables"),
        ("shared_variables", "Shared variables"), ("domain", "Domains"), ("database", "Databases"), ("backup", "Backups"),
        ("environment", "Environments"), ("project", "Projects"), ("workspace", "Workspace and members"), ("registry", "Registries"),
    ]

    /// The installation's own categories, for its administrator.
    static let installationCategories: [(String, String)] = [
        ("node", "Servers"), ("settings", "Installation settings"), ("system", "Upgrades and clean-ups"),
    ]
}
