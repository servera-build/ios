import SwiftUI

/// GET /settings/control-plane-backups: a backup of Servera's own database, newest first.
struct OwnBackup: Decodable, Sendable, Equatable, Identifiable {
    let location: String
    let sizeBytes: Double?
    let createdAt: Date
    /// uploaded, pending, failed or none.
    let offsite: String?
    let error: String?

    var id: String { location }
    private var failed: Bool { !(error ?? "").isEmpty }
    /// One that only did not reach the storage elsewhere can still be restored here.
    var good: Bool { !failed || offsite == "failed" }

    enum Turn: Equatable { case none, runs(Date), ended }

    /// What becomes of the one that is said to be made, once the installation was asked: `running` is
    /// since when it makes one, `asking` that it has not answered yet whether it does.
    static func next(making: Date?, asking: Bool, running: Date?) -> Turn {
        if let running { return .runs(running) }
        return making == nil || asking ? .none : .ended
    }

    /// What was wrong with the last one.
    static func note(_ list: [OwnBackup]) -> String? {
        guard let last = list.first, last.failed || last.offsite == "failed" else { return nil }
        return last.offsite == "failed" ? "The last one was not copied elsewhere" : "The last one failed"
    }
}

/// The backups of Servera's own database, and one more now.
struct OwnBackupsDialog: View {
    let model: InstallationBackups
    @State private var all = false
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let list = model.own ?? [], shown = all ? list.count : 5
        DialogFrame("Servera’s Own Backup", text: "Projects, settings and variables, daily. 14 are kept.") {
            if model.making != nil || !list.isEmpty {
                DialogScroll {
                    Pane {
                        if let since = model.making { BackupLine(at: since, now: .now, value: "Backing up…", tone: .warning) { EmptyView() } }
                        ForEach(list.prefix(shown)) { b in
                            BackupLine(at: b.createdAt, now: .now, note: note(b), noteTone: (b.error ?? "").isEmpty ? nil : .danger,
                                       value: !b.good ? "Failed" : b.offsite == "failed" ? "Not copied" : Format.bytes(b.sizeBytes),
                                       tone: !b.good || b.offsite == "failed" ? .danger : nil) { EmptyView() }
                                .fresh(model.made == b.id && (b.error ?? "").isEmpty)
                        }
                        if list.count > shown { ActionRow("Show \(list.count - shown) More", icon: .chevronDown) { withAnimation(.surface) { all = true } } }
                    }
                }
            }
        } footer: {
            WorkButton("Back Up Now", .primary) { await model.backUp(toasts: toasts) }.disabled(model.making != nil)
        }
    }

    /// Why it failed, or did not reach the storage elsewhere, or was never copied there.
    private func note(_ b: OwnBackup) -> String? {
        if b.offsite == "failed" { return StorageProblem.fault(b.error ?? "") }
        if let error = b.error, !error.isEmpty { return error }
        return model.target != nil && b.offsite == "none" ? "On this server only" : nil
    }
}
