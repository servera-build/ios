import SwiftUI

/// What a page of backups asks over itself.
enum BackupAsk: Identifiable {
    /// Which backup to go back to.
    case backup(KeptBackup)
    case tests, load, schedule, recoveryOff

    var id: String {
        switch self {
        case .backup(let b): "backup-\(b.id)"
        case .tests: "tests"
        case .load: "load"
        case .schedule: "schedule"
        case .recoveryOff: "recovery-off"
        }
    }
}

/// Which moment to go back to: the last before a change, or that of a backup picked in the list.
struct MomentAsk: Identifiable {
    var first: KeptBackup?
    var id: String { first?.id ?? "" }
}

extension BackupSubject {
    /// What putting a backup back does to what is there now.
    var consequence: String {
        if isVolume { return "Its files become what they were then, and \(service.name) stops meanwhile. What it holds now is backed up first." }
        return "Its \(things) become what they were then. \(outlives)"
    }

    private var things: String { service.database?.engine == "mongo" ? "collections" : "tables" }

    /// What of a database is still there after a backup was put back over it.
    var outlives: String { "\(things.sentence) made after that are kept. What it holds now is backed up first." }
}

/// On a phone, its owner says once more that it is them before data is brought back.
@MainActor
func confirmsRestore(_ name: String) async -> Bool {
    #if os(iOS)
    return await OwnerCheck.confirm("Restore \(name)", asked: true)
    #else
    return true
    #endif
}

/// Restore, for what can only go back to a backup: which one, over what is there now.
struct RestoreFromList: View {
    let subject: BackupSubject
    let list: [KeptBackup]
    let restore: (KeptBackup) -> Void
    @State private var chosen: String
    /// Restore was pressed while nothing can be put back.
    @State private var refused = false
    @Environment(\.dismiss) private var dismiss

    init(subject: BackupSubject, list: [KeptBackup], first: KeptBackup, restore: @escaping (KeptBackup) -> Void) {
        self.subject = subject
        self.list = list.filter { $0.own && $0.good }
        self.restore = restore
        _chosen = State(initialValue: first.id)
    }

    var body: some View {
        let can = subject.running || subject.isVolume
        DialogFrame("Restore \(subject.name)") {
            VStack(alignment: .leading, spacing: 16) {
                FormField("To the backup from") {
                    PickerButton("To the backup from", selection: $chosen, options: list.map { ($0.id, "\(BackupTime.moment($0.createdAt)) · \(Format.bytes($0.sizeBytes))") }, asField: true)
                }
                if can {
                    Text(subject.consequence).type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
                } else if refused {
                    Text("Start \(subject.name) first: a backup is put back into a database that runs.").type(.caption).foregroundStyle(.danger).fixedSize(horizontal: false, vertical: true)
                }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Restore", .danger) {
                guard can else { return withAnimation(.surface) { refused = true } }
                guard let backup = list.first(where: { $0.id == chosen }), await confirmsRestore(subject.name) else { return }
                dismiss()
                restore(backup)
            }
        }
    }
}

/// What the last test restores found, and one more now.
struct RestoreTestsDialog: View {
    let keeper: BackupKeeper
    let engine: String?
    let member: Bool
    /// There is a backup to test.
    let possible: Bool
    @State private var shown = 5
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isWide) private var wide
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let list = keeper.tests ?? []
        DialogFrame("Test Restores", text: "Restores the newest backup into a separate database, counts what is in it and throws it away.") {
            if !list.isEmpty {
                DialogScroll {
                    Pane {
                        ForEach(list.prefix(shown)) { t in
                            BackupLine(at: t.startedAt, now: keeper.now, note: t.failed ? BackupReason.of(t.detail) : nil, noteTone: .danger,
                                       value: t.running ? "Testing…" : t.failed ? "Failed" : found(t), tone: t.running ? .warning : t.failed ? .danger : nil) { EmptyView() }
                        }
                        if list.count > shown { ActionRow("Show \(min(list.count - shown, 20)) More", icon: .chevronDown) { withAnimation(.surface) { shown += 20 } } }
                    }
                }
            }
        } footer: {
            Button("Close") { dismiss() }.dialogButton(leaves: true)
            if member { WorkButton(keeper.testing ? "Testing…" : "Test Now", .primary) { await keeper.test(toasts: toasts) }.disabled(!possible || keeper.testing) }
        }
    }

    private func found(_ t: RestoreTest) -> String {
        (t.counted(engine: engine) ?? "Passed") + (wide ? t.durationMs.map { ", \(Format.duration($0 / 1000))" } ?? "" : "")
    }
}

/// Brings the data of a database that runs elsewhere into this one, in place of what it holds.
struct ImportDataDialog: View {
    let subject: BackupSubject
    let load: (String) -> Void
    @State private var address = ""
    @State private var wrong: String?
    @Environment(\.dismiss) private var dismiss

    /// Where each engine's data comes from most often, as its address is written.
    private var source: (address: String, railway: String) {
        switch subject.service.database?.engine {
        case "mysql": ("mysql://root:password@host:3306", "MYSQL_PUBLIC_URL")
        case "mongo": ("mongodb://user:password@host:27017", "MONGO_PUBLIC_URL")
        case "redis": ("redis://default:password@host:6379", "REDIS_PUBLIC_URL")
        default: ("postgresql://user:password@host:5432/railway", "DATABASE_PUBLIC_URL")
        }
    }

    private var written: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DialogFrame("Import Data", text: "Copies a database that runs elsewhere into \(subject.name), in place of what it holds now. That is backed up first.") {
            FormField("Its address", hint: subject.service.template == "mariadb" ? "It is used once and not kept." : "On Railway it is the variable \(source.railway). It is used once and not kept.",
                      error: wrong) {
                Field("Its address", text: $address, prompt: source.address, mono: true, secure: true, wrong: wrong != nil, focusesFirst: true)
                    .onChange(of: address) { wrong = nil }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Import", .danger) {
                wrong = written.isEmpty ? "Paste the address" : BackupReason.address(written, engine: subject.service.database?.engine ?? "postgres", railway: subject.service.template == "mariadb" ? nil : source.railway)
                guard wrong == nil else { return }
                guard await confirmsRestore(subject.name) else { return }
                dismiss()
                load(written)
            }
        }
    }
}

/// Any schedule, as cron writes it, with the next times it means.
struct ScheduleDialog: View {
    let save: (String) -> Void
    @State private var cron: String
    /// It was left, or saved, as it cannot be read.
    @State private var wrong = false
    @Environment(\.dismiss) private var dismiss

    init(current: String, save: @escaping (String) -> Void) {
        self.save = save
        _cron = State(initialValue: current)
    }

    var body: some View {
        let first = BackupSchedule.next(cron, after: .now), second = first.flatMap { BackupSchedule.next(cron, after: $0) }
        let hint = first.map { "In UTC. Next \(BackupTime.ahead($0))\(second.map { ", then \(BackupTime.ahead($0))" } ?? ""), in your time." }
            ?? "Minute, hour, day, month and weekday, in UTC."
        DialogFrame("Custom Schedule") {
            FormField("Cron expression", hint: hint, error: wrong ? "Use five fields for minute, hour, day, month and weekday, like 30 6 * * 1-5." : nil) {
                Field("Cron expression", text: $cron, prompt: "30 6 * * 1-5", mono: true, wrong: wrong, focusesFirst: true, submit: finish)
                    .onChange(of: cron) { wrong = false }
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    #endif
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Save", .primary) { finish() }.keyboardShortcut(.defaultAction)
        }
    }

    private func finish() {
        let written = cron.trimmingCharacters(in: .whitespaces)
        guard Schedule.isValid(written) else { return withAnimation(.surface) { wrong = true } }
        dismiss()
        save(written)
    }
}
