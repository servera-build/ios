import SwiftUI

/// Settings → Backups, for the installation's administrators: where copies go, the key that opens them,
/// what is backed up of everything there is, and Servera's own backup. What is wrong comes first; every
/// row opens what there is to say or do about it.
struct InstallationBackupsPane: View {
    @Environment(Session.self) private var session
    @Environment(\.isWide) private var wide
    @State private var model = InstallationBackups()
    @State private var open: Ask?
    /// The storage has just taken a test file.
    @State private var connected = 0

    private enum Ask: String, Identifiable {
        case storage, remove, kit, coverage, own
        var id: Self { self }
    }

    private struct Line: Identifiable {
        let id: Ask
        var bad = false
        let row: AnyView
    }

    var body: some View {
        Groups {
            if let failure = model.failure, model.overview == nil {
                PageError(failure, title: "Backups could not be read") { await model.load(session.client) }
            } else if let o = model.overview, model.read {
                let list = lines(o)
                Pane { ForEach(list.filter(\.bad) + list.filter { !$0.bad }) { $0.row } }
            } else { SkeletonRows(4) }
        }
        .readsAgain { await model.load(session.client) }
        .task(id: model.pace) {
            while !Task.isCancelled {
                await model.load(session.client)
                try? await Task.sleep(for: .seconds(model.pace))
            }
        }
        .dialog(item: $open, size: open == .coverage ? .large : open == .remove ? .small : .medium) { ask in
            switch ask {
            case .storage:
                StorageDialog(current: model.target, trouble: model.overview?.note.bad == true ? model.overview?.failedReason : nil, saved: saved, remove: { open = .remove })
            case .remove: if let target = model.target { RemoveStorageQuestion(target: target) { await model.load(session.client) } }
            case .kit: RecoveryKitDialog(savedAt: model.overview?.kitSavedAt, target: model.target) { model.overview?.kitSavedAt = $0 }
            case .coverage: CoverageDialog(title: CoverageSummary(model.covered).title, rows: model.covered)
            case .own: OwnBackupsDialog(model: model)
            }
        }
    }

    private func saved() async {
        await model.load(session.client)
        withAnimation(.surface) { connected += 1 }
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation(.surface) { connected -= 1 }
        }
    }

    private func lines(_ o: InstallationBackups.Overview) -> [Line] {
        var out = [copies(o), kit(o)]
        if let failure = model.coverageFailure { out.append(unread(.coverage, "Databases and volumes", failure)) } else if model.coverage != nil {
            let all = CoverageSummary(model.covered)
            out.append(Line(id: .coverage, bad: all.tone == .danger, row: AnyView(
                Row(all.title, note: all.note, tone: all.tone, value: all.value + (all.counts && wide ? " backed up" : ""), action: model.covered.isEmpty ? nil : { open = .coverage })
            )))
        }
        out.append(own())
        return out
    }

    private func copies(_ o: InstallationBackups.Overview) -> Line {
        guard let target = model.target else {
            return Line(id: .storage, row: AnyView(Row("Copies elsewhere", note: "Losing a server would lose its backups too", tone: .warning) {
                Button("Set Up…") { open = .storage }.buttonStyle(.pill(.primary, .small))
            }))
        }
        let note = o.note
        return Line(id: .storage, bad: note.bad, row: AnyView(
            Row("Copies elsewhere", note: note.text, tone: note.bad ? .danger : nil,
                value: connected > 0 ? "Connected" : (wide ? target.name : target.short) + (wide ? o.lastOffsite.map { ", \(Format.ago($0))" } ?? "" : "")) { open = .storage }
        ))
    }

    private func kit(_ o: InstallationBackups.Overview) -> Line {
        if model.target != nil, o.kitSavedAt == nil {
            return Line(id: .kit, row: AnyView(Row("Recovery kit", note: "Not saved yet", tone: .warning) {
                Button("Save…") { open = .kit }.buttonStyle(.pill(.primary, .small))
            }))
        }
        return Line(id: .kit, row: AnyView(Row("Recovery kit", value: o.kitSavedAt.map { "Saved \(Format.date($0))" } ?? "Not saved") { open = .kit }))
    }

    private func own() -> Line {
        let title = "Servera’s own backup"
        if let failure = model.ownFailure { return unread(.own, title, failure) }
        let list = model.own ?? [], note = OwnBackup.note(list)
        return Line(id: .own, bad: note != nil, row: AnyView(
            Row(title, note: note, tone: .danger, value: model.making != nil ? "Backing up…" : list.first(where: \.good).map { BackupTime.moment($0.createdAt) } ?? "None yet") { open = .own }
                .valued(model.making != nil ? .warning : nil)
        ))
    }

    private func unread(_ id: Ask, _ title: String, _ failure: String) -> Line {
        Line(id: id, bad: true, row: AnyView(Row(title, note: failure, tone: .danger) {
            WorkButton("Try Again", .secondary, .small) { await model.load(session.client) }
        }))
    }
}

/// What the installation knows of all its backups.
@MainActor
@Observable
final class InstallationBackups {
    /// GET /settings/backups/overview.
    struct Overview: Decodable, Sendable, Equatable {
        var lastOffsite: Date?
        let waiting: Int?
        let failed: Int?
        /// Databases whose latest changes did not arrive; an older installation does not say.
        let logsFailed: Int?
        /// Why the newest of those failed; an older installation does not say.
        let failedReason: String?
        var kitSavedAt: Date?
        /// Since when a backup of Servera itself is being made; an older installation does not say.
        var ownBackupSince: Date?

        /// Whether the backups arrive at the storage, when there is something to say.
        var note: (text: String?, bad: Bool) {
            var missing: [String] = []
            if let failed, failed > 0 { missing.append(Format.plural(failed, "backup")) }
            if let logsFailed, logsFailed > 0 { missing.append("the latest changes of \(Format.plural(logsFailed, "database"))") }
            if !missing.isEmpty {
                let why = StorageProblem(failedReason ?? "").map { "\($0.summary): " } ?? ""
                return (BackupTime.sentence("\(why)\(missing.joined(separator: " and ")) did not arrive"), true)
            }
            if let waiting, waiting > 0 { return ("\(Format.plural(waiting, "backup")) \(waiting == 1 ? "is" : "are") on the way", false) }
            return (lastOffsite == nil ? "Nothing was copied yet" : nil, false)
        }
    }

    var overview: Overview?
    private(set) var target: StorageTarget?
    private(set) var failure: String?
    /// Nil on an installation that does not list it.
    private(set) var coverage: [BackedUp]?
    private(set) var coverageFailure: String?
    private(set) var own: [OwnBackup]?
    private(set) var ownFailure: String?
    /// Everything was asked for once.
    private(set) var read = false
    /// Since when one of Servera itself is being made. It is said until the list has it.
    private(set) var making: Date?
    /// The one that has just been made.
    private(set) var made: OwnBackup.ID?
    /// It was asked for, and the answer has not come: an older installation answers once it is made.
    @ObservationIgnored private var asking = false
    @ObservationIgnored private var client: APIClient?

    var covered: [Covered] { Covered.all(coverage ?? [], elsewhere: target != nil) }
    /// Copies are on their way; the newest of Servera's own follows to a new storage within a minute.
    var waits: Bool {
        guard target != nil else { return false }
        if overview?.note.text != nil { return true }
        return own?.first(where: \.good)?.offsite.map { $0 != "uploaded" } == true
    }

    /// Seconds until everything is read again.
    var pace: Double { making != nil ? 1.5 : waits ? 5 : 60 }

    func load(_ client: APIClient) async {
        self.client = client
        async let overview: Overview = client.get("/settings/backups/overview")
        async let state: StorageState = client.get("/settings/backup-target")
        async let coverage: [BackedUp] = client.get("/settings/backups/coverage")
        async let own: [OwnBackup] = client.get("/settings/control-plane-backups")
        do {
            let (o, t) = try await (overview, state)
            withAnimation(read ? .surface : nil) { self.overview = o; target = t.target }
            failure = nil
        } catch { if !Self.cancelled(error) { failure = Unread.why(error) } }
        do {
            self.coverage = try await coverage
            coverageFailure = nil
        } catch let error as APIError where [404, 405].contains(error.status) { coverageFailure = nil } catch {
            if !Self.cancelled(error), self.coverage == nil { coverageFailure = Unread.why(error) }
        }
        do {
            try await follow(own)
            ownFailure = nil
        } catch { if !Self.cancelled(error), self.own == nil { ownFailure = Unread.why(error) } }
        if !Task.isCancelled { read = true }
    }

    /// The list, and what it and the overview say of the one that is being made.
    private func follow(_ list: [OwnBackup]) async throws {
        var list = list
        switch OwnBackup.next(making: making, asking: asking, running: overview?.ownBackupSince) {
        case .runs(let since): if making != since { withAnimation(.surface) { making = since } }
        case .ended:
            // The list may be from before its end.
            if let client { list = try await client.get("/settings/control-plane-backups") }
            withAnimation(.surface) {
                made = list.first.flatMap { $0.id == own?.first?.id ? nil : $0.id }
                making = nil
            }
        case .none: break
        }
        own = list
    }

    /// Makes one more. The server makes it to its end whether or not anybody watches, and says since when.
    func backUp(toasts: Toasts) async {
        guard let client, making == nil else { return }
        asking = true
        withAnimation(.surface) { making = .now }
        var failed: Error?
        do { try await client.send("POST", "/settings/control-plane-backups", query: ["wait": "false"]) } catch { failed = error }
        asking = false
        await load(client)
        // One that was already being made is what was asked for.
        if let failed, overview?.ownBackupSince == nil, !Self.cancelled(failed) {
            withAnimation(.surface) { making = nil }
            toasts.fail("Servera was not backed up. \(BackupTime.sentence(Unread.why(failed)))")
        }
    }

    private static func cancelled(_ error: Error) -> Bool { error is CancellationError || (error as? URLError)?.code == .cancelled }
}
