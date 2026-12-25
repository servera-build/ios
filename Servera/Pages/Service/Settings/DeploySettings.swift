import SwiftUI

/// How a deployment starts, takes over from the one before it, and what happens when it stops.
struct DeploySettings: View {
    @Environment(ServiceSettings.self) private var settings
    /// A schedule comes first, for it changes what the service is; decided when the pane opens, so
    /// that nothing moves.
    @State private var scheduled: Bool?
    /// An installation from before ADR 0105 opens no pages.
    @State private var opensPages = true

    private struct Entry { let id: String; var works = true; var also: String? }

    var body: some View {
        let first = scheduled ?? settings.isSet("deploy.cronSchedule"), cron = settings.isSet("deploy.cronSchedule")
        let function = settings["source.type"].string == "code", serverless = function && !settings["deploy.scale"].isNull && !cron
        // A function has a launcher of its own, which runs its code as its own user, and a request has nothing to start.
        let request = settings["source.type"].string == "http", own = !function && !request
        Pane {
            if first { ScheduleSetting() }
            ForEach(shown([
                Entry(id: "deploy.startCommand", works: own, also: "deploy.startArgs"),
                Entry(id: "deploy.preDeployCommand", works: own),
                Entry(id: "deploy.healthcheckPath", works: !cron, also: "deploy.healthcheckCommand"),
            ]), id: \.id) { row($0.id) }
            Advanced(shown((first ? [] : [Entry(id: "deploy.cronSchedule")]) + [
                // Two versions never share a volume, so there is nothing to compare with.
                Entry(id: "deploy.pageCheck", works: opensPages && !cron && !function && (settings.item.volumes ?? []).isEmpty),
                Entry(id: "deploy.restartPolicy", works: !cron && !serverless, also: "deploy.maxRestarts"),
                Entry(id: "deploy.user", works: own),
                Entry(id: "deploy.workingDir", works: own),
                Entry(id: "deploy.shmSizeMB", works: !request),
                Entry(id: "deploy.overlapSeconds", works: !cron),
                Entry(id: "deploy.drainSeconds", works: !cron),
            ])) { row($0) }
        }
        .onAppear { if scheduled == nil { scheduled = first } }
        .task { do { opensPages = try await settings.project.publicVariables(of: settings.service) != nil } catch {} }
    }

    /// One that does nothing for this kind of service is only there to be taken away.
    private func shown(_ entries: [Entry]) -> [(id: String, set: Bool)] {
        entries.compactMap { entry in
            let set = settings.isSet(entry.id) || entry.also.map(settings.isSet) == true
            return entry.works || set ? (entry.id, set) : nil
        }
    }

    @ViewBuilder
    private func row(_ id: String) -> some View {
        switch id {
        case "deploy.startCommand": StartSetting()
        case "deploy.preDeployCommand": TextSetting(id, hint: "Runs once in the new version before it starts, for migrations.", prompt: "None", mono: true, long: true)
        case "deploy.healthcheckPath": HealthCheckSetting()
        case "deploy.cronSchedule": ScheduleSetting()
        case "deploy.pageCheck": SwitchSetting(id, hint: "A new version whose pages break, or show a secret, is held back.")
        case "deploy.restartPolicy": RestartSetting()
        case "deploy.user": TextSetting(id, hint: "Whom the process runs as, in place of the image’s own user.", prompt: "Automatic", check: SettingCheck.user, mono: true)
        case "deploy.workingDir":
            TextSetting(id, hint: "Where the command starts, in place of the image’s own directory.", prompt: "Automatic", check: SettingCheck.absolute, mono: true)
        case "deploy.shmSizeMB":
            NumberSetting(path: id, hint: "The size of /dev/shm. A browser like Chromium needs more than others.", prompt: "64", unit: "MB", check: SettingCheck.whole(1...16384))
        case "deploy.overlapSeconds":
            NumberSetting(path: id, hint: "How long the previous deployment keeps running once the new one has the traffic.",
                          prompt: SettingCheck.plain(settings["deploy.drainSeconds"].double.flatMap { $0 > 0 ? $0 : nil } ?? 10), unit: "s", check: SettingCheck.whole(0...3600))
        case "deploy.drainSeconds":
            NumberSetting(path: id, hint: "How long a replica that is stopped has to finish its work, from SIGTERM to SIGKILL.", prompt: "10", unit: "s", check: SettingCheck.whole(10...3600))
        default: EmptyView()
        }
    }
}

/// What it starts with. Arguments (ADR 0132) are shown as a shell would be given them, and an edited line is a start command.
private struct StartSetting: View {
    private static let path = "deploy.startCommand"
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        let config = settings.config ?? .null, runs = settings.deployed.map(StartCommand.text) ?? ""
        SettingField(title: SettingRules.labels[Self.path] ?? Self.path,
                     hint: StartCommand.isList(config) ? "Runs as it is, with no shell around it. Once you change it, the image’s own /bin/sh runs it." : nil,
                     waiting: settings.waiting(Self.path, "deploy.startArgs").map { _ in ServiceSettings.notDeployed(runs.isEmpty ? nil : runs) },
                     value: StartCommand.text(config), prompt: "Automatic", mono: true, long: true, lang: ChangeWords.lang(Self.path)) { typed in
            try await settings.save { StartCommand.take(typed, into: &$0, running: settings.deployed) }
        }
        .anchored(Self.path)
    }
}

/// What happens when it stops by itself, and how often. A database starts again whenever it stops,
/// unless it was told otherwise.
struct RestartSetting: View {
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        let policy = settings["deploy.restartPolicy"].string.flatMap { $0.isEmpty ? nil : $0 } ?? (settings.isDatabase ? "always" : "on-failure")
        SavedChoiceRow(path: "deploy.restartPolicy", title: "Restart policy", value: policy, options: [
            SettingChoice(id: "on-failure", label: "On failure", hint: "Starts again when it exits with an error."),
            SettingChoice(id: "always", label: "Always", hint: "Starts again whenever it stops."),
            SettingChoice(id: "never", label: "Never", hint: "Stays stopped."),
        ])
        if policy == "on-failure" {
            NumberSetting(path: "deploy.maxRestarts", hint: "After so many it stays stopped.", prompt: "10", check: SettingCheck.whole(1...1000))
        }
    }
}

// MARK: - Health check

/// How a deployment shows that it is ready for the traffic, and that it still answers (ADR 0052).
private struct HealthCheckSetting: View {
    @Environment(ServiceSettings.self) private var settings
    @State private var open = false

    var body: some View {
        let check = [settings["deploy.healthcheckCommand"].string, settings["deploy.healthcheckPath"].string].compactMap { $0 }.first { !$0.isEmpty }
        let time = settings["deploy.healthcheckTimeout"].double.flatMap { $0 > 0 ? " · \(SettingCheck.plain($0)) s" : nil } ?? ""
        SettingRow("Health check", waiting: settings.waiting("deploy.healthcheckPath", "deploy.healthcheckCommand", "deploy.healthcheckTimeout", "deploy.liveness"),
                   value: (check ?? "Automatic") + time, mono: check != nil, action: settings.canEdit || check != nil ? { open = true } : nil)
            .anchored("deploy.healthcheckPath")
            .dialog(isPresented: $open) { HealthCheckDialog(deploy: settings["deploy"]).environment(settings) }
    }
}

private struct HealthCheckDialog: View {
    private enum Kind { case automatic, path, command }

    @State private var kind: Kind
    @State private var path: String
    @State private var command: String
    @State private var timeout: String
    @State private var liveness: Bool
    private let restarts: Bool
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    init(deploy: JSONValue) {
        let path = deploy["healthcheckPath"].string ?? "", command = deploy["healthcheckCommand"].string ?? ""
        _kind = State(initialValue: !command.isEmpty ? .command : !path.isEmpty ? .path : .automatic)
        _path = State(initialValue: path.isEmpty ? "/health" : path)
        _command = State(initialValue: command)
        _timeout = State(initialValue: deploy["healthcheckTimeout"].double.flatMap { $0 > 0 ? SettingCheck.plain($0) : nil } ?? "")
        _liveness = State(initialValue: deploy["liveness"].bool == true)
        restarts = deploy["restartPolicy"].string != "never"
    }

    var body: some View {
        let path = path.trimmingCharacters(in: .whitespaces), command = command.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/\s*\n\s*/, with: " ")
        let checkTimeout = SettingCheck.whole(1...3600)
        SettingForm("Health Check", text: "A new deployment gets the traffic once it passes.") {
            let kind = kind, timeout = Double(timeout), liveness = kind != .automatic && liveness
            try await settings.save {
                $0["deploy.healthcheckPath"] = kind == .path ? .string(path) : .null
                $0["deploy.healthcheckCommand"] = kind == .command ? .string(command) : .null
                $0["deploy.healthcheckTimeout"] = .number(timeout)
                $0["deploy.liveness"] = liveness ? .bool(true) : .null
            }
            dismiss()
        } fields: {
            if settings.canEdit {
                Segmented("Kind of check", selection: $kind.animation(.panel), options: [(.automatic, "Automatic"), (.path, "HTTP Path"), (.command, "Command")])
            }
            switch kind {
            case .automatic:
                Text("It passes when its port accepts connections. A service without a domain passes once it has run for 5 seconds.")
                    .type(.body).lineSpacing(3).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true)
            case .path:
                FormInput(label: "Path", text: $path, prompt: "/health", mono: true, hint: "It passes when it answers with a 2xx or a redirect within 5 seconds.",
                          focusesFirst: true, check: SettingCheck.httpPath, wants: "Enter a path, like /health", patient: true)
            case .command:
                FormInput(label: "Command", text: $command, prompt: "curl -fsS localhost:3000/health", mono: true, long: true,
                          hint: "Runs in the container. It passes when it exits with 0 within 10 seconds.", focusesFirst: true, wants: "Enter a command")
            }
            FormInput(label: "Give up after", text: $timeout, prompt: "300", unit: "s", keys: .number, check: checkTimeout)
            if kind != .automatic {
                FormSwitch(label: "Keep checking", hint: restarts ? "Every 20 seconds. A replica that fails 3 times in a row is restarted."
                            : "Every 20 seconds. A replica that fails 3 times in a row is marked unresponsive, and an alert goes out.", isOn: $liveness)
            }
        }
    }
}

// MARK: - Schedule

/// A service that starts, works and exits at its times instead of staying up (ADR 0055).
private struct ScheduleSetting: View {
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.isWide) private var wide
    @State private var open = false

    var body: some View {
        let schedule = (settings["deploy.cronSchedule"].string ?? "").trimmingCharacters(in: .whitespaces), said = Schedule.said(schedule), byHand = settings.onlyByHand
        let both = said != nil && Schedule.preset(schedule) == nil
        // A phone has no room for the words beside the name: they stand under it, and the shorter of the two at the end.
        let under = both && !wide && !byHand, coded = under || !schedule.isEmpty && said == nil
        SettingRow("Cron schedule", waiting: settings.waiting("deploy.cronSchedule"),
                   note: byHand ? CanvasService.onlyByHand : under ? said : both ? schedule : nil, monoNote: !byHand && !under,
                   value: schedule.isEmpty ? "None" : under ? schedule : said ?? schedule, mono: coded, action: settings.canEdit ? { open = true } : nil)
            .anchored("deploy.cronSchedule")
            .dialog(isPresented: $open) { CronDialog(stored: schedule).environment(settings) }
    }
}

private struct CronDialog: View {
    let stored: String
    @State private var schedule: String
    @State private var custom: Bool
    @State private var opened = Date.now
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    init(stored: String) {
        self.stored = stored
        _schedule = State(initialValue: stored.isEmpty ? Cron.presets[2].1 : stored)
        _custom = State(initialValue: !stored.isEmpty && Schedule.preset(stored) == nil)
    }

    var body: some View {
        let text = schedule.trimmingCharacters(in: .whitespaces), byHand = settings.onlyByHand
        let next = byHand ? "\(CanvasService.onlyByHand)." : Schedule.nextRuns(text, now: opened)
        let form = "Use five fields for minute, hour, day, month and weekday, like 30 6 * * 1-5."
        SettingForm("Cron Schedule", text: "It starts at these times and exits when its work is done, instead of staying up.",
                    // A request without a schedule would never be sent.
                    removal: stored.isEmpty || settings["source.type"].string == "http" ? nil : ("Remove Schedule", { try await save("") })) {
            try await save(text)
        } fields: {
            FormField("Runs", hint: custom ? nil : byHand ? CanvasService.onlyByHand : next) {
                PickerButton("Runs", selection: Binding(get: { custom ? "" : text }, set: { picked in
                    withAnimation(.panel) { custom = picked.isEmpty }
                    if !picked.isEmpty { schedule = picked }
                }), options: Cron.presets.map { (value: $0.1, label: Schedule.preset($0.1) ?? $0.0) } + [("", "Custom")], asField: true)
            }
            if custom {
                FormInput(label: "Cron expression", text: $schedule, prompt: "30 6 * * 1-5", mono: true, hint: next.map { "In UTC. \($0)" } ?? "Minute, hour, day, month and weekday, in UTC.", focusesFirst: true,
                          check: { Schedule.isValid($0) ? nil : form }, wants: form, patient: true)
            }
        }
    }

    private func save(_ schedule: String) async throws {
        try await settings.save("deploy.cronSchedule", .text(schedule))
        dismiss()
    }
}

private extension ServiceSettings {
    /// These times start nothing here: a preview sends no request by itself.
    var onlyByHand: Bool { item.onlyByHand(preview: project.environment?.preview != nil) }
}

/// A cron schedule, read as the server reads it (robfig/cron), in UTC.
enum Schedule {
    private struct Allowed {
        var at = Set<Int>()
        /// The field says nothing: * or ?.
        var any = false
    }

    private static let fields: [(range: ClosedRange<Int>, names: [String])] = [
        (0...59, []), (0...23, []), (1...31, []),
        (1...12, ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]),
        (0...6, ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]),
    ]

    /// A common one's name; one that says an hour says whose.
    static func preset(_ schedule: String) -> String? {
        Cron.presets.first { $0.1 == schedule.trimmingCharacters(in: .whitespaces) }.map { $0.0.contains(":") ? "\($0.0) UTC" : $0.0 }
    }

    /// A preset's name, or the words for one's own; nil for one that has none and is told as it is written.
    static func said(_ schedule: String) -> String? {
        if let name = preset(schedule) { return name }
        let words = words(schedule)
        return schedule.isEmpty || words.hasPrefix(schedule) ? nil : words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The next two times it runs: "Next at 18:00, then tomorrow at 06:00, in your time."
    static func nextRuns(_ schedule: String, now: Date) -> String? {
        guard let first = next(schedule, after: now) else { return nil }
        let second = next(schedule, after: first).map { ", then \(BackupTime.ahead($0, now: now))" } ?? ""
        return "Next \(BackupTime.ahead(first, now: now))\(second), in your time."
    }

    /// The words the server takes for one, written as it takes them.
    private static let named = [
        "@hourly": "0 * * * *", "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@weekly": "0 0 * * 0",
        "@monthly": "0 0 1 * *", "@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *",
    ]

    /// As people say it: "every 15 minutes", "Mondays at 03:00 UTC". One that has no short words is itself.
    static func words(_ schedule: String) -> String {
        let text = schedule.trimmingCharacters(in: .whitespaces), itself = "\(text) UTC"
        guard let read = read(text) else { return text }
        let (minutes, hours, days, months, weekdays) = (read[0], read[1], read[2], read[3], read[4])
        guard months.any else { return itself }
        func only(_ field: Allowed) -> Int? { field.at.count == 1 ? field.at.first : nil }
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : String(n) }
        /// "every 15", when that many go evenly into the whole and it begins at 0.
        func every(_ field: Allowed, _ whole: Int) -> Int? {
            guard field.at.count > 1, whole % field.at.count == 0 else { return nil }
            let step = whole / field.at.count
            return field.at.allSatisfy { $0 % step == 0 } ? step : nil
        }
        let minute = only(minutes), hour = only(hours)
        if days.any, weekdays.any, hour == nil {
            if hours.any, let step = every(minutes, 60) { return step == 1 ? "every minute" : "every \(step) minutes" }
            guard let minute, let step = every(hours, 24) else { return itself }
            if step == 1 { return minute == 0 ? "hourly" : "hourly at :\(two(minute))" }
            return minute == 0 ? "every \(step) hours" : itself
        }
        guard let minute, let hour else { return itself }
        let at = "at \(two(hour)):\(two(minute)) UTC"
        if days.any, weekdays.any { return "daily \(at)" }
        if days.any, let weekday = only(weekdays) {
            return "\(["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"][weekday]) \(at)"
        }
        if days.any, weekdays.at == [1, 2, 3, 4, 5] { return "weekdays \(at)" }
        if weekdays.any, let day = only(days) { return "on day \(day) of the month \(at)" }
        return itself
    }

    /// Whether it can be a schedule. Those only the server reads ("@every 90m") are left to it.
    static func isValid(_ schedule: String) -> Bool {
        let schedule = schedule.trimmingCharacters(in: .whitespaces)
        return ["@", "TZ=", "CRON_TZ="].contains(where: schedule.hasPrefix) || read(schedule) != nil
    }

    private static func allowed(_ field: String, _ range: ClosedRange<Int>, _ names: [String]) -> Allowed? {
        func number(_ text: Substring) -> Int? { names.firstIndex(of: String(text)).map { $0 + range.lowerBound } ?? Int(text) }
        var allowed = Allowed()
        for part in field.split(separator: ",", omittingEmptySubsequences: false) {
            let step = part.split(separator: "/", omittingEmptySubsequences: false)
            guard step.count <= 2, let span = step.first else { return nil }
            let star = span == "*" || span == "?", ends = span.split(separator: "-", omittingEmptySubsequences: false)
            guard ends.count <= 2, let from = star ? range.lowerBound : number(ends[0]),
                  let to = star || ends.count == 1 && step.count == 2 ? range.upperBound : number(ends.last!),
                  let every = step.count == 2 ? Int(step[1]) : 1, from >= range.lowerBound, to <= range.upperBound, from <= to, every > 0 else { return nil }
            allowed.at.formUnion(stride(from: from, through: to, by: every))
            if star, every == 1 { allowed.any = true }
        }
        return allowed
    }

    private static func read(_ schedule: String) -> [Allowed]? {
        let text = schedule.trimmingCharacters(in: .whitespaces), parts = (named[text] ?? text).lowercased().split(whereSeparator: \.isWhitespace)
        guard parts.count == fields.count else { return nil }
        let all = zip(parts, fields).compactMap { allowed(String($0), $1.range, $1.names) }
        return all.count == fields.count ? all : nil
    }

    /// When it runs next; nil when that is never, or not known here.
    static func next(_ schedule: String, after: Date) -> Date? {
        guard let read = read(schedule) else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let (minutes, hours, days, months, weekdays) = (read[0].at.sorted(), read[1].at.sorted(), read[2], read[3], read[4])
        guard var day = utc.dateInterval(of: .day, for: after)?.start else { return nil }
        // The rarest day there is, a 29 February on a weekday, comes back within 28 years.
        for _ in 0..<(366 * 28) {
            let at = utc.dateComponents([.day, .month, .weekday], from: day)
            let onDay = days.at.contains(at.day!), onWeekday = weekdays.at.contains(at.weekday! - 1)
            // A day and a weekday both named: either will do.
            if months.at.contains(at.month!), days.any || weekdays.any ? onDay && onWeekday : onDay || onWeekday {
                for hour in hours {
                    for minute in minutes {
                        let time = day.addingTimeInterval(Double(hour * 3600 + minute * 60))
                        if time > after { return time }
                    }
                }
            }
            day = day.addingTimeInterval(86_400)
        }
        return nil
    }
}
