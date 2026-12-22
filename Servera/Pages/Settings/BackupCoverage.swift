import SwiftUI

/// GET /settings/backups/coverage: something that holds data, and what is kept of it.
struct BackedUp: Decodable, Sendable, Equatable {
    /// database, volume or bucket.
    let kind: String
    let projectId: String
    let project: String
    let environmentId: String
    let environment: String
    let serviceId: String
    let volumeId: String?
    let name: String
    let schedule: String?
    let running: Bool?
    let lastAt: Date?
    /// Why its newest backup failed.
    let error: String?
    /// A copy of it is at the storage elsewhere.
    let elsewhere: Bool?
}

struct Covered: Equatable, Identifiable {
    let item: BackedUp
    /// When its newest backup is from, or that there is none.
    let value: String
    /// Why it is not what one would expect.
    var note: String?
    var tone: Tone?

    var id: String { "\(item.projectId) \(item.environmentId) \(item.volumeId ?? item.serviceId) \(item.name)" }
    private var rank: Int { tone == .danger ? 0 : tone == .warning ? 1 : item.lastAt == nil ? 2 : 3 }

    /// `elsewhere` is whether copies go to another storage at all.
    init(_ item: BackedUp, elsewhere: Bool, now: Date = .now) {
        self.item = item
        value = item.lastAt.map { BackupTime.moment($0, now: now) } ?? "None"
        let schedule = item.schedule ?? ""
        if let error = item.error, !error.isEmpty {
            note = Self.plain(error)
            tone = .danger
        } else if item.kind == "bucket" {
            // A bucket's only backup is its copy elsewhere, made every hour.
            note = item.lastAt != nil ? nil : elsewhere ? "Its first copy is made within the hour" : "Backed up once copies go elsewhere"
        } else if schedule.isEmpty {
            note = item.lastAt == nil ? nil : "No backups are scheduled"
        } else if item.running != true {
            note = "It does not run, so none are made"
        } else if let last = item.lastAt {
            if let due = BackupSchedule.next(schedule, after: last), now > due.addingTimeInterval(2 * 3600) {
                note = "One was due \(BackupTime.inSentence(due, now: now))"
                tone = .warning
            } else if elsewhere, item.elsewhere != true { note = "On its own server only" }
        } else { note = "The first one is made with its schedule" }
    }

    /// What went wrong, without the tool that says it: "pg_dump: error: … FATAL:  the disk is full".
    static func plain(_ error: String) -> String {
        let tail = error.range(of: "FATAL:", options: .backwards).map { String(error[$0.upperBound...]) }
            ?? error.replacing(#/^\S+: (error|fatal): /#.ignoresCase(), with: "")
        let words = tail.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? error : BackupTime.sentence(words)
    }

    /// The whole list, what needs a look first; the rest stays in its projects' order.
    static func all(_ list: [BackedUp], elsewhere: Bool, now: Date = .now) -> [Covered] {
        list.map { Covered($0, elsewhere: elsewhere, now: now) }.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
    }
}

/// The list in one line.
struct CoverageSummary: Equatable {
    /// "Databases, volumes and buckets": what there is, so that nothing is named that is not there.
    let title: String
    /// "All 18", "16 of 18", "Nothing yet".
    let value: String
    /// Whose last backup failed, or else whose next one is late.
    var note: String?
    var tone: Tone?

    init(_ rows: [Covered]) {
        let nouns = [("database", "databases"), ("volume", "volumes"), ("bucket", "buckets")].filter { kind, _ in rows.contains { $0.item.kind == kind } }.map(\.1)
        let said = nouns.isEmpty ? "databases and volumes" : nouns.count > 1 ? "\(nouns.dropLast().joined(separator: ", ")) and \(nouns.last!)" : nouns[0]
        title = said.prefix(1).uppercased() + said.dropFirst()
        let total = rows.count, kept = rows.count { $0.item.lastAt != nil }
        value = total == 0 ? "Nothing yet" : kept < total ? "\(kept) of \(total)" : total == 1 ? "Backed up" : total == 2 ? "Both" : "All \(total)"
        let failed = rows.filter { $0.tone == .danger }, late = rows.filter { $0.tone == .warning }
        if !failed.isEmpty {
            tone = .danger
            note = "The last backup\(failed.count == 1 ? "" : "s") of \(Self.few(failed)) failed"
        } else if !late.isEmpty {
            tone = .warning
            note = "The next backup\(late.count == 1 ? "" : "s") of \(Self.few(late)) \(late.count == 1 ? "is" : "are") late"
        }
    }

    /// "Both", "All 18", "16 of 18": how many, where "backed up" can follow.
    var counts: Bool { value != "Nothing yet" && value != "Backed up" }

    /// "postgres in storefront and 2 others": most projects have a postgres.
    private static func few(_ rows: [Covered]) -> String {
        let more = rows.count - 1
        return "\(rows[0].item.name) in \(rows[0].item.project)" + (more == 0 ? "" : more == 1 ? " and 1 other" : " and \(more) others")
    }
}

/// Everything that holds data and what is kept of it, what needs a look first. Each leads to its backups.
struct CoverageDialog: View {
    let title: String
    let rows: [Covered]
    @State private var shown = 10
    @Environment(Route.self) private var route
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DialogFrame(title.replacing("volumes", with: "Volumes").replacing("buckets", with: "Buckets")) {
            DialogScroll {
                Pane {
                    ForEach(rows.prefix(shown)) { row in CoveredRow(row: row, place: place(of: row.item)) { open(row.item) } }
                    if rows.count > shown { ActionRow("Show \(min(rows.count - shown, 30)) More", icon: .chevronDown) { withAnimation(.surface) { shown += 30 } } }
                }
            }
        }
    }

    /// Its project; and the environment where the project has things in several of them.
    private func place(of b: BackedUp) -> String {
        rows.contains { $0.item.projectId == b.projectId && $0.item.environmentId != b.environmentId } ? "\(b.project), \(b.environment)" : b.project
    }

    private func open(_ b: BackedUp) {
        guard let project = UUID(uuidString: b.projectId) else { return }
        dismiss()
        route.go { p in
            p.leaveProject()
            p.page = nil
            p.home = .projects
            p.project = project
            p.environment = UUID(uuidString: b.environmentId)
            p.projectPlace = .services
            if let volume = b.volumeId.flatMap({ UUID(uuidString: $0) }) { p.volume = volume } else { p.service = UUID(uuidString: b.serviceId) }
            p.servicePlace = b.kind == "bucket" ? .overview : .backups
        }
    }
}

/// One of them: its name, whose it is, and its newest backup.
private struct CoveredRow: View {
    let row: Covered
    let place: String
    let open: () -> Void
    @Environment(\.isWide) private var wide

    var body: some View {
        Button(action: open) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    if wide {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            name.layoutPriority(1)
                            Text(place).type(.body).foregroundStyle(.fgMuted).lineLimit(1)
                        }
                    } else {
                        name
                        Text(place).type(.caption).foregroundStyle(.fgMuted).lineLimit(1)
                    }
                    if let note = row.note { Text(note).type(.caption).foregroundStyle(row.tone?.ink ?? .fgMuted).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.value).type(.body).monospacedDigit().foregroundStyle(.fgMuted).lineLimit(1).fixedSize()
                Chevron()
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: Size.row)
            .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
    }

    private var name: some View { Text(row.item.name).type(.body, .medium).foregroundStyle(.fg).lineLimit(1) }
}
