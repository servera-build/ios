import SwiftUI

/// How it is backed up: each of it one line, saved as it changes.
struct BackupKeeping: View {
    let subject: BackupSubject
    let saving: BackupSaving
    let keeper: BackupKeeper
    let member: Bool
    let ask: (BackupAsk) -> Void
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    var body: some View {
        let rules = saving.rules(subject)
        Pane {
            schedule(rules)
            keep(rules)
            if subject.isVolume { pause(rules) }
            if subject.goesToMoments { PointInTime(subject: subject, rules: rules, saving: saving, keeper: keeper, member: member, off: { ask(.recoveryOff) }) }
            // Only what is backed up by itself is tested by itself.
            if !subject.isVolume, rules.scheduled { test(rules) }
            CopiesElsewhere(recovery: keeper.recovery)
        }
    }

    private func schedule(_ rules: ServiceConfig.Backup) -> some View {
        let preset = BackupSchedule.of(rules.schedule)
        return BackupSetting("Back up", value: preset?.rawValue ?? "custom", options: schedules(rules, custom: preset == nil), saved: saving.saved == .schedule, locked: !member) { (id: String) in
            if id == "write" { ask(.schedule) } else if let next = BackupSchedule(rawValue: id) { save(.schedule) { $0.schedule = next.cron } }
        }
    }

    private func keep(_ rules: ServiceConfig.Backup) -> some View {
        let days = rules.retentionDays ?? 14
        return BackupSetting("Keep for", value: days, options: Self.days([3, 7, 14, 30, 90], with: days), saved: saving.saved == .keep, locked: !member) { (n: Int) in
            save(.keep) { $0.retentionDays = n }
        }
    }

    private func pause(_ rules: ServiceConfig.Backup) -> some View {
        let name = subject.service.name
        return BackupSetting("While copying", value: rules.pause == true, options: [(false, wide ? "\(name) keeps running" : "Keep running"), (true, wide ? "Pause \(name)" : "Pause")], saved: saving.saved == .pause, locked: !member) { (pause: Bool) in
            save(.pause) { $0.pause = pause }
        }
    }

    private func test(_ rules: ServiceConfig.Backup) -> some View {
        let days = rules.drillIntervalDays.flatMap { $0 == 0 ? nil : $0 } ?? 7
        return BackupSetting("Test a restore", value: max(days, -1), options: Self.tests(with: days), saved: saving.saved == .test, locked: !member) { (n: Int) in
            save(.test) { $0.drillIntervalDays = n }
        }
    }

    private func save(_ field: BackupSaving.Field, _ change: @escaping (inout ServiceConfig.Backup) -> Void) {
        Task { await saving.save(field, subject, toasts: toasts, change: change) }
    }

    private func schedules(_ rules: ServiceConfig.Backup, custom: Bool) -> [(value: String, label: String)] {
        var out: [(value: String, label: String)] = [BackupSchedule.daily, .sixHours, .hourly].map { ($0.rawValue, BackupSchedule.words($0.cron)) }
        if custom { out.append(("custom", BackupSchedule.words(rules.schedule))) }
        out.append(("write", "Custom…"))
        out.append((BackupSchedule.off.rawValue, "Never"))
        return out
    }

    private static func tests(with current: Int) -> [(value: Int, label: String)] {
        days([1, 7, 30], with: current).map { d in (d.value, d.value == 1 ? "Every day" : "Every \(d.label)") } + [(-1, "Never")]
    }

    /// The choices of a setting in days, with the one it has though it is none of them.
    static func days(_ choices: [Int], with current: Int) -> [(value: Int, label: String)] {
        Set(choices + [current]).filter { $0 > 0 }.sorted().map { ($0, Format.plural($0, "day")) }
    }
}

/// One setting on one line: its name, and what it is set to. It is saved when it changes, and says so.
struct BackupSetting<Value: Hashable>: View {
    let title: String
    let value: Value
    let options: [(value: Value, label: String)]
    var note: String?
    var tone: Tone?
    let saved: Bool
    /// Not theirs to change: what it is set to is said all the same.
    let locked: Bool
    let change: (Value) -> Void
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    init(_ title: String, value: Value, options: [(value: Value, label: String)], note: String? = nil, tone: Tone? = nil, saved: Bool, locked: Bool, change: @escaping (Value) -> Void) {
        self.title = title
        self.value = value
        self.options = options
        self.note = note
        self.tone = tone
        self.saved = saved
        self.locked = locked
        self.change = change
    }

    var body: some View {
        Row(title, note: note, tone: tone, value: locked ? options.first { $0.value == value }?.label : nil,
            // Beside its title, or under it where text is so large that only one of them fits.
            stacks: size.isAccessibilitySize && !locked) {
            if !locked {
                HStack(spacing: 12) {
                    if saved {
                        HStack(spacing: 6) {
                            DrawnCheck(size: 14)
                            if wide { Text("Saved").type(.body) }
                        }
                        .foregroundStyle(.fgMuted)
                        .transition(.opacity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Saved")
                    }
                    PickerButton(title, selection: Binding(get: { value }, set: { if $0 != value { change($0) } }), options: options)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
            }
        }
    }
}

/// How far back any second can be chosen. On or off waits for a deploy of Postgres; how far does not.
private struct PointInTime: View {
    let subject: BackupSubject
    let rules: ServiceConfig.Backup
    let saving: BackupSaving
    let keeper: BackupKeeper
    let member: Bool
    let off: () -> Void
    @Environment(Toasts.self) private var toasts
    @Environment(\.isWide) private var wide

    private let title = "Point-in-time recovery"

    var body: some View {
        let recovery = keeper.recovery, error = keeper.recoveryFailure
        if subject.service.database?.engine == "mysql" {
            // The binary log is always on in MySQL, and comes with a deploy in MariaDB. Its reach is what is kept.
            let on = recovery?.pitr == true, staged = !on && (subject.item.config?.deploy?.startCommand ?? "").contains("--log-bin")
            let offers = error == nil && recovery != nil && !on && !staged && subject.service.template == "mariadb" && member
            Row(title, note: error ?? (staged ? "Turns on with the next deploy" : nil), tone: error == nil ? .change : .danger,
                value: error != nil || recovery == nil || offers ? nil : on || staged ? wide ? "As far as backups are kept" : "On" : "Off") {
                if offers { WorkButton("Turn On", .secondary, .small) { try await enable() } }
            }
        } else if recovery?.pitrSetting == true, recovery?.pitr == false {
            // A start command of one's own is left as it is, and so is one from before Servera kept the log.
            Row(title, note: "It does not archive its log. A new PostgreSQL does: import this data there.", value: "Not available")
        } else {
            let on = rules.pitr != false, reach = rules.pitrDays.flatMap { $0 > 0 ? $0 : nil } ?? 7
            let waits = recovery?.archiving.map { $0 != on } ?? false
            let reaches = BackupKeeping.days([1, 3, 7, 14, 30], with: reach).map { d in (value: d.value, label: !wide ? d.label : d.value == 1 ? "The last day" : "The last \(d.label)") }
            BackupSetting(title, value: on ? reach : 0, options: reaches + [(0, "Off")],
                          note: error ?? (waits ? "Turns \(on ? "on" : "off") with the next deploy" : nil), tone: error == nil ? .change : .danger,
                          saved: saving.saved == .pitr, locked: !member) { days in
                if days == 0 { return off() }
                Task {
                    await saving.save(.pitr, subject, toasts: toasts) {
                        $0.pitr = nil
                        $0.pitrDays = days == 7 ? nil : days
                    }
                    await keeper.load()
                }
            }
        }
    }

    private struct Action: Encodable, Sendable { let action: String }
    private struct Answer: Decodable, Sendable { let message: String? }

    private func enable() async throws {
        let project = subject.project
        let answer: Answer = try await project.client.call("POST", "/services/\(subject.item.id.uuidString)/database/actions", query: project.query, body: Action(action: "enable-binlog"))
        if let message = answer.message, !message.isEmpty { toasts.show(message) }
        await project.loadServices()
        await keeper.load()
    }
}

/// Where a copy of every backup goes: one place for the whole installation, set by its admins.
private struct CopiesElsewhere: View {
    let recovery: RecoveryState?
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(\.isWide) private var wide
    @State private var found: StorageState?
    @State private var failed = false

    var body: some View {
        if session.isAdmin {
            Row("Copies elsewhere", value: recovery?.offsite == false ? "None" : failed ? "Cannot be read" : found.map { $0.target.map { wide ? "\($0.name), encrypted" : $0.short } ?? "None" } ?? "") { route.open(settings: .backups) }
                .task {
                    do { found = try await session.client.get("/settings/backup-target") } catch { failed = found == nil && !(error is CancellationError) }
                }
        } else {
            Row("Copies elsewhere", value: recovery.map { $0.offsite ? wide ? "Every backup, encrypted" : "Encrypted" : "None" } ?? "")
        }
    }
}
