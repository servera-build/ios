import SwiftUI

/// Something that happened in an environment, in words: what was done, to which services, by whom,
/// and how it went.
struct Happening: Identifiable, Sendable {
    struct Change: Identifiable, Sendable {
        let id: UUID
        let name: String
        let rows: [Row]
        let deployment: UUID?
    }
    struct Row: Sendable { let name, value: String }

    let id: UUID
    let at: Date
    let title: String
    /// The title says all there is to say about what it changed.
    var whole = false
    var services: [String] = []
    /// Who did it, when a person did.
    var who: String?
    /// How far it is, while it is under way: "Building".
    var doing: String?
    /// Why nothing came of it: "Cancelled", "Skipped".
    var dropped: String?
    /// What went wrong.
    var problem: String?
    /// Nothing broke: the new version was held back.
    var held = false
    /// What it changed, service by service, and the deployment of each.
    var changes: [Change] = []
    /// The deployment it is, when it is only one.
    var only: (deployment: UUID, service: UUID)?
}

/// What the environment's activity is read from, page by page: the server's own list, or on an older
/// installation the changes that were deployed together and each service's deployments.
@MainActor
@Observable
final class HealthActivity {
    private struct Page: Decodable, Sendable { let entries: [Entry] }
    private struct Entry: Decodable, Sendable { let at: Date; let changeSet: ProjChangeSets.ChangeSet?; let deployment: Single? }
    private struct Single: Decodable, Sendable {
        let id, serviceId: UUID
        let service, status: String
        let statusDetail, trigger, author, image: String?
        let source: Deployment.Source?
    }

    private let client: APIClient
    private let path: String
    private let environment: [String: String]
    private(set) var all: [Happening]?
    /// Why it could not be read.
    private(set) var failure: String?
    private(set) var more = false
    private(set) var reading = false
    private var oldest: Date?
    @ObservationIgnored private var isOld = false

    private static let page = 30

    init(_ client: APIClient, project: UUID, environment: [String: String]) {
        self.client = client
        path = "/projects/\(project.uuidString.lowercased())"
        self.environment = environment
    }

    /// Reads the newest again, keeping the older pages that were asked for.
    func load(_ services: [CanvasService]) async {
        do {
            let names = Dictionary(services.map { ($0.id, $0.service.name) }) { a, _ in a }
            let (fresh, last, full) = try await isOld ? old(services, names) : page(nil, names)
            guard !Task.isCancelled else { return }
            if let all, let end = fresh.last?.at, !isOld {
                let kept = all.filter { $0.at < end }
                self.all = fresh + kept
                if kept.isEmpty { (oldest, more) = (last, full) }
            } else { all = fresh; (oldest, more) = (last, full) }
            failure = nil
        } catch let error as APIError where error.status == 404 && !isOld {
            isOld = true
            await load(services)
        } catch { if !Task.isCancelled, all == nil { failure = Unread.why(error) } }
    }

    func older(_ services: [CanvasService]) async {
        guard more, !reading, let oldest else { return }
        reading = true
        defer { reading = false }
        guard let (next, last, full) = try? await page(oldest, Dictionary(services.map { ($0.id, $0.service.name) }) { a, _ in a }) else { return }
        let known = Set((all ?? []).map(\.id))
        all = (all ?? []) + next.filter { !known.contains($0.id) }
        (self.oldest, more) = (last, full)
    }

    private func page(_ before: Date?, _ names: [UUID: String]) async throws -> ([Happening], Date?, Bool) {
        var query = environment
        query["before"] = before.map(LogSpan.text)
        let page: Page = try await client.get("\(path)/activity", query: query)
        return (page.entries.compactMap { Self.told($0, names) }, page.entries.last?.at, page.entries.count >= Self.page)
    }

    private func old(_ services: [CanvasService], _ names: [UUID: String]) async throws -> ([Happening], Date?, Bool) {
        let sets: ProjChangeSets = try await client.get("\(path)/change-sets", query: environment)
        let together = Set(sets.changeSets.flatMap { $0.deployments.map(\.id) })
        var entries = sets.changeSets.map { Entry(at: $0.createdAt, changeSet: $0, deployment: nil) }
        await withTaskGroup(of: [Entry].self) { group in
            for item in services where item.service.kind != "bucket" {
                group.addTask { [client, environment] in
                    let list: [Deployment] = (try? await client.get("/services/\(item.id.uuidString.lowercased())/deployments", query: environment)) ?? []
                    return list.filter { !together.contains($0.id) }.map { d in
                        Entry(at: d.createdAt, changeSet: nil, deployment: Single(id: d.id, serviceId: item.id, service: item.service.name, status: d.status.rawValue, statusDetail: d.statusDetail,
                                                                                 trigger: d.trigger, author: d.source?.authorName, image: d.image, source: d.source))
                    }
                }
            }
            for await list in group { entries += list }
        }
        entries.sort { $0.at > $1.at }
        return (entries.prefix(50).compactMap { Self.told($0, names) }, nil, false)
    }

    // MARK: In words

    private static func told(_ e: Entry, _ names: [UUID: String]) -> Happening? {
        if let d = e.deployment {
            var h = Happening(id: d.id, at: e.at, title: deed(d), services: [d.service], who: d.author.flatMap { $0.isEmpty ? nil : $0 }, only: (d.id, d.serviceId))
            outcome(&h, [(d.status, d.statusDetail, nil)])
            return h
        }
        guard let set = e.changeSet else { return nil }
        let of = Dictionary(set.deployments.map { ($0.serviceId, $0.id) }) { a, _ in a }
        func name(_ id: UUID) -> String { set.summary.first { $0.serviceId == id }?.name ?? names[id] ?? "A deleted service" }
        var touched: [UUID] = []
        for id in set.summary.map(\.serviceId) + set.deployments.map(\.serviceId) where !touched.contains(id) { touched.append(id) }
        let changes = touched.map { id in
            let s = set.summary.first { $0.serviceId == id }
            let rows = (s?.settings ?? []).map { c in
                let (was, now) = ChangeWords.values(c.path, c.from, c.to), a = was?.inOneLine, b = now?.inOneLine
                let next = b ?? ChangeWords.unset(c.path)
                return Happening.Row(name: ChangeWords.label(c.path), value: a.map { "\($0) → \(next)" } ?? next)
            } + (s?.variables ?? []).map { Happening.Row(name: $0.key, value: did[$0.change] ?? $0.change) }
                + (s?.shared ?? []).map { Happening.Row(name: $0.key, value: "\(did[$0.change] ?? $0.change), shared") }
            return Happening.Change(id: id, name: name(id), rows: rows, deployment: of[id])
        }
        let message = set.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let (words, whole) = changed(set.summary)
        var h = Happening(id: set.id, at: e.at, title: message.isEmpty ? words : message, services: touched.map(name), who: set.author.flatMap { $0.isEmpty ? nil : $0 }, changes: changes)
        // Changes the title tells whole are that deployment.
        if changes.count == 1, changes[0].rows.isEmpty || (message.isEmpty && whole) {
            h.whole = true
            if let id = changes[0].deployment { h.only = (id, changes[0].id) }
        }
        outcome(&h, set.deployments.map { ($0.status, $0.statusDetail, set.deployments.count > 1 ? name($0.serviceId) : nil) })
        return h
    }

    /// How it went: what went wrong comes first, then what is still under way, then that nothing came of it.
    static func outcome(_ h: inout Happening, _ all: [(status: String, detail: String?, service: String?)]) {
        let failures = all.filter { $0.status == "failed" || $0.status == "crashed" }
        if let failed = failures.first(where: { Words.held($0.detail) == nil }) ?? failures.first {
            if let held = Words.held(failed.detail) {
                h.problem = "\(failed.service.map { "\($0) was held back" } ?? "Held back"): \(held)"
                h.held = true
            } else {
                let why = CardFace.reason(of: failed.detail) ?? Words.deployment(failed.status).label
                h.problem = failed.service.map { "\($0): \(why)" } ?? why
            }
        } else if let busy = all.first(where: { Words.deployment($0.status).busy }) {
            h.doing = Words.deployment(busy.status).label
        } else if let first = all.first, all.allSatisfy({ $0.status == "cancelled" || $0.status == "skipped" }) {
            h.dropped = Words.deployment(first.status).label
        }
    }

    private static let did = ["added": "Added", "edited": "Changed", "removed": "Deleted"]

    /// A label inside a sentence: "Start command" is "start command", "CPU limit" stays.
    private static func lower(_ s: String) -> String { s.prefixMatch(of: #/[A-Z][a-z]/#) != nil ? s.prefix(1).lowercased() + s.dropFirst() : s }

    /// Things in a row, the first ones by name: "PORT, HOST and 3 more".
    static func listed(_ all: [String], most: Int = 3) -> String {
        if all.count < 2 { return all.first ?? "" }
        if all.count <= most { return "\(all.dropLast().joined(separator: ", ")) and \(all.last!)" }
        return "\(all.prefix(most - 1).joined(separator: ", ")) and \(all.count - most + 1) more"
    }

    /// The longest value that is said in a title.
    private static let short = 32

    /// What was changed, for changes nobody left a note with, and whether that is all there is to tell.
    private static func changed(_ summary: [ProjChangeSets.ChangeSet.Service]) -> (String, whole: Bool) {
        let settings = summary.flatMap(\.settings), variables = summary.flatMap { $0.variables + $0.shared }
        if let only = settings.first, settings.count == 1, variables.isEmpty {
            let name = lower(ChangeWords.label(only.path))
            let (was, now) = (ChangeWords.value(only.path, only.from)?.inOneLine, ChangeWords.value(only.path, only.to)?.inOneLine)
            if now == "on" || now == "off" { return ("Turned \(name) \(now ?? "")", true) }
            guard let now else { return ("Removed the \(name)", false) }
            // A command or a list of paths is read in what opens under it.
            if case .array? = only.to { return ("Changed the \(name)", false) }
            if now.count > short { return ("Changed the \(name)", false) }
            guard let was else { return ("Set \(name) to \(now)", true) }
            return was.count > short ? ("Set \(name) to \(now)", false) : ("Set \(name) from \(was) to \(now)", true)
        }
        var names: [String] = []
        for name in settings.map({ lower(ChangeWords.label($0.path)) }) + variables.map(\.key) where !names.contains(name) { names.append(name) }
        if names.isEmpty { return ("Deployed", false) }
        let same = settings.isEmpty && Set(variables.map(\.change)).count == 1
        return ("\(same ? did[variables[0].change] ?? "Changed" : "Changed") \(listed(names))", same && names.count <= 3 && summary.allSatisfy(\.shared.isEmpty))
    }

    /// An image as people name it: "postgres:18", without its registry's address and its digest.
    private static func image(_ ref: String) -> String {
        var parts = (ref.split(separator: "@").first.map(String.init) ?? "").split(separator: "/").map(String.init)
        if parts.count > 1, parts[0].contains(where: { ".:".contains($0) }) || parts[0] == "localhost" { parts.removeFirst() }
        return parts.joined(separator: "/").replacing(#/^library\//#, with: "")
    }

    private static let deeds = [
        "create": "Created", "import": "Imported", "redeploy": "Redeployed", "restore": "Put back after a failed deployment", "undelete": "Put back after it was deleted",
        "rebuild": "Database rebuilt", "recover": "Started again", "config": "Settings changed", "move": "Moved to another server", "move-rollback": "Moved back to its server",
        "failover": "Took over after its server was lost", "standby-follow": "Followed its database", "schedule": "Deployed on schedule", "data-import": "Data imported",
        "password-rotation": "Password changed", "bucket-credentials": "Bucket credentials changed", "bucket-recreated": "Bucket recreated",
    ]

    /// What a deployment did: the commit it brought, or what else it was for.
    private static func deed(_ d: Single) -> String {
        let sha = d.source?.commit ?? ""
        let image = sha.isEmpty ? image(d.source?.image.flatMap { $0.isEmpty ? nil : $0 } ?? d.image ?? "") : ""
        let first = d.source?.message?.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let commit = !first.isEmpty ? first : sha.isEmpty ? "" : "Commit \(sha.prefix(7))"
        switch d.trigger ?? "" {
        case "manual", "cli", "push", "": return !commit.isEmpty ? commit : image.isEmpty ? "Deployed" : "Deployed \(image)"
        case "rollback": return commit.isEmpty ? "Put back \(image.isEmpty ? "an earlier deployment" : image)" : "Put back “\(commit)”"
        case "image-update", "image-auto-update": return "Updated to \(image.isEmpty ? "a newer image" : image)"
        case let other: return deeds[other] ?? other.prefix(1).uppercased() + other.dropFirst().replacing("-", with: " ")
        }
    }
}

/// What changed in the environment and who changed it, newest first.
struct HealthActivityList: View {
    let project: ProjectModel
    @State private var activity: HealthActivity?
    @State private var shown = 5
    @State private var open: Set<UUID> = []
    @Environment(LiveChanges.self) private var live: LiveChanges?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let activity, let all = activity.all {
                // Before anything has happened there is nothing to tell.
                if !all.isEmpty || activity.more {
                    Pane("Activity") {
                        ForEach(all.prefix(shown)) { h in
                            HappeningRow(h: h, open: open.contains(h.id)) { withAnimation(.panel) { if open.remove(h.id) == nil { open.insert(h.id) } } }
                        }
                        if all.count > shown || activity.more {
                            ActionRow("Show More", icon: .chevronDown) {
                                withAnimation(.panel) { shown += 15 }
                                if shown > all.count { Task { await activity.older(project.services ?? []) } }
                            }
                            .disabled(activity.reading)
                        }
                    }
                }
            } else if let failure = activity?.failure {
                Pane("Activity") { Row("Activity", note: failure, tone: .danger) { WorkButton("Try Again", .secondary, .small) { await activity?.load(project.services ?? []) } } }
            } else { SkeletonRows(5) }
        }
        .task(id: phase == .background) {
            guard phase != .background else { return }
            if activity == nil { activity = HealthActivity(project.client, project: project.id, environment: project.query) }
            while !Task.isCancelled {
                await activity?.load(project.services ?? [])
                await LiveChanges.wait(live, seconds: 15, project: project.id)
            }
        }
    }
}

/// One thing that happened. A deployment leads to its page; changes deployed together open in their place.
private struct HappeningRow: View {
    let h: Happening
    let open: Bool
    let toggle: () -> Void
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide

    var body: some View {
        VStack(spacing: 0) {
            if h.whole, h.only == nil { line.accessibilityElement(children: .combine) } else {
                Button { if let only = h.only { go(only.deployment, only.service) } else { toggle() } } label: { line }
                    .buttonStyle(RowPressStyle())
                    .accessibilityValue(h.only == nil ? open ? "Expanded" : "Collapsed" : "")
            }
            if open, !h.whole {
                VStack(alignment: .leading, spacing: 16) { ForEach(h.changes) { change($0) } }
                    .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .clipped()
    }

    private var line: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                if wide {
                    HStack(spacing: 24) {
                        title.frame(maxWidth: .infinity, alignment: .leading)
                        about.type(.body).frame(width: 272, alignment: .leading)
                    }
                } else {
                    title
                    // Who and when share a line, and the time is the part that stays whole.
                    HStack(spacing: 0) {
                        about
                        Text(" · ").foregroundStyle(.fgMuted).accessibilityHidden(true)
                        when.fixedSize()
                    }
                    .type(.caption)
                }
                if let problem = h.problem { Text(problem).type(.caption).foregroundStyle(h.held ? .warning : .danger).lineLimit(2) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if wide { when.type(.body).lineLimit(1).frame(minWidth: 112, alignment: .trailing) }
            if h.only != nil { Chevron() } else if h.whole { Color.clear.frame(width: 12, height: 1) } else { Icon(.chevronDown, size: 16).foregroundStyle(.fgSubtle).rotationEffect(.degrees(open ? 180 : 0)).padding(.trailing, -4) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
        .contentShape(.rect)
    }

    private var when: some View { Text(h.doing ?? Format.ago(h.at)).monospacedDigit().foregroundStyle(h.doing == nil ? .fgMuted : .warning) }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(h.title).type(.body, .medium).foregroundStyle(.fg).lineLimit(wide ? 1 : 2)
            if let dropped = h.dropped { Text(dropped).type(.body).foregroundStyle(.fgMuted).fixedSize() }
        }
    }

    private var about: some View {
        Text([HealthActivity.listed(h.services), h.who].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.fgMuted).lineLimit(1)
    }

    /// What changed in one service, and the way to the deployment that brought it.
    private func change(_ c: Happening.Change) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let deployment = c.deployment {
                Button { go(deployment, c.id) } label: { HStack(spacing: 2) { Text(c.name).type(.caption, .medium).foregroundStyle(.fg).lineLimit(1); Icon(.chevronRight, size: 14).foregroundStyle(.fgSubtle) }.contentShape(.rect) }
                    .buttonStyle(.plain)
            } else { Text(c.name).type(.caption, .medium).foregroundStyle(.fg).lineLimit(1) }
            ForEach(Array(c.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(row.name).foregroundStyle(.fgMuted).lineLimit(1).truncationMode(.middle).frame(width: wide ? 208 : 128, alignment: .leading)
                    Text(row.value).foregroundStyle(.fg).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .type(.caption)
            }
        }
    }

    private func go(_ deployment: UUID, _ service: UUID) {
        route.go { p in
            p.leaveService()
            p.service = service
            p.servicePlace = .deployments
            p.deployment = deployment
        }
    }
}
