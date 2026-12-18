import SwiftUI

/// Settings → Updates (UpdatesSection.tsx, UpgradeFlow.tsx): whether Servera is up to date, the
/// releases' notes, each server's agent, the last upgrade, and the same upgrade from a terminal.
/// Starting an upgrade asks for the password, and a code with two-step sign-in on, in the request.
struct SetUpdatesPane: View {
    @Environment(Session.self) private var session
    @State private var version: Loadable<SetVersion> = .loading
    @State private var upgrade: SetUpgrade?
    @State private var restarting = false
    @State private var checking = false
    @State private var checked = false
    @State private var checkError: String?
    @State private var confirming: SetUpgradeAsk?

    private var watching: Bool { Self.underWay(upgrade) }

    var body: some View {
        SetPaneBody(pane: .updates) {
            LoadableView(state: version, skeletonRows: 3, retry: load) { v in
                VStack(alignment: .leading, spacing: 32) {
                    let u = upgrade
                    let failed = u?.status.map { s in u?.stale == true || s.state == "failed" || s.state == "rolled-back" } ?? false
                    let running = watching && !failed
                    if running {
                        progress(v, u)
                    } else if let done = Self.upgradedJustNow(v, u) {
                        celebration(done)
                    } else {
                        status(v, u)
                    }
                    if running, let log = u?.status?.log, !log.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        SetSection("Log", info: "What the upgrader has done so far, as it writes it.") { SetLogText(text: log) }
                    }
                    if !running { notes(v) }
                    if let u, u.nodes.count > 1 { servers(v, u) }
                    if let u, let st = u.status, !running { lastUpgrade(u, st, current: v.current) }
                    if v.updateAvailable, let latest = v.latest, let command = v.command, !running {
                        terminal(v, latest, command, others: (u?.nodes.count ?? 1) - 1)
                    }
                }
            }
        }
        .refreshable { await load() }
        .task {
            while !Task.isCancelled {
                await load()
                // While an upgrade runs, ask often; Servera restarting answers with errors.
                try? await Task.sleep(for: .seconds(watching ? 2 : 60))
            }
        }
        .sheet(item: $confirming) { ask in
            SetIdentityConfirmSheet(title: ask.title, message: ask.message, action: ask.action) { password, code in
                try await start(ask, password: password, code: code)
                confirming = nil
                await load()
            }
        }
    }

    // MARK: Status

    private func status(_ v: SetVersion, _ u: SetUpgrade?) -> some View {
        let st = u?.status
        let failedRecently = st.map { s in (u?.stale == true || s.state == "failed" || s.state == "rolled-back") && Self.same(s.from.isEmpty ? v.current : s.from, v.current) } ?? false
        let error = checkError ?? v.checkError
        var tone = Theme.fgSubtle
        var line = ""
        var detail = ""
        var upgradeLabel: String?
        if failedRecently, let st, let u {
            tone = u.stale || st.state == "failed" ? Theme.danger : Theme.warning
            line = (u.stale || st.state == "failed" ? "The upgrade to \(st.version) did not finish" : "The upgrade to \(st.version) failed")
                + " · \(st.state == "rolled-back" ? "back on" : "you run") \(v.current)"
            detail = u.stale ? "It stopped reporting progress. Check the server, and the log below." : st.detail.isEmpty ? "See the log below." : st.detail
            if v.updateAvailable, u.available, !u.stale { upgradeLabel = "Try Again" }
        } else if let plan = u?.plan, plan.phase == "failed", Self.same(plan.version, v.current) {
            // Servera moved; one of the other servers did not (ADR 0070).
            tone = Theme.warning
            line = "Not every server runs \(v.current) · Servera does"
            detail = plan.detail.map { "\($0). Upgrade the rest under Servers." } ?? "Upgrade the rest under Servers."
        } else if v.updateAvailable, let latest = v.latest {
            // Two releases behind, or a security fix, cannot wait (ADR 0069).
            tone = v.mustUpdate ? Theme.warning : Theme.change
            line = "\(latest.version) is available · you run \(v.current)"
            if let u, u.available {
                detail = u.runningDeploys > 0
                    ? "\(u.runningDeploys == 1 ? "A deploy is running" : "\(u.runningDeploys) deploys are running"): upgrading now restarts \(u.runningDeploys == 1 ? "it" : "them")."
                    : "Servera backs up its database first and goes back on its own if the new version does not start. Apps keep running."
                upgradeLabel = "Upgrade"
            } else {
                detail = u?.reason ?? "Checking whether this server can upgrade itself…"
            }
        } else if !v.checkEnabled {
            let release = Self.isRelease(v.current)
            line = "\(release ? "Update checks are off" : "A development build") · \(v.current)"
            detail = release ? "SERVERA_UPDATE_CHECK=off on this installation." : "There is no release to compare it with."
        } else {
            tone = error != nil ? Theme.warning : v.checkedAt != nil ? Theme.success : Theme.fgSubtle
            line = "\(error != nil ? "Could not check for updates" : v.checkedAt != nil ? "Up to date" : "Not checked yet") · \(v.current)"
            detail = error ?? (v.checkedAt.map { "Checked \(setRelative($0))." } ?? "The first check runs a minute after the server starts.")
        }
        return SetStatus(tone: tone, title: line, detail: detail) {
            if let upgradeLabel {
                SmallButton(title: upgradeLabel, primary: true) {
                    if let latest = v.latest?.version { confirming = .servera(latest, others: (u?.nodes ?? []).filter { !$0.controlPlane }.count) }
                }
                .accessibilityIdentifier("upgrade")
            } else if v.checkEnabled {
                SmallButton(title: checking ? "Checking…" : checked ? "Checked" : "Check Now", systemImage: checked ? "checkmark" : "arrow.clockwise",
                            busy: checking) { Task { await check() } }
                    .sensoryFeedback(.success, trigger: checked) { _, new in new }
            }
        }
    }

    // MARK: Progress and the end of it

    private func progress(_ v: SetVersion, _ u: SetUpgrade?) -> some View {
        let target = u?.plan?.version ?? u?.status?.version ?? v.latest?.version ?? ""
        let others = (u?.nodes ?? []).filter { !$0.controlPlane }.count
        let phase = Self.phase(u, restarting: restarting, target: target)
        let order = others > 0 ? ["download", "backup", "restart", "servers"] : ["download", "backup", "restart"]
        let at = phase == "servers" && others == 0 ? order.count : order.firstIndex(of: phase) ?? 0
        let doneServers = u?.nodesDone.filter(\.ok).count ?? 0
        let failedServer = u?.nodesDone.first { !$0.ok }
        let labels: [String: (String, String)] = [
            "download": ("Downloading \(target)", "Downloaded \(target)"),
            "backup": ("Backing up the database", "Backed up the database"),
            "restart": ("Restarting Servera", "Servera runs \(target)"),
            "servers": ("Upgrading the other \(others == 1 ? "server" : "servers") · \(doneServers) of \(others)",
                        "\(others == 1 ? "The other server runs" : "The \(others) other servers run") \(target)"),
        ]
        // Each step fills its share of the bar; the one under way creeps toward the next.
        let share = 100 / Double(order.count)
        let servers = phase == "servers" && others > 0 ? Double(doneServers) / Double(others) : 0
        let width = min(98, Double(at) * share + share * (phase == "servers" ? 0.15 + servers * 0.8 : 0.55))
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Upgrading to \(target)").font(.title3.weight(.semibold)).foregroundStyle(Theme.fg)
                Text(phase == "restart" ? "Servera is restarting on the new version: a few seconds. This page waits for it; apps keep running."
                     : "You can leave this page: the upgrade carries on, and Projects shows how it ended.")
                    .font(.subheadline).foregroundStyle(Theme.fgMuted)
            }
            ProgressView(value: width, total: 100).tint(Theme.accent).animation(.easeOut(duration: 0.7), value: width)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(order.enumerated()), id: \.offset) { i, p in
                    let state = i < at ? "done" : i == at ? (p == "servers" && failedServer != nil ? "failed" : "active") : "todo"
                    HStack(spacing: 12) {
                        switch state {
                        case "done": Image(systemName: "checkmark").foregroundStyle(Theme.success).fontWeight(.bold)
                        case "active": ProgressView().controlSize(.small)
                        case "failed": Image(systemName: "xmark").foregroundStyle(Theme.danger).fontWeight(.bold)
                        default: Image(systemName: "circle").foregroundStyle(Theme.fgSubtle)
                        }
                        Text(state == "failed" ? "\(failedServer?.node ?? "") did not upgrade: \(failedServer?.detail ?? "")"
                             : state == "done" ? labels[p]?.1 ?? "" : labels[p]?.0 ?? "")
                            .font(.subheadline.weight(state == "active" ? .medium : .regular))
                            .foregroundStyle(state == "todo" ? Theme.fgSubtle : Theme.fg)
                    }
                    .frame(minHeight: 22)
                }
            }
        }
    }

    private func celebration(_ done: (from: String, to: String, servers: Int, seconds: Int?)) -> some View {
        let facts = [done.from.isEmpty ? done.to : "\(done.from) → \(done.to)",
                     done.servers > 1 ? "\(done.servers) servers" : nil,
                     done.seconds.map { $0 < 90 ? "\($0) s" : "\(Int((Double($0) / 60).rounded())) min" }].compactMap { $0 }
        return VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(Theme.success)
                .symbolEffect(.bounce, options: .nonRepeating)
            Text("Servera is on \(done.to)").font(.title3.weight(.semibold)).foregroundStyle(Theme.fg)
            Text(facts.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.fgMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .sensoryFeedback(.success, trigger: done.to)
    }

    // MARK: Notes, servers, the last upgrade, the terminal

    @ViewBuilder
    private func notes(_ v: SetVersion) -> some View {
        // Every release an upgrade brings, newest first; when up to date, the running one's (ADR 0069).
        if v.updateAvailable, let latest = v.latest {
            ForEach(v.behind.isEmpty ? [latest] : v.behind) { r in
                releaseNotes(r, info: "Released \(setDate(r.publishedAt)). Read it for anything to do before upgrading.")
            }
        } else if let installed = v.installed {
            releaseNotes(installed, info: v.upgradedAt.map { "Installed \(setDate($0)); released \(setDate(installed.publishedAt))." }
                         ?? "Released \(setDate(installed.publishedAt)).")
        }
    }

    private func releaseNotes(_ r: SetRelease, info: String) -> some View {
        SetSection(title: "What’s new in \(r.version)", info: info) {
            if let url = URL(string: r.url) {
                Link(destination: url) { Label("Release page", systemImage: "arrow.up.right").font(.caption.weight(.medium)) }
                    .foregroundStyle(Theme.fgMuted)
            }
        } content: {
            SetReleaseNotes(text: r.notes)
        }
    }

    private func servers(_ v: SetVersion, _ u: SetUpgrade) -> some View {
        let behind = u.nodes.filter { !$0.controlPlane && !Self.same($0.version, v.current) }
        let nodes = u.nodes.sorted { $0.controlPlane && !$1.controlPlane }
        return SetSection(title: "Servers",
                          info: "Each server runs an agent; it should run the same version as Servera. Servers are upgraded one at a time, each going back on its own if its new agent does not connect.") {
            if u.nodesRunning {
                Text("Upgrading \(u.nodesCurrent ?? "")…").font(.caption).foregroundStyle(Theme.fgMuted)
            } else if !behind.isEmpty, !v.updateAvailable, Self.isRelease(v.current) {
                SmallButton(title: behind.count == 1 ? "Upgrade Server" : "Upgrade \(behind.count) Servers") {
                    confirming = .servers(v.current)
                }
            }
        } content: {
            CardList {
                ForEach(nodes) { n in
                    let failed = u.nodesDone.first { $0.node == n.name && !$0.ok }
                    let working = u.nodesRunning && u.nodesCurrent == n.name
                    let (label, tone): (String, Color) = working ? ("Upgrading…", Theme.change)
                        : failed != nil ? (failed?.detail ?? "Upgrade failed", Theme.danger)
                        : !n.online ? ("Offline", Theme.fgSubtle)
                        : n.controlPlane || Self.same(n.version, v.current) ? ("Up to date", Theme.success)
                        : ("Older agent", Theme.warning)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n.name).font(.subheadline.weight(.medium)).foregroundStyle(Theme.fg).lineLimit(1)
                            Text("\(n.version.isEmpty ? "unknown" : n.version)\(n.controlPlane ? " · runs Servera" : "")")
                                .font(.caption.monospaced()).foregroundStyle(Theme.fgMuted).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        SetStateLabel(text: label, tone: tone)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                }
            }
        }
    }

    private func lastUpgrade(_ u: SetUpgrade, _ st: SetUpgrade.Status, current: String) -> some View {
        SetLastUpgrade(u: u, st: st, current: current)
    }

    private func terminal(_ v: SetVersion, _ latest: SetRelease, _ command: String, others: Int) -> some View {
        SetSection("From a terminal",
                   info: "The same upgrade the button runs, on the server that runs Servera. It backs up Servera’s database first, keeps apps running, and goes back to \(v.current) on its own if the new version does not start.") {
            VStack(alignment: .leading, spacing: 14) {
                SetCodeBlock(title: "Server that runs Servera", code: command)
                if others > 0 {
                    SetCodeBlock(title: others == 1 ? "Then on the other server" : "Then on each of the other \(others) servers",
                                 code: "sudo /opt/servera/upgrade.sh --agent-only --version \(latest.version)")
                }
            }
        }
    }

    // MARK: Loading and the rules

    private func load() async {
        let client = session.client
        async let v: Result<SetVersion, Error> = setFetch(client, "/system/version")
        async let u: Result<SetUpgrade, Error> = setFetch(client, "/system/upgrade")
        let (vr, ur) = await (v, u)
        // Servera restarting on the new version answers with errors while an upgrade is watched.
        if watching, case .failure = vr { restarting = true; return }
        restarting = false
        version = setApply(vr, to: version)
        if case .success(let fresh) = ur { upgrade = fresh }
        await markSeen()
    }

    /// Reading the new version's notes here closes the dashboard's "Updated" notice (ADR 0069), once
    /// it is decided whether to celebrate.
    private func markSeen() async {
        guard let v = version.value, !watching, !v.updateAvailable, v.installed != nil, v.upgradedAt != nil,
              v.notice?.seen != v.current, Self.upgradedJustNow(v, upgrade) == nil else { return }
        struct Body: Encodable, Sendable { let seen: String }
        if let fresh: SetVersion = try? await session.client.call("POST", "/system/version/notice", body: Body(seen: v.current)) {
            version = .loaded(fresh)
        }
    }

    private func start(_ ask: SetUpgradeAsk, password: String, code: String?) async throws {
        switch ask {
        case .servera(let version, _):
            struct Body: Encodable, Sendable { let version: String; let password: String; let code: String? }
            try await session.client.send("POST", "/system/upgrade", body: Body(version: version, password: password, code: code))
        case .servers:
            struct Body: Encodable, Sendable { let password: String; let code: String? }
            try await session.client.send("POST", "/system/upgrade/nodes", body: Body(password: password, code: code))
        }
    }

    private func check() async {
        checking = true
        checkError = nil
        defer { checking = false }
        do {
            let fresh: SetVersion = try await session.client.call("POST", "/system/version/check", body: Empty())
            version = .loaded(fresh)
            checked = true
            try? await Task.sleep(for: .seconds(1.8))
            checked = false
        } catch {
            checkError = error.localizedDescription
        }
    }

    static func isRelease(_ v: String) -> Bool { v.range(of: #"^v?\d+\.\d+\.\d+"#, options: .regularExpression) != nil }
    static func same(_ a: String, _ b: String) -> Bool { a.replacingOccurrences(of: "^v", with: "", options: .regularExpression) == b.replacingOccurrences(of: "^v", with: "", options: .regularExpression) }

    /// Whether an upgrade is under way: Servera's own, or the other servers' after it (ADR 0070).
    static func underWay(_ u: SetUpgrade?) -> Bool {
        guard let u else { return false }
        return (u.status?.state == "running" && !u.stale) || u.nodesRunning || u.plan?.phase == "servera" || u.plan?.phase == "servers"
    }

    /// Which step the upgrade is on, from the upgrader's own step line and the servers' progress.
    static func phase(_ u: SetUpgrade?, restarting: Bool, target: String) -> String {
        if u?.nodesRunning == true || u?.plan?.phase == "servers" { return "servers" }
        if let st = u?.status, st.state == "succeeded", same(st.version, target) { return "servers" }
        if restarting { return "restart" }
        let step = u?.status?.step ?? ""
        if step.range(of: #"^backing up"#, options: [.regularExpression, .caseInsensitive]) != nil { return "backup" }
        if step.range(of: #"^(switching|starting servera|waiting|checking)|healthy"#, options: [.regularExpression, .caseInsensitive]) != nil { return "restart" }
        return "download"
    }

    /// The upgrade to celebrate: one that ended in the last half hour, not yet seen (lib/upgrade.ts).
    static func upgradedJustNow(_ v: SetVersion, _ u: SetUpgrade?) -> (from: String, to: String, servers: Int, seconds: Int?)? {
        guard let u, v.notice?.seen != v.current else { return nil }
        let recent = { (at: Date?) in at.map { Date.now.timeIntervalSince($0) < 30 * 60 } ?? false }
        if let plan = u.plan, same(plan.version, v.current) {
            guard plan.phase == "done", recent(plan.finishedAt) else { return nil }
            let seconds = plan.finishedAt.flatMap { end in plan.startedAt.map { Int(end.timeIntervalSince($0).rounded()) } }
            return (plan.from ?? "", v.current, u.nodes.count, seconds)
        }
        guard recent(v.upgradedAt), let st = u.status, st.state == "succeeded", same(st.version, v.current) else { return nil }
        let parse = { (s: String) in ISO8601DateFormatter.withFraction.date(from: s) ?? ISO8601DateFormatter.plain.date(from: s) }
        let seconds = parse(st.updatedAt).flatMap { end in parse(st.startedAt).map { Int(end.timeIntervalSince($0).rounded()) } }
        return (st.from, v.current, 1, seconds)
    }
}

/// How the last upgrade went, with its log.
private struct SetLastUpgrade: View {
    let u: SetUpgrade
    let st: SetUpgrade.Status
    let current: String
    @State private var open: Bool?

    var body: some View {
        let bad = u.stale || st.state == "failed" || st.state == "rolled-back"
        let shown = open ?? bad
        let (label, tone): (String, Color) = u.stale || st.state == "failed" ? ("Did not finish", Theme.danger)
            : st.state == "rolled-back" ? ("Went back", Theme.warning) : ("Succeeded", Theme.success)
        let updated = ISO8601DateFormatter.withFraction.date(from: st.updatedAt) ?? ISO8601DateFormatter.plain.date(from: st.updatedAt)
        SetSection("Last upgrade", info: "The database backup taken before each upgrade is kept on the server that runs Servera.") {
            VStack(alignment: .leading, spacing: 12) {
                CardList {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(st.from.isEmpty ? "…" : st.from) → \(st.version)\(st.state == "rolled-back" ? ", back on \(st.from.isEmpty ? current : st.from)" : "")")
                                .font(.subheadline.monospaced()).foregroundStyle(Theme.fg).lineLimit(1)
                            Text(setRelative(updated)).font(.caption).foregroundStyle(Theme.fgMuted)
                        }
                        Spacer(minLength: 8)
                        SetStateLabel(text: label, tone: tone)
                        if !st.log.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button(shown ? "Hide Log" : "Log") { withAnimation(.snappy) { open = !shown } }
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.fg)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                if shown, !st.log.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { SetLogText(text: st.log) }
            }
        }
    }
}

/// An upgrader's log, as it wrote it.
private struct SetLogText: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(.caption2.monospaced())
                .foregroundStyle(Theme.fgMuted)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .frame(maxHeight: 320)
        .background(Theme.surface2, in: .rect(cornerRadius: Theme.card))
    }
}

/// A command to run, with its title and Copy.
struct SetCodeBlock: View {
    let title: String
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(Theme.fgSubtle)
            SetCopyField(value: code, label: "Copy the command")
        }
    }
}

/// A release's notes, folded to their first part until asked for when they are long.
private struct SetReleaseNotes: View {
    let text: String
    @State private var all = false
    @State private var height: CGFloat = 0
    private let fold: CGFloat = 260

    var body: some View {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("No notes for this release.").font(.subheadline).foregroundStyle(Theme.fgMuted)
        } else {
            let long = height > fold + 40
            VStack(alignment: .leading, spacing: 8) {
                SetMarkdown(text: text)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    .frame(maxHeight: long && !all ? fold : nil, alignment: .top)
                    .clipped()
                    .overlay(alignment: .bottom) {
                        if long && !all {
                            LinearGradient(colors: [Theme.bg.opacity(0), Theme.bg], startPoint: .top, endPoint: .bottom).frame(height: 80)
                                .allowsHitTesting(false)
                        }
                    }
                if long {
                    Button(all ? "Show less" : "Show all notes") { withAnimation(.snappy) { all.toggle() } }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.fgMuted)
                }
            }
        }
    }
}

/// Markdown as release notes write it: headings, lists, code and paragraphs, with inline styles.
struct SetMarkdown: View {
    let text: String

    private enum Block: Hashable {
        case heading(Int, String)
        case item(String)
        case code(String)
        case paragraph(String)
    }

    private var blocks: [Block] {
        var out: [Block] = []
        var paragraph: [String] = []
        var code: [String]?
        func flush() {
            if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: " "))); paragraph = [] }
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let lines = code { out.append(.code(lines.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.isEmpty { flush(); continue }
            if let match = line.firstMatch(of: /^(#{1,6})\s+(.+)$/) {
                flush()
                out.append(.heading(match.1.count, String(match.2)))
            } else if let match = line.firstMatch(of: /^[-*]\s+(.+)$/) {
                flush()
                out.append(.item(String(match.1)))
            } else if case .item(let last)? = out.last, raw.hasPrefix("  "), paragraph.isEmpty {
                out[out.count - 1] = .item(last + " " + line)
            } else {
                paragraph.append(line)
            }
        }
        if let lines = code { out.append(.code(lines.joined(separator: "\n"))) }
        flush()
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let text):
                    inline(text).font(level <= 2 ? .headline : .subheadline.weight(.semibold)).foregroundStyle(Theme.fg).padding(.top, 6)
                case .item(let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(Theme.fgSubtle)
                        inline(text).foregroundStyle(Theme.fg).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.subheadline)
                case .code(let text):
                    Text(text).font(.caption.monospaced()).foregroundStyle(Theme.fgMuted)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
                case .paragraph(let text):
                    inline(text).font(.subheadline).foregroundStyle(Theme.fg).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(Theme.fg)
    }

    private func inline(_ text: String) -> Text {
        let attributed = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        return Text(attributed)
    }
}

/// An upgrade waiting for the password: Servera to a release (then its other servers), or the
/// servers to the version Servera runs.
enum SetUpgradeAsk: Identifiable {
    case servera(String, others: Int)
    case servers(String)

    var id: String {
        switch self {
        case .servera(let v, _): "servera-\(v)"
        case .servers(let v): "servers-\(v)"
        }
    }

    var title: String {
        switch self {
        case .servera(let v, _): "Upgrade to \(v)?"
        case .servers(let v): "Upgrade the servers to \(v)?"
        }
    }

    var message: String {
        switch self {
        case .servera(_, let others):
            let them = others == 0 ? "Servera moves" : "Servera, then its \(others == 1 ? "other server" : "\(others) other servers"), move"
            return "\(them) to it, with a backup first. Apps keep running."
        case .servers:
            return "Each server restarts its agent on the new version; its apps keep running."
        }
    }

    var action: String {
        switch self {
        case .servera: "Upgrade"
        case .servers: "Upgrade Servers"
        }
    }
}
