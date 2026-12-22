import SwiftUI

/// What a page of backups asks over itself.
enum BackupAsk: Identifiable {
    /// Which backup to go back to.
    case choose(KeptBackup)
    /// One picked in the list.
    case restore(KeptBackup)
    case tests, load, schedule, recoveryOff

    var id: String {
        switch self {
        case .choose(let b): "choose-\(b.id)"
        case .restore(let b): "restore-\(b.id)"
        case .tests: "tests"
        case .load: "load"
        case .schedule: "schedule"
        case .recoveryOff: "recovery-off"
        }
    }
}

extension BackupSubject {
    /// What putting a backup back does to what is there now.
    var consequence: String {
        if isVolume { return "Its files become what they were then, and \(service.name) stops meanwhile. What it holds now is backed up first." }
        let things = service.database?.engine == "mongo" ? "collections" : "tables"
        return "Its \(things) become what they were then; \(things) made since stay. What it holds now is backed up first."
    }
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

/// A backup picked in the list: over what is there, or, where point-in-time recovery reaches that far
/// back, into a new database beside it.
struct RestoreBackupDialog: View {
    let subject: BackupSubject
    let backup: KeptBackup
    let beside: Bool
    let over: () -> Void
    let apart: () -> Void
    @State private var replaces = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let when = BackupTime.inSentence(backup.createdAt)
        if beside {
            DialogFrame("Restore \(subject.name) to \(when)") {
                VStack(spacing: 8) {
                    Choice("Into a new database", text: "It stands beside this one. \(subject.name) itself is not changed.", on: !replaces) { replaces = false }
                    Choice("Over \(subject.name)", text: subject.running ? subject.consequence : "Only while it runs.", on: replaces) { replaces = true }
                        .disabled(!subject.running)
                        .opacity(subject.running ? 1 : 0.5)
                }
            } footer: {
                Button("Cancel") { dismiss() }.dialogButton(leaves: true)
                WorkButton("Restore", replaces ? .danger : .primary) {
                    guard await confirmsRestore(subject.name) else { return }
                    dismiss()
                    if replaces { over() } else { apart() }
                }
                .keyboardShortcut(.defaultAction)
            }
        } else {
            QuestionFrame("Restore \(subject.name) to \(when)?", text: subject.consequence, action: "Restore") {
                guard await confirmsRestore(subject.name) else { return }
                dismiss()
                over()
            }
        }
    }
}

/// For what can only go back to a backup: which one.
struct RestoreFromList: View {
    let subject: BackupSubject
    let list: [KeptBackup]
    let restore: (KeptBackup) -> Void
    @State private var chosen: String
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
                Text(can ? subject.consequence : "Start \(subject.name) first: a backup is put back into a database that runs.")
                    .type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Restore", .danger) {
                guard let backup = list.first(where: { $0.id == chosen }), await confirmsRestore(subject.name) else { return }
                dismiss()
                restore(backup)
            }
            .disabled(!can)
        }
    }
}

/// What the last test restores found, and one more now.
struct RestoreTestsDialog: View {
    let keeper: BackupKeeper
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
                            BackupLine(at: t.startedAt, now: keeper.now, note: t.failed ? t.detail.flatMap { $0.isEmpty ? nil : $0 } ?? "The server gave no reason" : nil, noteTone: .danger,
                                       value: t.running ? "Testing…" : t.failed ? "Failed" : found(t), tone: t.running ? .warning : t.failed ? .danger : nil) { EmptyView() }
                        }
                        if list.count > shown { ActionRow("Show \(min(list.count - shown, 20)) More") { withAnimation(.surface) { shown += 20 } } }
                    }
                }
            }
        } footer: {
            Button("Close") { dismiss() }.dialogButton(leaves: true)
            if member { WorkButton(keeper.testing ? "Testing…" : "Test Now", .primary) { await keeper.test(toasts: toasts) }.disabled(!possible || keeper.testing) }
        }
    }

    private func found(_ t: RestoreTest) -> String {
        guard let tables = t.tables, tables > 0 else { return "Passed" }
        let rows = t.rows.flatMap { $0 > 0 ? ", \(Format.count($0)) rows" : nil } ?? ""
        return Format.plural(tables, "table") + rows + (wide ? t.durationMs.map { ", \(Format.duration($0 / 1000))" } ?? "" : "")
    }
}

/// Brings the data of a database that runs elsewhere into this one, in place of what it holds.
struct ImportDataDialog: View {
    let subject: BackupSubject
    let load: (String) -> Void
    @State private var address = ""
    @State private var wrong = false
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
                      error: wrong ? "Write it like \(source.address)" : nil) {
                Field("Its address", text: $address, prompt: source.address, mono: true, secure: true, wrong: wrong, focusesFirst: true)
                    .onChange(of: address) { wrong = false }
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Import", .danger) {
                guard written.contains(/^[a-z+]+:\/\/\S+$/.ignoresCase()) else { return wrong = true }
                guard await confirmsRestore(subject.name) else { return }
                dismiss()
                load(written)
            }
            .disabled(written.isEmpty)
        }
    }
}

/// Any schedule, as cron writes it, with the next times it means.
struct ScheduleDialog: View {
    let save: (String) -> Void
    @State private var cron: String
    @Environment(\.dismiss) private var dismiss

    init(current: String, save: @escaping (String) -> Void) {
        self.save = save
        _cron = State(initialValue: current)
    }

    var body: some View {
        let first = BackupSchedule.next(cron, after: .now), second = first.flatMap { BackupSchedule.next(cron, after: $0) }
        let hint = first.map { "Next \(BackupTime.ahead($0))\(second.map { ", then \(BackupTime.ahead($0))" } ?? ""), in your time" }
            ?? "Minute, hour, day, month, weekday: 30 2 * * 1 is Mondays at 02:30"
        DialogFrame("Custom Schedule") {
            FormField("Cron expression, in UTC", hint: hint) {
                Field("Cron expression", text: $cron, prompt: "30 2 * * *", mono: true, focusesFirst: true) { if first != nil { finish() } }
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    #endif
            }
        } footer: {
            Button("Cancel") { dismiss() }.dialogButton(leaves: true)
            WorkButton("Save", .primary) { finish() }.disabled(first == nil).keyboardShortcut(.defaultAction)
        }
    }

    private func finish() {
        dismiss()
        save(cron.trimmingCharacters(in: .whitespaces))
    }
}
