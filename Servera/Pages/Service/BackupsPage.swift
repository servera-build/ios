import SwiftUI

/// Backups of a database: whether the data can be brought back and from when, the backups, and how
/// they are made.
struct BackupsPage: View {
    let project: ProjectModel
    let item: CanvasService

    var body: some View { BackupsOf(subject: BackupSubject(project, item)).id(item.id) }
}

/// Backups, of a database or of a volume (docs/design/experience.md in the main repository). Trouble
/// says itself first.
struct BackupsOf: View {
    private let shown: BackupSubject
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(LiveChanges.self) private var live: LiveChanges?
    @State private var keeper: BackupKeeper
    @State private var saving = BackupSaving()
    @State private var asking: BackupAsk?
    @State private var picking: MomentAsk?
    @State private var deleting: KeptBackup?

    init(subject: BackupSubject) {
        shown = subject
        _keeper = State(initialValue: BackupKeeper(subject))
    }

    private var subject: BackupSubject { keeper.seen(shown) }
    private var admin: Bool { session.isWorkspaceAdmin }
    private var member: Bool { admin || session.role == "member" }

    var body: some View {
        let subject = subject, state = keeper.protection(subject), can = state.reach
        let says = keeper.known ? state.headline(now: keeper.now) : nil
        // It can go back to any second, into a new database.
        let beside = can.from != nil && subject.goesToMoments
        let idle = keeper.doing == nil
        let restore: (() -> Void)? = !admin ? nil : beside ? { picking = MomentAsk() }
            : subject.restoresInPlace && can.good != nil ? { asking = .backup(can.good!) } : nil
        // One from before the first moment can only go back over what is there.
        let reached = { (b: KeptBackup) in beside && b.createdAt >= can.from! }
        let lead = says.map { says in
            says.busy || !member ? nil : Protection.firstStep(says.trouble?.id, can, scheduled: state.rules.scheduled, storage: session.isAdmin, restore: restore != nil)
        } ?? nil

        Page {
            if keeper.list == nil, let failure = keeper.failure {
                PageError(BackupTime.sentence(failure), title: "The backups could not be read") { await keeper.load() }
            } else {
                Groups {
                    BackupHead(says: says, lines: subject.isVolume ? 1 : 2, tests: { asking = .tests }) {
                        if let lead { button(lead, idle: idle, restore: restore) }
                        if says != nil, member {
                            BackupMore {
                                if let restore, lead != .restore {
                                    Button(action: restore) { MenuWords("Restore…", why: subject.away == nil ? nil : subject.whyNot) }.disabled(!idle || subject.away != nil)
                                }
                                if lead != .backup { Button { take() } label: { MenuWords("Back Up Now", why: subject.whyNot) }.disabled(!subject.running || keeper.backingUp || !idle) }
                                if !subject.isVolume { Button("Test Restores…") { asking = .tests } }
                                if admin, subject.service.database?.importFromUrl == true {
                                    Button { asking = .load } label: { MenuWords("Import Data…", why: subject.whyNot) }.disabled(!subject.running || !idle)
                                }
                            }
                        }
                    }
                    if let more = says?.more, !more.isEmpty { OtherTroubles(list: more, now: keeper.now) { asking = .tests } }
                    if keeper.list == nil { SkeletonRows(5) } else {
                        BackupList(subject: subject, keeper: keeper, state: state, leading: says?.trouble?.id == .backup, admin: admin, busy: !idle || keeper.backingUp,
                                   restore: { if reached($0) { picking = MomentAsk(first: $0) } else { asking = .backup($0) } },
                                   whyNot: { subject.away == nil && (subject.isVolume || reached($0)) ? nil : subject.whyNot },
                                   delete: { deleting = $0 })
                    }
                    BackupKeeping(subject: subject, saving: saving, keeper: keeper, member: member, ask: { asking = $0 })
                }
            }
        }
        .task(id: keeper.pace) { await keeper.run(live, shown, toasts: toasts) }
        .task(id: shown.item.condition.is) { await keeper.loadServer(shown) }
        // Known before Restore is pressed: the moments then stand there at once.
        .task(id: beside && admin) { if beside, admin { await keeper.loadDeployed() } }
        .onAppear { keeper.here = true }
        .onDisappear { keeper.here = false }
        .dialog(item: $picking, size: .large) { ask in
            MomentDialog(subject: subject, reach: can, list: state.list, first: ask.first, keeper: keeper) { keeper.restore(to: $0, of: subject, route: route, toasts: toasts) }
                over: { keeper.restore($0, of: subject, toasts: toasts) }
        }
        .dialog(item: $deleting, size: .small) { DeleteBackupQuestion(backup: $0, subject: subject, keeper: keeper) }
        .dialog(item: $asking) { ask in
            switch ask {
            case .tests: RestoreTestsDialog(keeper: keeper, engine: subject.service.database?.engine, member: member, possible: state.list.contains { $0.own && $0.good })
            case .load: ImportDataDialog(subject: subject) { keeper.load(from: $0, into: subject, toasts: toasts) }
            case .backup(let first): RestoreFromList(subject: subject, list: state.list, first: first) { keeper.restore($0, of: subject, toasts: toasts) }
            case .schedule: ScheduleDialog(current: saving.rules(subject).schedule ?? "") { cron in
                    Task { await saving.save(.schedule, subject, toasts: toasts) { $0.schedule = cron } }
                }
            case .recoveryOff:
                QuestionFrame("Turn Off Point-in-Time Recovery?", text: recoveryOffText, action: "Turn Off") {
                    asking = nil
                    await saving.save(.pitr, subject, toasts: toasts) { $0.pitr = false }
                    await keeper.load()
                }
            }
        }
    }

    private var recoveryOffText: String {
        let size = keeper.recovery?.walShipping?.archiveBytes.flatMap { $0 > 0 ? " (\(Format.bytes($0)))" : nil } ?? ""
        return "\(subject.name) can then only go back to its backups. With the next deploy it restarts, and its log\(size) is deleted."
    }

    // MARK: What leads

    @ViewBuilder
    private func button(_ lead: BackupStep, idle: Bool, restore: (() -> Void)?) -> some View {
        switch lead {
        case .daily:
            WorkButton("Back Up Every Day", .primary) {
                let done = await saving.save(.schedule, subject, toasts: toasts) {
                    $0.schedule = BackupSchedule.daily.cron
                    if subject.isVolume { $0.retentionDays = 7 }
                }
                if done { await keeper.take(toasts: toasts) }
            }
            .disabled(!subject.running)
        case .backup: WorkButton("Back Up Now", .primary) { await keeper.take(toasts: toasts) }.disabled(!subject.running || keeper.backingUp || !idle)
        case .base: WorkButton("Try Again", .primary) { await keeper.take(base: true, toasts: toasts) }.disabled(!subject.running || !idle)
        case .test: WorkButton(keeper.testing ? "Testing…" : "Test Again", .primary) { await keeper.test(toasts: toasts) }.disabled(keeper.testing)
        case .copy: Button("Backup Settings") { route.open(settings: .backups) }.buttonStyle(.pill(.primary))
        // Nothing has to be done here, so nothing stands out.
        case .restore: Button("Restore…") { restore?() }.buttonStyle(.pill()).disabled(!idle || subject.away != nil).accessibilityIdentifier("restore")
        }
    }

    private func take() { Task { await keeper.take(toasts: toasts) } }
}

// MARK: - What it says first

/// From when the data can be brought back, or what stands in the way of it, with the one thing to do
/// about it; then, in a line, what else is known. On a phone the button comes after the words.
struct BackupHead<Actions: View>: View {
    let says: BackupHeadline?
    /// As many as it most likely says, while it is not known.
    var lines = 2
    /// What is wrong, said beside the title.
    var trouble: (words: String, tone: Tone)?
    var tests: () -> Void = {}
    @ViewBuilder var actions: Actions
    @Environment(\.isWide) private var wide
    @ScaledMetric(relativeTo: .title) private var middle = 9.5
    @Environment(\.dynamicTypeSize) private var size
    /// Text so large that a day and its time no longer fit on one line of a phone.
    private var large: Bool { size.isAccessibilitySize }

    var body: some View {
        Group(subviews: actions) { buttons in
            // The menu alone stands beside the words on a phone too.
            let beside = wide || buttons.count == 1
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    if let says { title(says) } else { Skeleton(width: wide ? 320 : 240, height: 20).padding(.vertical, 7) }
                    Spacer(minLength: 0)
                    if beside, !buttons.isEmpty {
                        HStack(spacing: 8) { ForEach(buttons) { $0 } }.alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + middle }
                    }
                }
                if let says { details(says) } else if lines > 1 { Skeleton(width: 176).padding(.vertical, 5).padding(.leading, 26) }
                if !beside, !buttons.isEmpty { HStack(spacing: 8) { ForEach(buttons) { $0 } }.padding(.top, 14) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.surface, value: says)
    }

    private func loose(_ words: String) -> String { large ? words.replacing("\u{00a0}", with: " ") : words }

    private func title(_ says: BackupHeadline) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Dot(says.tone, busy: says.busy, size: 12).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + middle }
            Text("\(Text(loose(says.title)).type(.heading, .semibold).foregroundStyle(.fg))\(aside(says))")
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("backups-state")
    }

    private func aside(_ says: BackupHeadline) -> Text {
        (trouble?.words ?? says.aside).map { Text("  \(loose($0.replacing(" ", with: "\u{00a0}")))").type(.lead).foregroundStyle(trouble?.tone.ink ?? .fgMuted) } ?? Text(verbatim: "")
    }

    @ViewBuilder
    private func details(_ says: BackupHeadline) -> some View {
        if says.trouble != nil || !says.facts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let reason = says.trouble?.reason {
                    Text(reason).type(.body).lineSpacing(3).foregroundStyle(.danger).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if !says.facts.isEmpty {
                    if wide {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 0) {
                                ForEach(says.facts) { fact in
                                    if fact.id != says.facts.first?.id { Text(" · ").type(.body).foregroundStyle(.fgSubtle).padding(.horizontal, 3) }
                                    line(fact).lineLimit(1)
                                }
                            }
                            stack(says.facts)
                        }
                    } else { stack(says.facts) }
                }
            }
            .padding(.leading, 26)
        }
    }

    private func stack(_ facts: [BackupFact]) -> some View {
        VStack(alignment: .leading, spacing: 4) { ForEach(facts) { line($0) } }
    }

    @ViewBuilder
    private func line(_ fact: BackupFact) -> some View {
        if fact.id == .test {
            Button(action: tests) { Text(loose(fact.text)).type(.body).contentShape(.rect) }.buttonStyle(QuietWordStyle())
        } else {
            Text(loose(fact.text)).type(.body).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Words that open something, as quiet as those beside them.
private struct QuietWordStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Quiet(configuration: configuration) }

    private struct Quiet: View {
        let configuration: Configuration
        @State private var hovered = false
        var body: some View {
            configuration.label.foregroundStyle(hovered || configuration.isPressed ? .fg : .fgMuted).animation(.press, value: hovered).onHover { hovered = $0 }
        }
    }
}

/// Everything else, behind ⋯ beside the page's button.
struct BackupMore<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Menu { content } label: { Icon(.ellipsis).foregroundStyle(.fg).frame(width: Size.button, height: Size.button) }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(QuietRound(filled: true))
            .fixedSize()
            .accessibilityLabel("More")
            .accessibilityIdentifier("backups-menu")
    }
}

/// A menu's words, and under them what keeps it from being done now.
private struct MenuWords: View {
    let words: String
    let why: String?

    init(_ words: String, why: String?) {
        self.words = words
        self.why = why
    }

    var body: some View {
        Text(words)
        if let why { Text(why) }
    }
}

/// Everything else that is wrong, a line each.
private struct OtherTroubles: View {
    let list: [BackupTrouble]
    let now: Date
    let tests: () -> Void
    @Environment(\.isWide) private var wide

    var body: some View {
        Pane {
            ForEach(list) { t in
                Row(t.words, lead: Dot(.danger), note: t.reason.isEmpty ? nil : t.reason, tone: .danger, value: wide ? t.time(now: now) : nil,
                    action: t.id == .test ? tests : nil)
            }
        }
    }
}

// MARK: - The backups

/// The backups, newest first: when, and how big. One that is not simply there says why.
private struct BackupList: View {
    let subject: BackupSubject
    let keeper: BackupKeeper
    let state: Protection
    /// The top of the page tells the newest one's failure already.
    let leading: Bool
    let admin: Bool
    /// Something else is going on, which the page says itself.
    let busy: Bool
    let restore: (KeptBackup) -> Void
    /// What keeps a backup from being put back now.
    let whyNot: (KeptBackup) -> String?
    let delete: (KeptBackup) -> Void
    @State private var shown = 5
    @State private var saver = BackupSaver()
    @Environment(Toasts.self) private var toasts

    var body: some View {
        let own = state.list.filter(\.own), newest = own.first { !$0.running }
        // Told apart only where some of them have a copy elsewhere.
        let copied = own.contains { ["uploaded", "failed"].contains($0.offsiteStatus) }
        let menus = admin && own.contains { !$0.running }
        if !own.isEmpty || keeper.early != nil {
            Pane {
                if let early = keeper.early { BackupLine(at: early, now: keeper.now, value: "Backing up…", tone: .warning, keepsEnd: menus) { EmptyView() } }
                ForEach(Array(own.prefix(shown).enumerated()), id: \.element.id) { i, b in
                    // Its reason is told once: at the top of the page, or by a row above that failed for the same.
                    let told = leading && b == newest || b.failed && own.prefix(i).contains { $0.failed && BackupReason.of($0.statusDetail) == BackupReason.of(b.statusDetail) }
                    let (note, tone) = note(b, copied: copied, told: told)
                    BackupLine(at: b.createdAt, now: keeper.now, word: b.triggerWord, note: note, noteTone: tone,
                               value: b.running ? "Backing up…" : b.failed ? "Failed" : saver.words(b.id) ?? Format.bytes(b.sizeBytes),
                               tone: b.running ? .warning : b.failed ? .danger : nil, keepsEnd: menus && b.running) {
                        if admin, !b.running {
                            RowMenu("More for the backup from \(BackupTime.inSentence(b.createdAt, now: keeper.now))") {
                                if !b.failed {
                                    if subject.restoresInPlace {
                                        let why = whyNot(b)
                                        Button { restore(b) } label: { MenuWords("Restore…", why: why) }.disabled(busy || why != nil)
                                    }
                                    Button("Download") { Task { await saver.save(b, of: subject, toasts: toasts) } }.disabled(saver.busy)
                                    Divider()
                                }
                                Button("Delete…", role: .destructive) { delete(b) }
                            }
                        }
                    }
                }
                if own.count > shown { ActionRow("Show \(min(own.count - shown, 20)) More", icon: .chevronDown) { withAnimation(.surface) { shown += 20 } } }
            }
            .modifier(SharesBackup(saver: saver))
        }
    }

    /// What is worth a second line: why it failed, what was not copied whole, and that it is only here.
    private func note(_ b: KeptBackup, copied: Bool, told: Bool) -> (String?, Tone?) {
        if b.failed { return told ? (nil, nil) : (BackupReason.of(b.statusDetail), .danger) }
        guard b.good else { return (nil, nil) }
        if let detail = b.statusDetail, !detail.isEmpty { return (detail, .warning) }
        return copied && ["none", "failed"].contains(b.offsiteStatus) ? ("On this server only", nil) : (nil, nil)
    }
}

/// A backup, or a test restore, on one line: when, why it was made if not by itself, and what came of it.
struct BackupLine<Trail: View>: View {
    let at: Date
    let now: Date
    var word: String?
    var note: String?
    var noteTone: Tone?
    let value: String
    var tone: Tone?
    /// Its value stands in the column of the others', which end in a menu.
    var keepsEnd = false
    @ViewBuilder var trail: Trail
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { when; why }
                    VStack(alignment: .leading, spacing: 2) { when; if let word { Text(word).type(.caption).foregroundStyle(.fgMuted) } }
                }
                if size.isAccessibilitySize { says }
                if let note {
                    Text(note).type(.caption).foregroundStyle(noteTone?.ink ?? .fgMuted).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 16) {
                if !size.isAccessibilitySize { says }
                if keepsEnd { Color.clear.frame(width: Size.target, height: 1).padding(.trailing, -10) } else { trail.padding(.vertical, -10) }
            }
            .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .contain)
    }

    private var says: some View {
        Text(value).type(.body).foregroundStyle(tone?.ink ?? .fgMuted).monospacedDigit().lineLimit(1).contentTransition(.opacity)
    }

    private var when: some View {
        Text(BackupTime.moment(at, now: now)).type(.body, .medium).monospacedDigit().foregroundStyle(.fg).lineLimit(size.isAccessibilitySize ? 2 : 1)
            .fixedSize(horizontal: !size.isAccessibilitySize, vertical: true)
            #if os(macOS)
            .help(Format.dateTime(at))
            #endif
    }

    @ViewBuilder private var why: some View {
        if let word { Text(word).type(.body).foregroundStyle(.fgMuted).lineLimit(1).fixedSize() }
    }
}

private struct DeleteBackupQuestion: View {
    let backup: KeptBackup
    let subject: BackupSubject
    let keeper: BackupKeeper
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        QuestionFrame("Delete the Backup from \(BackupTime.inSentence(backup.createdAt))?", text: text, action: "Delete") {
            try await keeper.delete(backup)
            dismiss()
        }
    }

    private var text: String {
        if backup.failed { return "It holds nothing: only its failure is forgotten." }
        return ([whence] + loses).joined(separator: " ")
    }

    /// Where it goes from; the storage of a copy may not be set any more.
    private var whence: String {
        if backup.offsiteStatus != "uploaded" { return "It cannot be put back." }
        return keeper.recovery?.offsite == false ? "It goes from this server and cannot be put back. Its copy stays in the storage that was removed."
            : "It goes from this server and from the storage elsewhere, and cannot be put back."
    }

    /// What is lost with it, beyond the backup itself.
    private var loses: [String] {
        let rest = (keeper.list ?? []).filter { $0.own && $0.good && $0.id != backup.id }
        if rest.isEmpty { return ["No other backup of \(subject.name) is good."] }
        // MySQL's log is replayed on a backup: without the oldest one, it starts at the next.
        func ended(_ b: KeptBackup) -> Date { b.finishedAt ?? b.createdAt }
        if keeper.recovery?.binlog?.enabled == true, let earliest = keeper.recovery?.earliest, ended(backup) == earliest,
           let next = rest.last(where: { ended($0) > earliest }) {
            return ["You can then go back to \(BackupTime.inSentence(BackupTime.start(ended(next)))) at the earliest."]
        }
        return []
    }
}
